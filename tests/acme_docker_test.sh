#!/bin/bash
# Tests of the service acme of docker-compose.yml (README.md#acme) with Pebble, the test CA of Let's Encrypt, and its
# DNS server (pebble-challtestsrv), the stand-in of a DNS provider for the DNS-01 challenge (the exec provider of lego):
# nothing without ACME_ENABLED=true, the first certificate, the files and their owner, a renewal with the same key, a
# new key; then configuration/acme/ssl-reload.sh in the nginx image: the reload for a new certificate, none for a pair
# nginx -t refuses, none without ACME_ENABLED=true. The containers have fixed names (acme, acme-test-*) and use the
# port 18448 of the host.
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/project_lib.sh"

require_cmd docker
require_cmd openssl
docker info > /dev/null 2>&1 || skip "requires a running docker"
docker compose version > /dev/null 2>&1 || skip "requires docker compose"
if [[ -n "$(docker ps -aq --filter name='^/(acme|acme-test-pebble|acme-test-dns|acme-test-nginx)$')" ]]; then
  skip "the containers of the test exist on this machine"
fi

MCLOUD="${WORK}/mcloud"
TESTDIR="${WORK}/test"
SSL="${MCLOUD}/configuration/stf-proxy/ssl"
PEBBLE="ghcr.io/letsencrypt/pebble:2.10.3"
CHALLTESTSRV="ghcr.io/letsencrypt/pebble-challtestsrv:2.10.3"
NGINX="nginx:$(sed -n 's/^TAG_NGINX=//p' "${REPO}/.env.original")"
ALPINE="alpine:$(sed -n 's/^TAG_ALPINE=//p' "${REPO}/.env.original")"
NAMES="demo.acme.test *.acme.test"
copy_repo "$MCLOUD"
mkdir -p "$TESTDIR" "$SSL"

# cleanup: removes the containers, the network and the volume of the test
# the EXIT trap of tests/lib.sh runs it
# shellcheck disable=SC2329
cleanup() {
  compose down -v > /dev/null 2>&1
  docker rm -f acme-test-nginx > /dev/null 2>&1
}

# compose <arguments...>: docker compose of the copy with the stand-ins of the CA and of the DNS provider
compose() {
  (cd "$MCLOUD" && docker compose -p acme-test -f docker-compose.yml -f "${TESTDIR}/compose.yml" --profile acme "$@")
}

# set_env <name> <value>: a variable of the .env of the copy
set_env() {
  sed -i.orig "s|^$1=.*|$1=$2|" "${MCLOUD}/.env"
  grep -q "^$1=" "${MCLOUD}/.env" || echo "$1=$2" >> "${MCLOUD}/.env"
}

# wait_for <seconds> <command...>: runs the command every second until it succeeds, fails after the timeout
# run_check runs it
# shellcheck disable=SC2329
wait_for() {
  local timeout="$1"
  local start="$SECONDS"
  shift
  until "$@" > /dev/null 2>&1; do
    if [[ $((SECONDS - start)) -ge "$timeout" ]]; then
      return 1
    fi
    sleep 1
  done
}

# issuer <crt>: the common name of the issuer of a certificate
# issued_by_pebble runs it
# shellcheck disable=SC2329
issuer() {
  openssl x509 -noout -issuer -in "$1" 2> /dev/null | sed -n 's/^.*CN *= *//p'
}

# names <crt>: the DNS names of a certificate, space separated in their order
names() {
  openssl x509 -noout -text -in "$1" 2> /dev/null | grep -A1 'X509v3 Subject Alternative Name' | tail -n 1 |
    tr ',' '\n' | sed -n 's/^[[:space:]]*DNS:\([^[:space:]]*\).*$/\1/p' | sort | tr '\n' ' ' | sed 's/ $//'
}

# pubkey <file>: the public key of a certificate or of a private key
pubkey() {
  openssl x509 -noout -pubkey -in "$1" 2> /dev/null || openssl pkey -pubout -in "$1" 2> /dev/null
}

# mode_owner <file>: the permissions and the user id of a file (Linux and macOS)
mode_owner() {
  stat -c '%a %u' "$1" 2> /dev/null || stat -f '%Lp %u' "$1"
}

# end_date <crt>: the end of the validity of a certificate
end_date() {
  openssl x509 -noout -enddate -in "$1" 2> /dev/null | sed 's/^notAfter=//'
}

# ssl_files: the files of the folder of the certificate but .gitkeep of the repository, space separated
ssl_files() {
  local file
  local files=""
  for file in "$SSL"/* "$SSL"/.[!.]*; do
    if [[ -e "$file" && "${file##*/}" != ".gitkeep" ]]; then
      files="${files:+${files} }${file##*/}"
    fi
  done
  echo "$files"
}

# fingerprint <file>: the SHA-256 fingerprint of a certificate
fingerprint() {
  openssl x509 -noout -fingerprint -sha256 -in "$1" 2> /dev/null
}

# issued_by_pebble: ssl.crt is a certificate of Pebble
# wait_for runs it
# shellcheck disable=SC2329
issued_by_pebble() {
  [[ "$(issuer "${SSL}/ssl.crt")" == "Pebble Intermediate CA"* ]]
}

# changed_from <fingerprint>: ssl.crt is another certificate
# wait_for runs it
# shellcheck disable=SC2329
changed_from() {
  [[ -f "${SSL}/ssl.crt" && "$(fingerprint "${SSL}/ssl.crt")" != "$1" ]] && issued_by_pebble
}

# acme_status: the status of the last check of the service acme
acme_status() {
  docker exec acme cat /run/acme-status 2> /dev/null
}

# status_ok: the last check of the service acme succeeded
# wait_for runs it
# shellcheck disable=SC2329
status_ok() {
  [[ "$(acme_status)" == "ok" ]]
}

# logged <container> <text>: the log of a container has the text
# wait_for runs it
# shellcheck disable=SC2329
logged() {
  docker logs "$1" 2>&1 | grep -qF "$2"
}

# self_signed <days>: a self-signed certificate of the names with the key of ssl.key into ssl.crt, valid for the days
# run_check runs it
# shellcheck disable=SC2329
self_signed() {
  docker exec acme openssl req -x509 -key /ssl/ssl.key -days "$1" -subj /CN=demo.acme.test \
    -addext 'subjectAltName=DNS:demo.acme.test,DNS:*.acme.test' -out /ssl/.test.crt &&
    docker exec acme chown "$(id -u):$(id -g)" /ssl/.test.crt && mv -f "${SSL}/.test.crt" "${SSL}/ssl.crt"
}

section "the stand-ins of the CA and of the DNS provider"
for image in "$PEBBLE" "$CHALLTESTSRV" "$NGINX" "$ALPINE"; do
  if ! docker image inspect "$image" > /dev/null 2>&1; then
    run_check "pull ${image}" docker pull --quiet "$image"
  fi
done
# the root of the TLS certificate of Pebble (the one of its directory), for lego
id="$(docker create "$PEBBLE")"
docker cp "${id}:/test/certs/pebble.minica.pem" "${TESTDIR}/pebble.minica.pem" > /dev/null
docker rm "$id" > /dev/null
# the configuration of Pebble with one profile, certificates of 90 days: its default one has a short-lived profile too
cat > "${TESTDIR}/pebble.json" << 'EOF'
{
  "pebble": {
    "listenAddress": "0.0.0.0:14000",
    "managementListenAddress": "0.0.0.0:15000",
    "certificate": "/test/certs/localhost/cert.pem",
    "privateKey": "/test/certs/localhost/key.pem",
    "httpPort": 5002,
    "tlsPort": 5001,
    "ocspResponderURL": "",
    "externalAccountBindingRequired": false,
    "retryAfter": {"authz": 1, "order": 1},
    "keyAlgorithm": "ecdsa",
    "profiles": {"default": {"description": "90 days", "validityPeriod": 7776000}}
  }
}
EOF
check "the root of the TLS certificate of Pebble" "yes" "$([[ -s "${TESTDIR}/pebble.minica.pem" ]] && echo yes)"
# the exec provider of lego: the TXT record of the challenge in the DNS server of Pebble (its management API)
cat > "${TESTDIR}/dns.sh" << 'EOF'
#!/bin/sh
# dns.sh present|cleanup <fqdn> <value>: the TXT record of the DNS-01 challenge in pebble-challtestsrv
case "$1" in
  present) path=set-txt ;;
  cleanup) path=clear-txt ;;
  *) exit 0 ;;
esac
wget -q -O /dev/null --post-data "{\"host\":\"$2\",\"value\":\"$3\"}" "http://acme-test-dns:8055/${path}"
EOF
chmod 755 "${TESTDIR}/dns.sh"
cat > "${TESTDIR}/compose.yml" << EOF
services:
  acme:
    environment:
      - LEGO_CA_CERTIFICATES=/opt/test/pebble.minica.pem
      - EXEC_PATH=/opt/test/dns.sh
    volumes:
      - ${TESTDIR}:/opt/test:ro
  pebble:
    image: ${PEBBLE}
    container_name: acme-test-pebble
    # the name of the TLS certificate of Pebble
    networks:
      default:
        aliases: [pebble]
    command: ["-config", "/opt/test/pebble.json", "-dnsserver", "acme-test-dns:8053"]
    volumes:
      - ${TESTDIR}:/opt/test:ro
    environment:
      - PEBBLE_VA_NOSLEEP=1
      - PEBBLE_WFE_NONCEREJECT=0
  dns:
    image: ${CHALLTESTSRV}
    container_name: acme-test-dns
    command: ["-defaultIPv4", "", "-defaultIPv6", "", "-http01", "", "-https01", "", "-tlsalpn01", "", "-doh", "",
      "-dnsserver", ":8053", "-management", ":8055"]
EOF
cp "${MCLOUD}/.env.original" "${MCLOUD}/.env"
set_env STF_URL "https://demo.acme.test"
set_env ACME_EMAIL "admin@acme.test"
set_env ACME_DNS_PROVIDER "exec"
set_env ACME_DOMAINS "demo.acme.test,*.acme.test"
set_env ACME_SERVER "https://pebble:14000/dir"
# no check of the propagation of the TXT record: the DNS server of Pebble is no authoritative one of a zone
set_env ACME_OPTIONS "--dns.propagation-wait 1s"
set_env ACME_CHECK_SECONDS 2
set_env ACME_RETRY_SECONDS 2
run_check "the CA and the DNS server start" compose up -d pebble dns

section "ACME_ENABLED=false"
run_check "the service acme starts" compose up -d acme
run_check "it says the certificate is not renewed" wait_for 120 logged acme "ACME_ENABLED of .env is not true"
check "its status is ok" "ok" "$(acme_status)"
check "it writes no certificate" "" "$(ssl_files)"

section "the first certificate"
set_env ACME_ENABLED true
run_check "the service acme starts with ACME_ENABLED=true" compose up -d acme
if ! run_check "it writes a certificate of Pebble" wait_for 180 issued_by_pebble; then
  docker logs acme 2>&1 | tail -n 30 | sed 's/^/       /'
fi
run_check "its status is ok" wait_for 30 status_ok
check "the certificate is valid for 90 days" "yes" \
  "$(openssl x509 -noout -checkend $((89 * 86400)) -in "${SSL}/ssl.crt" > /dev/null && echo yes)"
check "the certificate is of the names of ACME_DOMAINS" "*.acme.test demo.acme.test" "$(names "${SSL}/ssl.crt")"
check "ssl.key is the key of the certificate" "$(pubkey "${SSL}/ssl.crt")" "$(pubkey "${SSL}/ssl.key")"
check_contains "a new key is EC P-256 (ACME_KEY_TYPE ec256)" "prime256v1" \
  "$(
    openssl pkey -noout -text -in "${SSL}/ssl.key" 2> /dev/null
    openssl ec -noout -text -in "${SSL}/ssl.key" 2> /dev/null
  )"
check "ssl.key is readable for the owner of the folder only" "600 $(id -u)" "$(mode_owner "${SSL}/ssl.key")"
check "ssl.crt belongs to the owner of the folder" "644 $(id -u)" "$(mode_owner "${SSL}/ssl.crt")"
check "no temporary file stays" "ssl.crt ssl.key" "$(ssl_files)"
check "lego keeps no copy of the key" "" \
  "$(docker exec acme sh -c 'ls /data/lego/certificates/*.key /data/work 2> /dev/null')"
check_contains "the log says the certificate is valid" "The new certificate of ${NAMES} is valid until" "$(docker logs acme 2>&1)"

section "a renewal"
KEY_PUB="$(pubkey "${SSL}/ssl.key")"
run_check "a certificate that expires within ACME_RENEW_DAYS" self_signed 2
OLD="$(fingerprint "${SSL}/ssl.crt")"
run_check "the service acme gets a new one" wait_for 120 changed_from "$OLD"
check "the new certificate keeps the key of ssl.key" "$KEY_PUB" "$(pubkey "${SSL}/ssl.crt")"
check "ssl.key is the same key" "$KEY_PUB" "$(pubkey "${SSL}/ssl.key")"
check_contains "the log says why" "it expires on" "$(docker logs acme 2>&1)"
check_contains "the log says the key is kept" "The new certificate keeps the key of ssl.key." "$(docker logs acme 2>&1)"
run_check "a check after the renewal" wait_for 30 logged acme "is valid until $(end_date "${SSL}/ssl.crt"), the next check"
VALID="$(fingerprint "${SSL}/ssl.crt")"
RENEWALS="$(docker logs acme 2>&1 | grep -c 'A new certificate of')"
sleep 5
check "a valid certificate is not renewed" "$RENEWALS" "$(docker logs acme 2>&1 | grep -c 'A new certificate of')"
check "it stays" "$VALID" "$(fingerprint "${SSL}/ssl.crt")"

section "a new key"
echo "not a key" > "${SSL}/ssl.key"
run_check "the service acme gets a certificate for a key it cannot use" wait_for 120 changed_from "$VALID"
check "ssl.key is the new key of the certificate" "$(pubkey "${SSL}/ssl.crt")" "$(pubkey "${SSL}/ssl.key")"
check_not_contains "the new key is another one" "$KEY_PUB" "$(pubkey "${SSL}/ssl.key")"
check "ssl.key is readable for the owner of the folder only" "600 $(id -u)" "$(mode_owner "${SSL}/ssl.key")"
check_contains "the log says the nodes need a new invite" "the nodes and the Android agents that pin the old one" \
  "$(docker logs acme 2>&1)"

section "a failure"
FAILED_CRT="$(fingerprint "${SSL}/ssl.crt")"
run_check "the DNS server stops" compose stop dns
set_env ACME_DOMAINS "demo.acme.test,*.acme.test,other.acme.test"
run_check "the service acme starts with another name" compose up -d acme
run_check "its status is fail" wait_for 180 sh -c 'docker exec acme grep -q "^fail" /run/acme-status'
check "the certificate stays" "$FAILED_CRT" "$(fingerprint "${SSL}/ssl.crt")"
check_contains "the log says the current one stays" "the current one stays" "$(docker logs acme 2>&1)"
check "no temporary file stays" "ssl.crt ssl.key" "$(ssl_files)"
run_check "the DNS server starts again" compose start dns
run_check "the next try gets the certificate" wait_for 120 changed_from "$FAILED_CRT"
check "the certificate is of the new name" "*.acme.test demo.acme.test other.acme.test" "$(names "${SSL}/ssl.crt")"
compose down -v > /dev/null 2>&1

section "the reload of nginx"
RELOAD_SSL="${WORK}/reload-ssl"
mkdir -p "$RELOAD_SSL"
cp "${SSL}/ssl.crt" "${SSL}/ssl.key" "$RELOAD_SSL/"
cat > "${WORK}/nginx.conf" << 'EOF'
events {}
http {
  server {
    listen 443 ssl;
    ssl_certificate /etc/nginx/ssl/ssl.crt;
    ssl_certificate_key /etc/nginx/ssl/ssl.key;
    return 200 "ok\n";
  }
}
EOF
# start_nginx <ACME_ENABLED>: nginx with ssl-reload.sh in its entrypoint, as stf-proxy and mcloud-mdm-mqtt
# run_check runs it
# shellcheck disable=SC2329
start_nginx() {
  docker rm -f acme-test-nginx > /dev/null 2>&1
  docker run -d --name acme-test-nginx -p 127.0.0.1:18448:443 -e "ACME_ENABLED=$1" -e SSL_RELOAD_SECONDS=1 \
    -v "${WORK}/nginx.conf:/etc/nginx/nginx.conf:ro" -v "${RELOAD_SSL}:/etc/nginx/ssl:ro" \
    -v "${REPO}/configuration/acme/ssl-reload.sh:/docker-entrypoint.d/90-ssl-reload.sh:ro" "$NGINX" > /dev/null
}

# served: the fingerprint of the certificate nginx serves
served() {
  openssl s_client -connect 127.0.0.1:18448 -servername demo.acme.test < /dev/null 2> /dev/null |
    openssl x509 -noout -fingerprint -sha256 2> /dev/null
}

# serves <fingerprint>: nginx serves the certificate
# wait_for runs it
# shellcheck disable=SC2329
serves() {
  [[ "$(served)" == "$1" ]]
}

# new_pair: another self-signed certificate and key into the folder of nginx (the key first, as acme.sh)
# run_check runs it
# shellcheck disable=SC2329
new_pair() {
  docker run --rm -v "${RELOAD_SSL}:/out" "$ALPINE" sh -c "apk add --no-cache --quiet openssl > /dev/null &&
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj /CN=demo.acme.test \
      -keyout /out/.new.key -out /out/.new.crt 2> /dev/null && chown $(id -u):$(id -g) /out/.new.key /out/.new.crt" &&
    mv -f "${RELOAD_SSL}/.new.key" "${RELOAD_SSL}/ssl.key" && mv -f "${RELOAD_SSL}/.new.crt" "${RELOAD_SSL}/ssl.crt"
}

run_check "nginx starts with ACME_ENABLED=true" start_nginx true
run_check "it serves the certificate" wait_for 30 serves "$(fingerprint "${RELOAD_SSL}/ssl.crt")"
run_check "the entrypoint starts the check" wait_for 10 logged acme-test-nginx "is checked every 1 seconds"
run_check "a new pair" new_pair
run_check "nginx serves the new certificate" wait_for 30 serves "$(fingerprint "${RELOAD_SSL}/ssl.crt")"
check_contains "the log says nginx is reloaded" "nginx is reloaded." "$(docker logs acme-test-nginx 2>&1)"
SERVED="$(served)"
# a certificate without its key: nginx -t refuses it
cp "${SSL}/ssl.crt" "${RELOAD_SSL}/ssl.crt"
run_check "the log says nginx keeps its certificate for a pair nginx -t refuses" \
  wait_for 30 logged acme-test-nginx "nginx keeps the one it has: nginx -t fails"
check "nginx serves the certificate it has" "$SERVED" "$(served)"
check "nginx runs" "true" "$(docker inspect -f '{{.State.Running}}' acme-test-nginx 2> /dev/null)"

section "the reload of nginx with ACME_ENABLED=false"
run_check "a new pair" new_pair
run_check "nginx starts with ACME_ENABLED=false" start_nginx false
CURRENT="$(fingerprint "${RELOAD_SSL}/ssl.crt")"
run_check "it serves the certificate" wait_for 30 serves "$CURRENT"
run_check "another pair" new_pair
sleep 4
check "nginx keeps the certificate it read" "$CURRENT" "$(served)"
check_not_contains "the entrypoint starts no check" "is checked every" "$(docker logs acme-test-nginx 2>&1)"

finish

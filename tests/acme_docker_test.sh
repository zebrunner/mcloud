#!/bin/bash
# Tests of the service acme in docker (README.md#acme) with Pebble, the test CA of Let's Encrypt, and its DNS server
# (pebble-challtestsrv): lego of the alpine image gets the certificate with the DNS-01 challenge (the exec provider of
# lego writes the TXT record into the DNS server of Pebble), the files and their owner, a renewal with the same key,
# the reload of nginx by configuration/acme/ssl-reload.sh (and nothing without ACME_ENABLED=true), a new pair nginx -t
# refuses and a failed renewal that keeps the certificate. The containers have fixed names and use the ports
# 18443-18444 of the host.
source "$(dirname "$0")/lib.sh"

require_cmd docker
require_cmd openssl
docker info > /dev/null 2>&1 || skip "requires a running docker"
docker compose version > /dev/null 2>&1 || skip "requires docker compose"
if [[ -n "$(docker ps -aq --filter name='^/(acme|acme-test-pebble|acme-test-dns|acme-test-nginx|acme-test-nginx-off)$')" ]]; then
  skip "the containers of acme exist on this machine"
fi

MCLOUD="${WORK}/mcloud"
SSL="${MCLOUD}/configuration/stf-proxy/ssl"
TAG_NGINX="$(sed -n 's/^TAG_NGINX=//p' "${REPO}/.env.original")"
PEBBLE="ghcr.io/letsencrypt/pebble:2.10.3"
PEBBLE_DNS="ghcr.io/letsencrypt/pebble-challtestsrv:2.10.3"
copy_repo "$MCLOUD"
network_created=""
docker network inspect infra > /dev/null 2>&1 || network_created=1

# cleanup: removes the containers, the volume of acme and the network of the test
# the EXIT trap of tests/lib.sh runs it
# shellcheck disable=SC2329
cleanup() {
  docker rm -f acme-test-pebble acme-test-dns acme-test-nginx acme-test-nginx-off > /dev/null 2>&1
  if [[ -f "${MCLOUD}/.env" ]]; then
    (cd "$MCLOUD" && docker compose --profile acme down --volumes > /dev/null 2>&1)
  fi
  if [[ -n "$network_created" ]]; then
    docker network rm infra > /dev/null 2>&1
  fi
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

# set_env <name> <value>: a setting of .env of the copy
set_env() {
  sed -i.orig "s|^$1=.*|$1=$2|" "${MCLOUD}/.env"
}

# up_acme: (re)creates the service acme with the settings of .env
# shellcheck disable=SC2329 # called through run_check
up_acme() {
  (cd "$MCLOUD" && docker compose --profile acme up -d --force-recreate acme > /dev/null 2>&1)
}

# stop_acme: stops the service acme, none of its checks runs until up_acme
# shellcheck disable=SC2329 # called through run_check
stop_acme() {
  (cd "$MCLOUD" && docker compose --profile acme stop acme > /dev/null 2>&1)
}

# serial <file>: the serial number of a certificate
serial() {
  openssl x509 -noout -serial -in "$1" 2> /dev/null
}

# served <port>: the serial number of the certificate nginx serves on the port of the host
served() {
  openssl s_client -connect "127.0.0.1:$1" -servername mcloud.test < /dev/null 2> /dev/null | openssl x509 -noout -serial 2> /dev/null
}

# serves <port> <serial>: nginx serves the certificate of the serial number on the port
# shellcheck disable=SC2329 # called through wait_for
serves() {
  [[ -n "$2" && "$(served "$1")" == "$2" ]]
}

# new_serial <serial>: ssl.crt has another serial number than this one
# shellcheck disable=SC2329 # called through wait_for
new_serial() {
  local current
  current="$(serial "${SSL}/ssl.crt")"
  [[ -n "$current" && "$current" != "$1" ]]
}

# status_is <text>: the status of the last check of acme starts with the text
# shellcheck disable=SC2329 # called through wait_for
status_is() {
  [[ "$(docker exec acme cat /run/acme-status 2> /dev/null)" == "$1"* ]]
}

# validity_of_ca: the validity of the certificates of the CA that acme writes after a new certificate is 89 or 90 days
# (the whole days of -checkend by the second of the check)
validity_of_ca() {
  docker exec acme cat /data/validity-days 2> /dev/null | grep -qxE '89|90'
}

# log_has <container> <text>: the log of the container has the text
# shellcheck disable=SC2329 # called through wait_for
log_has() {
  docker logs "$1" 2>&1 | grep -qF "$2"
}

# log_count <container> <text>: the number of the lines of the log of the container with the text
log_count() {
  docker logs "$1" 2>&1 | grep -cF "$2"
}

# log_count_above <container> <count> <text>: the log of the container has more lines with the text than the count
# shellcheck disable=SC2329 # called through wait_for
log_count_above() {
  [[ "$(log_count "$1" "$3")" -gt "$2" ]]
}

# expiring: ssl.crt replaced by a self-signed certificate of mcloud.test with its key, valid for 10 days: acme renews it
expiring() {
  openssl req -x509 -key "${SSL}/ssl.key" -days 10 -subj /CN=mcloud.test -addext subjectAltName=DNS:mcloud.test \
    -out "${WORK}/expiring.crt" 2> /dev/null && cp "${WORK}/expiring.crt" "${SSL}/ssl.crt"
}

# file_owner <file>: the uid:gid of a file
file_owner() {
  stat -c '%u:%g' "$1" 2> /dev/null || stat -f '%u:%g' "$1"
}

section "the CA"
if [[ -n "$network_created" ]]; then
  docker network create infra > /dev/null
fi
run_check "the DNS server of Pebble starts" docker run -d --name acme-test-dns --network infra "$PEBBLE_DNS" \
  -defaultIPv4 "" -defaultIPv6 "" -http01 "" -https01 "" -tlsalpn01 "" -doh ""
# one profile of 90 days, as the certificates of Let's Encrypt (Pebble may give a short-lived one otherwise)
cat > "${WORK}/pebble.json" << 'JSON'
{
  "pebble": {
    "listenAddress": "0.0.0.0:14000",
    "managementListenAddress": "0.0.0.0:15000",
    "certificate": "test/certs/localhost/cert.pem",
    "privateKey": "test/certs/localhost/key.pem",
    "httpPort": 5002,
    "tlsPort": 5001,
    "externalAccountBindingRequired": false,
    "profiles": {"default": {"description": "90 days", "validityPeriod": 7776000}}
  }
}
JSON
run_check "Pebble starts" docker run -d --name acme-test-pebble --network infra --network-alias pebble \
  -e PEBBLE_VA_NOSLEEP=1 -e PEBBLE_AUTHZREUSE=0 -v "${WORK}/pebble.json:/pebble.json:ro" "$PEBBLE" \
  -config /pebble.json -dnsserver acme-test-dns:8053

# the copy: https on mcloud.test, the exec provider of lego writes the TXT record into the DNS server of Pebble; the
# certificate of Pebble is of localhost, lego skips its check (a test option of ACME_OPTIONS)
cp "${REPO}/.env.original" "${MCLOUD}/.env"
cp "${REPO}/variables.env.original" "${MCLOUD}/variables.env"
set_env STF_URL https://mcloud.test:443
set_env ACME_ENABLED true
set_env ACME_EMAIL admin@mcloud.test
set_env ACME_DNS_PROVIDER exec
set_env ACME_SERVER https://pebble:14000/dir
set_env ACME_OPTIONS "--tls-skip-verify --dns.propagation-wait 1s"
# a project of its own: the down of the test removes its volume only
printf 'ACME_CHECK_SECONDS=5\nACME_RETRY_SECONDS=5\nCOMPOSE_PROJECT_NAME=mcloud-acme-test\n' >> "${MCLOUD}/.env"
cat > "${MCLOUD}/configuration/acme/test-dns.sh" << 'EOF'
#!/bin/bash
# the exec provider of lego: present|cleanup <fqdn> <value>, the TXT record of the DNS server of Pebble
case "$1" in
present) wget -q -O /dev/null --post-data "{\"host\":\"$2\",\"value\":\"$3\"}" http://acme-test-dns:8055/set-txt ;;
cleanup) wget -q -O /dev/null --post-data "{\"host\":\"$2\"}" http://acme-test-dns:8055/clear-txt ;;
esac
EOF
chmod +x "${MCLOUD}/configuration/acme/test-dns.sh"
printf 'EXEC_PATH=/opt/acme/test-dns.sh\nLEGO_DISABLE_CNAME_SUPPORT=true\n' > "${MCLOUD}/acme.env"
chmod 600 "${MCLOUD}/acme.env"

section "the first certificate"
run_check "acme starts" up_acme
run_check "acme gets the certificate" wait_for 180 test -f "${SSL}/ssl.crt"
run_check "acme is healthy after the certificate" wait_for 60 status_is ok
check_contains "the certificate of Pebble" "Pebble" "$(openssl x509 -noout -issuer -in "${SSL}/ssl.crt")"
check_contains "the certificate of the host of STF_URL" "DNS:mcloud.test" "$(openssl x509 -noout -text -in "${SSL}/ssl.crt")"
check "the certificate of the key" "same" \
  "$([[ "$(openssl x509 -noout -pubkey -in "${SSL}/ssl.crt")" == "$(openssl pkey -pubout -in "${SSL}/ssl.key")" ]] && echo same)"
check "the files belong to the owner of the folder" "$(file_owner "$SSL") $(file_owner "$SSL")" \
  "$(file_owner "${SSL}/ssl.crt") $(file_owner "${SSL}/ssl.key")"
# shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
check "the key is readable for its owner only" "-rw-------" "$(ls -l "${SSL}/ssl.key" | cut -c1-10)"
check "no file of the rename stays" "" "$(find "$SSL" -name '.ssl.*')"
check_contains "a new key for the first certificate" "The new certificate gets a new key (ec256)" "$(docker logs acme 2>&1)"
check_contains "the banner of acme" "acme $(docker exec acme lego --version | awk '{print $3}')" "$(docker logs acme 2>&1 | head -1)"
check_not_contains "the credentials stay out of the log" "EXEC_PATH" "$(docker logs acme 2>&1)"
run_check "the next check keeps the valid certificate" wait_for 30 log_has acme "The certificate of mcloud.test is valid until"
first="$(serial "${SSL}/ssl.crt")"
key="$(openssl pkey -pubout -in "${SSL}/ssl.key")"

# nginx with the reload of a new certificate, as stf-proxy and mcloud-mdm-mqtt: with ACME_ENABLED=true and without it
cat > "${WORK}/nginx.conf" << 'EOF'
events {}
http {
  server {
    listen 443 ssl;
    ssl_certificate /etc/nginx/ssl/ssl.crt;
    ssl_certificate_key /etc/nginx/ssl/ssl.key;
    return 204;
  }
}
EOF
for name in acme-test-nginx acme-test-nginx-off; do
  port=18443
  enabled=true
  if [[ "$name" == acme-test-nginx-off ]]; then
    port=18444
    enabled=false
  fi
  run_check "${name} starts" docker run -d --name "$name" -p "127.0.0.1:${port}:443" -e ACME_ENABLED="$enabled" \
    -e SSL_RELOAD_SECONDS=1 -v "${WORK}/nginx.conf:/etc/nginx/nginx.conf:ro" -v "${SSL}:/etc/nginx/ssl:ro" \
    -v "${MCLOUD}/configuration/acme/ssl-reload.sh:/docker-entrypoint.d/90-ssl-reload.sh:ro" "nginx:${TAG_NGINX}"
done
run_check "nginx serves the certificate" wait_for 30 serves 18443 "$first"
run_check "nginx without ACME serves the certificate" wait_for 30 serves 18444 "$first"
check_contains "the reload of the certificate with ACME" "is checked every 1 seconds" "$(docker logs acme-test-nginx 2>&1)"
check_not_contains "no reload without ACME" "is checked every" "$(docker logs acme-test-nginx-off 2>&1)"

section "a renewal"
# the lines of the log so far: the ones of this renewal and of the check after it come after them
renewed="$(log_count acme "The new certificate of mcloud.test is valid until")"
kept="$(log_count acme "The certificate of mcloud.test is valid until")"
expiring
expired_serial="$(serial "${SSL}/ssl.crt")"
run_check "acme renews a certificate within ACME_RENEW_DAYS" wait_for 180 new_serial "$expired_serial"
check "the renewal keeps the key" "$key" "$(openssl pkey -pubout -in "${SSL}/ssl.key")"
run_check "the renewal says so" wait_for 30 log_has acme "The new certificate keeps the key of ssl.key."
# the new ssl.crt is there before the end of the renewal: acme logs its end after it wrote the validity
run_check "the renewal ends" wait_for 30 log_count_above acme "$renewed" "The new certificate of mcloud.test is valid until"
run_check "a valid certificate is kept" wait_for 30 log_count_above acme "$kept" "The certificate of mcloud.test is valid until"
second="$(serial "${SSL}/ssl.crt")"
check "the validity of the certificates of the CA" "yes" "$(validity_of_ca && echo yes)"
run_check "nginx serves the new certificate without a restart" wait_for 30 serves 18443 "$second"
run_check "nginx tells about its reload" wait_for 10 log_has acme-test-nginx "nginx is reloaded"
check "nginx without ACME keeps the certificate it read" "$first" "$(served 18444)"
# ACME_RENEW_DAYS longer than the 90 days of the certificates of Pebble: a third of them instead, no renewal every check
set_env ACME_RENEW_DAYS 100
run_check "acme with ACME_RENEW_DAYS longer than the certificates" up_acme
run_check "acme keeps the certificate" wait_for 60 log_has acme "The certificate of mcloud.test is valid until"
sleep 12
check "no renewal at every check" "$second" "$(serial "${SSL}/ssl.crt")"
set_env ACME_RENEW_DAYS 30
# acme stays stopped until the failed renewal: a check would renew the pair of the next section (a key of another
# certificate) while the DNS server is up, and could still install it over the expiring certificate of the failed one
run_check "acme stops" stop_acme

section "a pair nginx refuses"
cp "${SSL}/ssl.key" "${WORK}/ssl.key"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "${SSL}/ssl.key" 2> /dev/null
run_check "nginx -t refuses a key of another certificate" wait_for 15 log_has acme-test-nginx "nginx keeps the one it has: nginx -t fails"
check "nginx serves the certificate it has" "$second" "$(served 18443)"
cp "${WORK}/ssl.key" "${SSL}/ssl.key"

section "a failed renewal"
docker stop acme-test-dns > /dev/null
expiring
expired_serial="$(serial "${SSL}/ssl.crt")"
# a new account with the CA: Pebble reuses a valid authorization of the account for 1 order in 100 even with
# PEBBLE_AUTHZREUSE=0 (rand.Intn(100) > 0 of its wfe.go), and that renewal needs no DNS server
set_env ACME_EMAIL renewal@mcloud.test
run_check "acme without the DNS server" up_acme
run_check "a failed renewal is the status of acme" wait_for 180 status_is fail
check_contains "a failed renewal is logged" "No new certificate of mcloud.test" "$(docker logs acme 2>&1)"
check "a failed renewal keeps the certificate" "$expired_serial" "$(serial "${SSL}/ssl.crt")"
check "a failed renewal keeps the key" "$key" "$(openssl pkey -pubout -in "${SSL}/ssl.key")"
docker start acme-test-dns > /dev/null
run_check "the next try renews it" wait_for 120 new_serial "$expired_serial"

section "invalid settings"
set_env ACME_EMAIL ""
cp "${SSL}/ssl.crt" "${WORK}/ssl.crt"
run_check "acme with invalid settings" up_acme
run_check "invalid settings are the status of acme" wait_for 60 status_is fail
check_contains "invalid settings are logged" "ACME_EMAIL '' is not an email address" "$(docker logs acme 2>&1)"
check "invalid settings change nothing" "same" "$(cmp -s "${SSL}/ssl.crt" "${WORK}/ssl.crt" && echo same)"

finish

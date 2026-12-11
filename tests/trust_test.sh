#!/bin/bash
# Tests of patch/trust.sh without docker: the CA of a certificate of stf-proxy of no public CA the STF units and the MDM
# trust (README.md#https), with the certificates openssl makes here: a self-signed one, one of a private CA with and
# without ca.crt, a ca.crt of another CA, http; the file of the CA and STF_URL_CA_FILE of .env written by write_trust.
source "$(dirname "$0")/lib.sh"
require_cmd openssl
export UI_COLOR=never UI_ASCII=true COLUMNS=80
# shellcheck source=../patch/utility.sh
source "${REPO}/patch/utility.sh"
# shellcheck source=../patch/ui.sh
source "${REPO}/patch/ui.sh"
# shellcheck source=../patch/wireguard.sh
source "${REPO}/patch/wireguard.sh"
# shellcheck source=../patch/trust.sh
source "${REPO}/patch/trust.sh"

# a folder of MCloud with .env and the folder of the certificate
DIR="${WORK}/mcloud"
SSL="${DIR}/configuration/stf-proxy/ssl"
CERTS="${WORK}/certs"
mkdir -p "$SSL" "$CERTS"
cd "$DIR" || exit 1
printf 'STF_URL=https://192.0.2.10:443\nSTF_URL_CA_FILE=\n' > .env

# self_signed <name>: a self-signed certificate of 192.0.2.10 (no CA, as a LAN without a DNS name has) and its key
self_signed() {
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=192.0.2.10 \
    -keyout "${CERTS}/$1.key" -out "${CERTS}/$1.crt" > /dev/null 2>&1
}

# ca <name>: the root certificate of a private CA and its key
ca() {
  printf 'basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n' > "${CERTS}/ca.ext"
  openssl req -new -newkey rsa:2048 -nodes -subj "/CN=Test CA $1" -keyout "${CERTS}/$1.key" -out "${CERTS}/$1.csr" > /dev/null 2>&1
  openssl x509 -req -in "${CERTS}/$1.csr" -signkey "${CERTS}/$1.key" -days 2 -extfile "${CERTS}/ca.ext" \
    -out "${CERTS}/$1.crt" > /dev/null 2>&1
}

# issued <name> <CA>: a certificate of 192.0.2.10 the CA issued and its key
issued() {
  printf 'subjectAltName=IP:192.0.2.10\n' > "${CERTS}/leaf.ext"
  openssl req -new -newkey rsa:2048 -nodes -subj /CN=192.0.2.10 -keyout "${CERTS}/$1.key" -out "${CERTS}/$1.csr" > /dev/null 2>&1
  openssl x509 -req -in "${CERTS}/$1.csr" -CA "${CERTS}/$2.crt" -CAkey "${CERTS}/$2.key" -set_serial "$RANDOM" -days 2 \
    -extfile "${CERTS}/leaf.ext" -out "${CERTS}/$1.crt" > /dev/null 2>&1
}

# use <certificate file>...: ssl.crt of stf-proxy, the files one after another (a chain), no ca.crt
use() {
  cat "$@" > "${SSL}/ssl.crt"
  rm -f "${SSL}/ca.crt"
}

# anchor: the status of trust_anchor and the subject of the CA it prints, "<status> <subject>"
anchor() {
  local pem status
  pem="$(trust_anchor)"
  status=$?
  echo "${status} $(printf '%s\n' "$pem" | openssl x509 -noout -subject -nameopt RFC2253 2> /dev/null | sed 's/^subject= *//')"
}

# value: STF_URL_CA_FILE of .env
value() {
  sed -n 's/^STF_URL_CA_FILE=//p' .env
}

# files: the files of the CA of configuration/ca
files() {
  find "$TRUST_DIR" -name 'ca-*.pem' 2> /dev/null | sed 's|.*/||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'
}

self_signed self
ca root
issued leaf root
ca other

section "the certificate of the user"
use "${CERTS}/self.crt"
check "a self-signed certificate is its own CA" "0 CN=192.0.2.10" "$(anchor)"
use "${CERTS}/leaf.crt"
check "a certificate of a private CA without its CA" "3 " "$(anchor)"
use "${CERTS}/leaf.crt" "${CERTS}/root.crt"
check "the self-signed root of the chain of ssl.crt is its CA" "0 CN=Test CA root" "$(anchor)"
use "${CERTS}/leaf.crt"
cp "${CERTS}/root.crt" "${SSL}/ca.crt"
check "ca.crt is the CA of a certificate of a private CA" "0 CN=Test CA root" "$(anchor)"
cat "${CERTS}/root.key" "${CERTS}/root.crt" > "${SSL}/ca.crt"
check "only the certificates of ca.crt are taken, never a key" "" "$(trust_anchor | grep -e 'PRIVATE KEY')"
cp "${CERTS}/other.crt" "${SSL}/ca.crt"
check "ca.crt of another CA" "2 " "$(anchor)"
echo "not a certificate" > "${SSL}/ca.crt"
check "ca.crt without a certificate" "2 " "$(anchor)"
use "${CERTS}/self.crt"
cp "${CERTS}/root.crt" "${SSL}/ca.crt"
check "ca.crt of another certificate than a self-signed ssl.crt" "2 " "$(anchor)"
use "${CERTS}/leaf.crt"
if SSL_CERT_FILE="${CERTS}/root.crt" openssl verify -untrusted "${SSL}/ssl.crt" "${SSL}/ssl.crt" > /dev/null 2>&1; then
  check "a certificate the CAs of the server verify needs no CA" "1 " "$(SSL_CERT_FILE="${CERTS}/root.crt" anchor)"
else
  skip_check "a certificate the CAs of the server verify needs no CA" "the openssl of this machine has no SSL_CERT_FILE"
fi
use "${CERTS}/self.crt"
printf 'STF_URL=http://192.0.2.10:8082\nSTF_URL_CA_FILE=\n' > .env
check "http needs no CA" "1 " "$(anchor)"
printf 'STF_URL=https://192.0.2.10:443\nSTF_URL_CA_FILE=\n' > .env
rm -f "${SSL}/ssl.crt"
check "no certificate, no CA" "1 " "$(anchor)"
use "${CERTS}/self.crt"
stub openssl 'exit 127'
check "without openssl a self-signed certificate is not told" "1 " "$(PATH="${WORK}/bin:${PATH}" anchor)"
cp "${CERTS}/root.crt" "${SSL}/ca.crt"
check "without openssl ca.crt is taken as it is" "$(cat "${CERTS}/root.crt")" "$(PATH="${WORK}/bin:${PATH}" trust_anchor)"
rm -f "${WORK}/bin/openssl"

section "the CA for the containers"
use "${CERTS}/self.crt"
output="$(write_trust)"
check "write_trust succeeds" "0" "$?"
name="$(trust_certs "${CERTS}/self.crt" | trust_file)"
check "the CA is written by the SHA-256 of its content" "$name" "$(files)"
check "STF_URL_CA_FILE is the CA in the containers" "/etc/mcloud/ca/${name}" "$(value)"
check "the CA is the certificate" "$(trust_certs "${CERTS}/self.crt")" "$(cat "${TRUST_DIR}/${name}")"
# one known file, ls is the same on Linux and macOS
# shellcheck disable=SC2012
check "the containers read the CA as another user" "-rw-r--r--" "$(ls -l "${TRUST_DIR}/${name}" | cut -c1-10)"
# shellcheck disable=SC2012
check "the folder of the CA is readable for the containers" "drwxr-xr-x" "$(ls -ld "$TRUST_DIR" | cut -c1-10)"
check_contains "a new CA is reported" "The STF units and the MDM trust the self-signed certificate of STF_URL (configuration/ca/${name}" "$(unwrap <<< "$output")"
check "the same CA again is not reported" "" "$(write_trust)"
self_signed renewed
use "${CERTS}/renewed.crt"
write_trust > /dev/null
renewed="$(trust_certs "${CERTS}/renewed.crt" | trust_file)"
check "a new certificate replaces the CA" "$renewed" "$(files)"
check "a new certificate has a new STF_URL_CA_FILE" "/etc/mcloud/ca/${renewed}" "$(value)"
use "${CERTS}/leaf.crt"
cp "${CERTS}/root.crt" "${SSL}/ca.crt"
check_contains "the CA of ca.crt is reported" "trust the certificate of STF_URL by its CA of configuration/stf-proxy/ssl/ca.crt" "$(write_trust | unwrap)"
check "the CA of ca.crt is written" "$(trust_certs "${CERTS}/root.crt")" "$(cat "${TRUST_DIR}/$(files)")"
cp "${CERTS}/other.crt" "${SSL}/ca.crt"
output="$(write_trust | unwrap)"
check_contains "ca.crt of another CA is reported" "configuration/stf-proxy/ssl/ca.crt is not the CA of configuration/stf-proxy/ssl/ssl.crt" "$output"
check "ca.crt of another CA: no CA" "" "$(files)"
check "ca.crt of another CA: an empty STF_URL_CA_FILE" "" "$(value)"
check "an empty STF_URL_CA_FILE stays" "1" "$(grep -c '^STF_URL_CA_FILE=$' .env)"
use "${CERTS}/leaf.crt"
check "start does not report a certificate of a private CA without its CA" "" "$(write_trust)"
check_contains "the setup reports a certificate of a private CA without its CA" \
  "For a certificate of a private CA put the certificate of the CA into configuration/stf-proxy/ssl/ca.crt" "$(write_trust setup | unwrap)"
use "${CERTS}/self.crt"
write_trust > /dev/null
printf 'STF_URL=http://192.0.2.10:8082\nSTF_URL_CA_FILE=/etc/mcloud/ca/ca-000000000000.pem\n' > .env
write_trust > /dev/null
check "http removes the CA" "" "$(files)"
check "http empties STF_URL_CA_FILE" "" "$(value)"
printf 'STF_URL=https://192.0.2.10:443\n' > .env
write_trust > /dev/null
check "a .env of an earlier MCloud gets STF_URL_CA_FILE" "/etc/mcloud/ca/$(trust_certs "${CERTS}/self.crt" | trust_file)" "$(value)"
# a file in place of the folder of the CA
rm -rf "$TRUST_DIR"
touch "$TRUST_DIR"
output="$(write_trust)"
check "an unwritable folder of the CA fails" "1" "$?"
check_contains "an unwritable folder of the CA is reported" "configuration/ca/ca-" "$(unwrap <<< "$output")"
check_contains "the fix of an unwritable folder of the CA is told" "is not writable for" "$(unwrap <<< "$output")"
rm -f "$TRUST_DIR"

finish

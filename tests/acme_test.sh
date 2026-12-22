#!/bin/bash
# Tests of the certificate of ACME without docker: the names and the settings of configuration/acme/domains.sh, the
# check, the obtaining and the install of the certificate of configuration/acme/acme.sh with real certificates (openssl)
# and a stub of lego that signs the certificate itself (the service with a CA is checked by tests/acme_docker_test.sh).
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1
require_cmd openssl

SSL_DIR="${WORK}/ssl"
DATA_DIR="${WORK}/data"
STATUS_FILE="${WORK}/status"
mkdir -p "$SSL_DIR"
# shellcheck source=../configuration/acme/acme.sh
source configuration/acme/acme.sh

# one_of <value> <candidates...>: the value when it is one of the candidates (the whole days of -checkend of a
# certificate made in the same second are the days or one less, by the version of openssl)
one_of() {
  local value="$1"
  shift
  case " $* " in
  *" ${value} "*) echo "$value" ;;
  *) echo "'${value}' is not one of $*" ;;
  esac
}

# certificate <dir> <days> <name...>: a self-signed certificate of the names valid for the days as ssl.crt of the dir,
# its key ssl.key (a new one, or the one there with KEEP_KEY=1)
certificate() {
  local dir="$1"
  local days="$2"
  local san=""
  local name
  shift 2
  for name in "$@"; do
    san="${san:+${san},}DNS:${name}"
  done
  if [[ "${KEEP_KEY:-}" != "1" ]]; then
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "${dir}/ssl.key" 2> /dev/null
  fi
  openssl req -x509 -key "${dir}/ssl.key" -days "$days" -subj "/CN=$1" -addext "subjectAltName=${san}" \
    -out "${dir}/ssl.crt" 2> /dev/null
}

section "the names"
check "the host of STF_URL" "mcloud.example.com" "$(acme_domains "" https://mcloud.example.com:443)"
check "the host of STF_URL without a port" "mcloud.example.com" "$(acme_domains "" https://MCloud.Example.com/stf)"
check "ACME_DOMAINS, comma and space separated, in lower case" "a.example.com
*.example.com
b.example.com" "$(acme_domains "A.example.com, *.example.com b.example.com" https://mcloud.example.com)"
check "ACME_DOMAINS of spaces only: the host of STF_URL" "mcloud.example.com" "$(acme_domains " , " https://mcloud.example.com)"
for name in mcloud.example.com '*.example.com' xn--80ak6aa92e.com a-b.c-d.example.io; do
  check "${name} is a name" "0" "$(
    acme_valid_domain "$name"
    echo "$?"
  )"
done
for name in 203.0.113.10 localhost '*.*.example.com' 'a.*.example.com' -a.example.com example.com- 'a b.com' ''; do
  check "'${name}' is no name" "1" "$(
    acme_valid_domain "$name"
    echo "$?"
  )"
done

section "the settings"
check "valid settings" "" "$(acme_problems admin@example.com route53 "" https://mcloud.example.com "" 30)"
check "valid settings with another CA" "" \
  "$(acme_problems admin@example.com cloudflare "*.example.com" https://mcloud.example.com https://ca.example.com/dir 7)"
problems="$(acme_problems "" "" "" https://203.0.113.10 http://ca.example.com x)"
check_contains "an empty email" "ACME_EMAIL '' is not an email address" "$problems"
check_contains "an empty provider" "ACME_DNS_PROVIDER '' is not the code of a DNS provider of lego" "$problems"
check_contains "an address" "'203.0.113.10' is not a DNS name a public CA certifies" "$problems"
check_contains "a CA without https" "ACME_SERVER 'http://ca.example.com' is not the https URL" "$problems"
check_contains "days that are no number" "ACME_RENEW_DAYS 'x' is not a number of days" "$problems"
check "a problem per line" "5" "$(wc -l <<< "$problems" | tr -d ' ')"
check_contains "a wildcard is no file pattern" "'*.*.example.com' is not a DNS name" \
  "$(cd "$WORK" && touch a.example.com && acme_problems a@example.com route53 '*.*.example.com' https://x.example.com "" 30)"

section "the check of the certificate"
STF_URL=https://mcloud.example.com
ACME_DOMAINS=""
ACME_RENEW_DAYS=30
check "no certificate" "there is no certificate" "$(renewal_reason)"
certificate "$SSL_DIR" 90 mcloud.example.com
check "a valid certificate needs none" "" "$(renewal_reason)"
check "the names of a certificate" "mcloud.example.com" "$(certificate_names "${SSL_DIR}/ssl.crt")"
certificate "$SSL_DIR" 20 mcloud.example.com
check_contains "a certificate within ACME_RENEW_DAYS" "within 30 days" "$(renewal_reason)"
ACME_RENEW_DAYS=10
check "a certificate after ACME_RENEW_DAYS" "" "$(renewal_reason)"
ACME_RENEW_DAYS=30
certificate "$SSL_DIR" 90 other.example.com
check "a certificate of another name" "it is not of mcloud.example.com" "$(renewal_reason)"
certificate "$SSL_DIR" 90 '*.example.com'
check "a wildcard is not the name of a host" "it is not of mcloud.example.com" "$(renewal_reason)"
ACME_DOMAINS="*.example.com, mcloud.example.com"
certificate "$SSL_DIR" 90 mcloud.example.com '*.example.com'
check "a certificate of all the names" "" "$(renewal_reason)"
certificate "$SSL_DIR" 90 mcloud.example.com
check "a certificate without a wildcard of the names" "it is not of *.example.com" "$(renewal_reason)"
ACME_DOMAINS=""
cp "${SSL_DIR}/ssl.key" "${WORK}/old.key"
certificate "$SSL_DIR" 90 mcloud.example.com
cp "${WORK}/old.key" "${SSL_DIR}/ssl.key"
check "a key of another certificate" "ssl.key is not the key of ssl.crt" "$(renewal_reason)"
SHARED_SSL_KEY_SHA256="$(file_sha256 "${SSL_DIR}/ssl.key")"
check "the key of the repositories is no usable key" "1" "$(
  usable_key "${SSL_DIR}/ssl.key"
  echo "$?"
)"
SHARED_SSL_KEY_SHA256="219bcec4e1f8bced27b4a335ab9cec720cd1f8bd452ce38cf7121ddbd523aebe"
echo "not a key" > "${WORK}/bad.key"
check "a file that is no key is no usable key" "1" "$(
  usable_key "${WORK}/bad.key"
  echo "$?"
)"

section "a new certificate"
# lego: records its arguments, signs the certificate of the names of --domains with the key of --private-key or a new
# one (<name>.key next to it, as lego does); fails with ${WORK}/lego-fails, writes another name with ${WORK}/lego-other
# shellcheck disable=SC2016 # the stub body is expanded when the stub runs
stub lego '(IFS="|"; echo "lego|$*") >> "${STUB_DIR}/calls.log"
[[ -f "${STUB_DIR}/lego-fails" ]] && echo "acme: error: 403 :: urn:ietf:params:acme:error:unauthorized" && exit 1
path="" key="" names=() san=""
while [[ $# -gt 0 ]]; do
  case "$1" in
  --path) path="$2"; shift ;;
  --domains) names+=("$2"); shift ;;
  --private-key) key="$2"; shift ;;
  esac
  shift
done
[[ -f "${STUB_DIR}/lego-other" ]] && names=(other.example.com)
name="${names[0]/\*/_}"
mkdir -p "${path}/certificates"
if [[ -z "$key" ]]; then
  key="${path}/certificates/${name}.key"
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$key" 2> /dev/null
fi
for n in "${names[@]}"; do san="${san:+${san},}DNS:${n}"; done
openssl req -x509 -key "$key" -days 90 -subj "/CN=${names[0]}" -addext "subjectAltName=${san}" -out "${path}/certificates/${name}.crt" 2> /dev/null'
export STUB_DIR="$WORK"
PATH="${WORK}/bin:${PATH}"
ACME_EMAIL=admin@example.com
ACME_DNS_PROVIDER=route53
ACME_SERVER=""
ACME_OPTIONS="--dns.resolvers 1.1.1.1:53 --dns.propagation-wait 10s"
certificate "$SSL_DIR" 5 mcloud.example.com
cp "${SSL_DIR}/ssl.key" "${WORK}/kept.key"
# shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
key_inode="$(ls -i "${SSL_DIR}/ssl.key" | awk '{print $1}')"
old_crt="$(cat "${SSL_DIR}/ssl.crt")"
reset_calls
output="$(obtain)"
check "a certificate with the key of ssl.key" "0" "$?"
check_contains "the key is kept" "The new certificate keeps the key of ssl.key." "$output"
check "lego with the settings, the names, the options and the key" "--accept-tos|--email|admin@example.com|--server|https://acme-v02.api.letsencrypt.org/directory|--path|${DATA_DIR}/lego|--dns|route53|--domains|mcloud.example.com|--dns.resolvers|1.1.1.1:53|--dns.propagation-wait|10s|run|--private-key|${DATA_DIR}/work/ssl.key" "$(calls lego)"
check "the new certificate is installed" "new" "$([[ "$(cat "${SSL_DIR}/ssl.crt")" != "$old_crt" ]] && echo new)"
check "the new certificate is of the key" "0" "$(
  key_of "${SSL_DIR}/ssl.crt" "${SSL_DIR}/ssl.key"
  echo "$?"
)"
check "the key is the one before" "same" "$(cmp -s "${SSL_DIR}/ssl.key" "${WORK}/kept.key" && echo same)"
# shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
check "an unchanged key is not written again" "$key_inode" "$(ls -i "${SSL_DIR}/ssl.key" | awk '{print $1}')"
# shellcheck disable=SC2012 # known files, ls is the same on Linux and macOS
check "the key is readable for its owner only, the certificate for all" "-rw------- -rw-r--r--" \
  "$(ls -l "${SSL_DIR}/ssl.key" | cut -c1-10) $(ls -l "${SSL_DIR}/ssl.crt" | cut -c1-10)"
check "no copy of the key stays with lego, no file of the rename" "" \
  "$(ls "${DATA_DIR}/lego/certificates/"*.key "$DATA_DIR/work" "${SSL_DIR}"/.ssl.* 2> /dev/null)"
check "the certificate needs no other one" "" "$(renewal_reason)"

rm -f "${SSL_DIR}/ssl.crt" "${SSL_DIR}/ssl.key"
reset_calls
output="$(obtain)"
check "a certificate with a new key" "0" "$?"
check_contains "the new key is reported" "The new certificate gets a new key (ec256)" "$output"
check_contains "lego makes the key" "|--key-type|ec256|" "$(calls lego)"
check_not_contains "no key of lego" "--private-key" "$(calls lego)"
check "the new pair" "" "$(renewal_reason)"
check "no copy of the new key stays with lego" "" "$(ls "${DATA_DIR}/lego/certificates/"*.key 2> /dev/null)"

validity="$(cat "${DATA_DIR}/validity-days")"
check "the validity of the new certificate is kept" "$validity" "$(one_of "$validity" 89 90)"
mkdir -p "${WORK}/short"
certificate "${WORK}/short" 1 mcloud.example.com
days="$(days_left "${WORK}/short/ssl.crt")"
check "the days left of a certificate of a day" "$days" "$(one_of "$days" 0 1)"
certificate "${WORK}/short" 45 mcloud.example.com
days="$(days_left "${WORK}/short/ssl.crt")"
check "the days left of a certificate of 45 days" "$days" "$(one_of "$days" 44 45)"
# ACME_RENEW_DAYS not shorter than the validity: a third of it, no renewal at every check
ACME_RENEW_DAYS=100
check "ACME_RENEW_DAYS of the validity or longer: a third of it" "$((validity / 3))" "$(renew_days)"
check "no renewal of a new certificate with a long ACME_RENEW_DAYS" "" "$(renewal_reason)"
# shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
validity_inode="$(ls -i "${DATA_DIR}/validity-days" | awk '{print $1}')"
rm -f "${SSL_DIR}/ssl.crt"
output="$(obtain)"
validity="$(cat "${DATA_DIR}/validity-days")"
# shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
check "the validity is written aside and renamed over the old one: a reader never sees it empty" "renamed|" \
  "$([[ "$(ls -i "${DATA_DIR}/validity-days" | awk '{print $1}')" != "$validity_inode" ]] && echo renamed)|$(find "$DATA_DIR" -name '.validity-days.*')"
check_contains "a long ACME_RENEW_DAYS is reported" "ACME_RENEW_DAYS 100 is not shorter than the ${validity} days of the new certificate: it is renewed $((validity / 3)) days before its expiry instead" "$output"
ACME_RENEW_DAYS=30
check "a shorter ACME_RENEW_DAYS as it is" "30" "$(renew_days)"
check_not_contains "a shorter ACME_RENEW_DAYS is not reported" "is not shorter than" "$(rm -f "${SSL_DIR}/ssl.crt" && obtain)"

ACME_DOMAINS="*.example.com,mcloud.example.com"
output="$(obtain)"
check "a wildcard first" "0" "$?"
check "the files of a wildcard" "yes" "$([[ -f "${DATA_DIR}/lego/certificates/_.example.com.crt" ]] && echo yes)"
check "the certificate of the wildcard" "*.example.com
mcloud.example.com" "$(certificate_names "${SSL_DIR}/ssl.crt")"
ACME_DOMAINS=""

cp "${SSL_DIR}/ssl.crt" "${WORK}/before.crt"
touch "${WORK}/lego-fails"
output="$(obtain)"
check "a failure of lego fails" "1" "$?"
check_contains "the answer of the CA is in the log" "urn:ietf:params:acme:error:unauthorized" "$output"
check "a failure of lego keeps the certificate" "same" "$(cmp -s "${SSL_DIR}/ssl.crt" "${WORK}/before.crt" && echo same)"
rm -f "${WORK}/lego-fails"
touch "${WORK}/lego-other"
output="$(obtain)"
check "a certificate of another name fails" "1" "$?"
check_contains "a certificate of another name is reported" "lego wrote no certificate of the key" "$output"
check "a certificate of another name is not installed" "same" "$(cmp -s "${SSL_DIR}/ssl.crt" "${WORK}/before.crt" && echo same)"
rm -f "${WORK}/lego-other"

finish

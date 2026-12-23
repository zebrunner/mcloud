#!/bin/bash
# The entrypoint of the service acme (README.md#acme), the certificate of https from an ACME CA with ACME_ENABLED=true:
# it checks the certificate of stf-proxy (configuration/stf-proxy/ssl) at its start and every ACME_CHECK_SECONDS and
# gets a new one with lego and the DNS-01 challenge of ACME_DNS_PROVIDER when it is missing, not of its key, not of
# the names of the settings or expires within ACME_RENEW_DAYS. The new certificate keeps the key of ssl.key (the pins of
# the nodes and of the Android agents stay valid), a new key is made only without a usable one. The new pair is
# checked, written next to the old one and renamed over it: stf-proxy and mcloud-mdm-mqtt read it within a minute
# (configuration/acme/ssl-reload.sh). Only the TXT record of the challenge reaches the DNS provider, no port is opened.
# tests/acme_test.sh sources it: keep the functions compatible with the macOS system bash 3.2.

ACME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# the folder of the certificate of stf-proxy (its owner gets the files), the data of lego (its account with the CA) and
# the status of the last check for the healthcheck
SSL_DIR="${SSL_DIR:-/ssl}"
DATA_DIR="${DATA_DIR:-/data}"
STATUS_FILE="${STATUS_FILE:-/run/acme-status}"
# the type of a new key, when ssl.key is not usable: one of lego
ACME_KEY_TYPE="${ACME_KEY_TYPE:-ec256}"
# the SHA-256 of the key of the self-signed pair the repositories of MCloud and Zebrunner CE had (zebrunner.sh): the
# key is public, a certificate never keeps it
SHARED_SSL_KEY_SHA256="219bcec4e1f8bced27b4a335ab9cec720cd1f8bd452ce38cf7121ddbd523aebe"

# acme_domains and acme_problems, shared with zebrunner.sh
# shellcheck source=domains.sh
source "${ACME_DIR}/domains.sh"

#### Helpers

# log <level> <message>: a line of the log of the container
log() {
  echo "[$(date '+%d/%m/%Y %H:%M:%S')] [$1] $2"
}

# seconds <value> <default>: the value when it is a number of seconds, otherwise the default
seconds() {
  if [[ "$1" =~ ^[1-9][0-9]*$ ]]; then
    echo "$1"
  else
    echo "$2"
  fi
}

# set_status <ok|fail> [<reason>]: the status of the last check, the healthcheck reads it
set_status() {
  printf '%s\n' "$*" > "$STATUS_FILE"
}

# domains: the names of the certificate, one per line (ACME_DOMAINS or the host of STF_URL)
domains() {
  acme_domains "${ACME_DOMAINS:-}" "${STF_URL:-}"
}

# file_sha256 <file>: the SHA-256 of a file
file_sha256() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$1" | cut -d ' ' -f 1
  else
    shasum -a 256 "$1" | cut -d ' ' -f 1
  fi
}

# key_of <crt> <key>: the key is the one of the certificate (PEM both)
key_of() {
  local public
  public="$(openssl x509 -noout -pubkey -in "$1" 2> /dev/null)"
  [[ -n "$public" && "$public" == "$(openssl pkey -pubout -in "$2" 2> /dev/null)" ]]
}

# usable_key <key>: a private key openssl reads and not the public one of the repositories: a new certificate keeps it
usable_key() {
  [[ -f "$1" ]] && openssl pkey -noout -in "$1" > /dev/null 2>&1 && [[ "$(file_sha256 "$1")" != "$SHARED_SSL_KEY_SHA256" ]]
}

# certificate_names <crt>: the DNS names of the subjectAltName of a certificate, one per line in lower case
certificate_names() {
  openssl x509 -noout -text -in "$1" 2> /dev/null | grep -A1 'X509v3 Subject Alternative Name' | tail -n 1 | tr ',' '\n' |
    sed -n 's/^[[:space:]]*DNS:\([^[:space:]]*\).*$/\1/p' | tr '[:upper:]' '[:lower:]'
}

# missing_names <crt>: the names of the settings a certificate has not, space separated (empty: it has them all)
missing_names() {
  local names domain
  local missing=""
  names="$(certificate_names "$1")"
  while IFS= read -r domain; do
    if [[ -n "$domain" ]] && ! grep -qxF "$domain" <<< "$names"; then
      missing="${missing:+${missing} }${domain}"
    fi
  done <<< "$(domains)"
  echo "$missing"
}

# end_date <crt>: the end of the validity of a certificate
end_date() {
  openssl x509 -noout -enddate -in "$1" 2> /dev/null | sed 's/^notAfter=//'
}

# days_left <crt>: the whole days a certificate is still valid (0 for an expired one), by -checkend of openssl: no date
# parsing, the same in busybox and macOS
days_left() {
  local low=0
  local high=4000
  local middle
  if ! openssl x509 -noout -checkend 0 -in "$1" > /dev/null 2>&1; then
    echo 0
    return 0
  fi
  while ((low < high)); do
    middle=$(((low + high + 1) / 2))
    if openssl x509 -noout -checkend $((middle * 86400)) -in "$1" > /dev/null 2>&1; then
      low="$middle"
    else
      high=$((middle - 1))
    fi
  done
  echo "$low"
}

# renew_days: the days before the expiry a certificate is renewed: ACME_RENEW_DAYS, but a third of the validity of the
# last new certificate of the CA (${DATA_DIR}/validity-days) when it is not shorter than that validity: every check would
# renew it and the CA limits the certificates of a name
renew_days() {
  local days validity
  days="$(seconds "${ACME_RENEW_DAYS:-}" 30)"
  validity="$(cat "${DATA_DIR}/validity-days" 2> /dev/null)"
  if [[ "$validity" =~ ^[1-9][0-9]*$ ]] && ((days >= validity)); then
    days=$((validity / 3))
    if ((days < 1)); then
      days=1
    fi
  fi
  echo "$days"
}

# renewal_reason: why the certificate of stf-proxy needs a new one, empty when it does not
renewal_reason() {
  local crt="${SSL_DIR}/ssl.crt"
  local key="${SSL_DIR}/ssl.key"
  local missing
  if [[ ! -f "$crt" || ! -f "$key" ]]; then
    echo "there is no certificate"
    return 0
  fi
  if ! key_of "$crt" "$key"; then
    echo "ssl.key is not the key of ssl.crt"
    return 0
  fi
  if ! usable_key "$key"; then
    echo "its key is the public one of the self-signed pair of the repositories"
    return 0
  fi
  missing="$(missing_names "$crt")"
  if [[ -n "$missing" ]]; then
    echo "it is not of ${missing}"
    return 0
  fi
  if ! openssl x509 -noout -checkend $(($(renew_days) * 86400)) -in "$crt" > /dev/null 2>&1; then
    echo "it expires on $(end_date "$crt"), within $(renew_days) days"
  fi
}

# install_pair <crt> <key>: the certificate and its key into the folder of stf-proxy for its owner, the key readable
# for it only: written next to the old ones and renamed over them, the key first (an unchanged key stays as it is), so
# a reader never sees a part of a file
install_pair() {
  local new_crt="${SSL_DIR}/.ssl.crt.new"
  local new_key="${SSL_DIR}/.ssl.key.new"
  local owner
  owner="$(stat -c '%u:%g' "$SSL_DIR" 2> /dev/null || stat -f '%u:%g' "$SSL_DIR")"
  if ! (umask 077 && cp "$2" "$new_key") || ! cp "$1" "$new_crt" || ! chmod 600 "$new_key" || ! chmod 644 "$new_crt"; then
    rm -f "$new_crt" "$new_key"
    log "ERROR" "The new certificate is not written into ${SSL_DIR}: is it writable?"
    return 1
  fi
  # the owner of the folder (the user of the deployment); a test as another user keeps its own
  chown "$owner" "$new_crt" "$new_key" 2> /dev/null
  if cmp -s "$new_key" "${SSL_DIR}/ssl.key"; then
    rm -f "$new_key"
  elif ! mv -f "$new_key" "${SSL_DIR}/ssl.key"; then
    rm -f "$new_crt" "$new_key"
    log "ERROR" "The new key is not renamed to ${SSL_DIR}/ssl.key."
    return 1
  fi
  if ! mv -f "$new_crt" "${SSL_DIR}/ssl.crt"; then
    rm -f "$new_crt"
    log "ERROR" "The new certificate is not renamed to ${SSL_DIR}/ssl.crt."
    return 1
  fi
}

# obtain: a new certificate of the names from the CA with lego (the DNS-01 challenge of ACME_DNS_PROVIDER, its
# credentials are the variables of acme.env in the environment), with the key of ssl.key when it is usable; the new pair
# is checked before it is installed
obtain() {
  local work="${DATA_DIR}/work"
  local lego_dir="${DATA_DIR}/lego"
  local args=()
  local run_args=()
  local options=()
  local first=""
  local domain name crt key missing
  rm -rf "$work"
  if ! (umask 077 && mkdir -p "$work"); then
    log "ERROR" "${work} is not writable."
    return 1
  fi
  while IFS= read -r domain; do
    if [[ -n "$domain" ]]; then
      first="${first:-$domain}"
      args+=(--domains "$domain")
    fi
  done <<< "$(domains)"
  key="${work}/ssl.key"
  if usable_key "${SSL_DIR}/ssl.key"; then
    (umask 077 && cp "${SSL_DIR}/ssl.key" "$key") || return 1
    run_args+=(--private-key "$key")
    log "INFO" "The new certificate keeps the key of ssl.key."
  else
    args+=(--key-type "$ACME_KEY_TYPE")
    # lego writes the key it makes next to the certificate: <name>.key
    key=""
    log "INFO" "The new certificate gets a new key (${ACME_KEY_TYPE}): the nodes and the Android agents that pin the old one need a new invite or setup."
  fi
  # more options of lego (e.g. --dns.resolvers 1.1.1.1:53), split into words
  read -r -a options <<< "${ACME_OPTIONS:-}"
  # the files of lego are named by the first name, a wildcard with _ (_.example.com.crt); the ones of an earlier run go
  name="${first/\*/_}"
  crt="${lego_dir}/certificates/${name}.crt"
  rm -f "$crt" "${lego_dir}/certificates/${name}.key"
  if ! lego --accept-tos --email "$ACME_EMAIL" --server "${ACME_SERVER:-$ACME_DEFAULT_SERVER}" --path "$lego_dir" \
    --dns "$ACME_DNS_PROVIDER" "${args[@]}" "${options[@]+"${options[@]}"}" run "${run_args[@]+"${run_args[@]}"}" 2>&1; then
    rm -rf "$work"
    return 1
  fi
  key="${key:-${lego_dir}/certificates/${name}.key}"
  missing="$(missing_names "$crt")"
  if [[ ! -f "$crt" ]] || ! key_of "$crt" "$key"; then
    log "ERROR" "lego wrote no certificate of the key: ${crt}."
  elif [[ -n "$missing" ]]; then
    log "ERROR" "The new certificate is not of ${missing}."
  elif ! openssl x509 -noout -checkend 0 -in "$crt" > /dev/null 2>&1; then
    log "ERROR" "The new certificate is not valid now: it ends on $(end_date "$crt")."
  elif install_pair "$crt" "$key"; then
    # one copy of the key: the one of stf-proxy
    rm -rf "$work" "${lego_dir}/certificates/${name}.key"
    # the validity of the certificates of the CA: ACME_RENEW_DAYS not shorter than it would renew at every check;
    # written next to the file and renamed over it, so a reader never sees it empty
    days_left "${SSL_DIR}/ssl.crt" > "${DATA_DIR}/.validity-days.new" &&
      mv -f "${DATA_DIR}/.validity-days.new" "${DATA_DIR}/validity-days"
    if [[ "$(renew_days)" != "$(seconds "${ACME_RENEW_DAYS:-}" 30)" ]]; then
      log "WARN" "ACME_RENEW_DAYS ${ACME_RENEW_DAYS} is not shorter than the $(cat "${DATA_DIR}/validity-days") days of the new certificate: it is renewed $(renew_days) days before its expiry instead, set a shorter ACME_RENEW_DAYS in .env (README.md#acme)."
    fi
    return 0
  fi
  rm -rf "$work" "${lego_dir}/certificates/${name}.key"
  return 1
}

#### Main

# main: the check of the certificate at the start and every ACME_CHECK_SECONDS (ACME_RETRY_SECONDS after a failure),
# forever; invalid settings are logged and checked again with the settings of a new container
main() {
  local check retry names reason problems line
  check="$(seconds "${ACME_CHECK_SECONDS:-}" 43200)"
  retry="$(seconds "${ACME_RETRY_SECONDS:-}" 3600)"
  names="$(domains | tr '\n' ' ')"
  names="${names% }"
  echo "$(printf '\xe2\x94\x81\xe2\x94\x81') acme $(lego --version 2> /dev/null | awk '{print $3}') $(printf '\xc2\xb7') ${names} $(printf '\xc2\xb7') ${ACME_SERVER:-$ACME_DEFAULT_SERVER}"
  if [[ "${ACME_ENABLED:-}" != "true" ]]; then
    log "INFO" "ACME_ENABLED of .env is not true: the certificate is not renewed."
    set_status ok
    while :; do sleep 86400; done
  fi
  problems="$(acme_problems "${ACME_EMAIL:-}" "${ACME_DNS_PROVIDER:-}" "${ACME_DOMAINS:-}" "${STF_URL:-}" \
    "${ACME_SERVER:-}" "${ACME_RENEW_DAYS:-}")"
  if [[ -n "$problems" ]]; then
    while IFS= read -r line; do
      log "ERROR" "${line}: set it in .env, then ./zebrunner.sh start (README.md#acme)."
    done <<< "$problems"
    set_status fail settings
    while :; do sleep 86400; done
  fi
  (umask 077 && mkdir -p "$DATA_DIR")
  while :; do
    reason="$(renewal_reason)"
    if [[ -z "$reason" ]]; then
      log "INFO" "The certificate of ${names} is valid until $(end_date "${SSL_DIR}/ssl.crt"), the next check in $((check / 60)) minutes."
      set_status ok
      sleep "$check"
      continue
    fi
    log "INFO" "A new certificate of ${names}: ${reason}."
    if obtain; then
      log "INFO" "The new certificate of ${names} is valid until $(end_date "${SSL_DIR}/ssl.crt"): stf-proxy and mcloud-mdm-mqtt read it within a minute."
      set_status ok
      sleep "$check"
    else
      log "ERROR" "No new certificate of ${names} (${reason}), the next try in $((retry / 60)) minutes; the current one stays."
      set_status fail "$reason"
      sleep "$retry"
    fi
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main
fi

#!/bin/bash
# The certificate of https from an ACME CA on the server (README.md#acme), sourced by zebrunner.sh: the settings of
# .env, the first certificate of start and the profile of the service acme. Off (ACME_ENABLED=false, the default)
# nothing of it changes MCloud: the certificate of configuration/stf-proxy/ssl is the one of the user.
# Keep it compatible with the macOS system bash 3.2 (CONVENTIONS.md).

# the credentials of the DNS provider, the variables of lego: the env file of the service acme only, readable for its
# owner (protect_files)
ACME_ENV="acme.env"
# start waits so long for the first certificate: the TXT record of the challenge, its propagation, the CA
ACME_WAIT_SECONDS="${ACME_WAIT_SECONDS:-600}"

# acme_setting <name>: a setting of .env without its quotes, the last line wins
acme_setting() {
  env_setting "$1" | sed -e "s/^'\(.*\)'$/\1/" -e 's/^"\(.*\)"$/\1/'
}

# acme_installer: this is the MCloud of Zebrunner CE, its nginx in front has the certificate (README.md#zebrunner-ce)
acme_installer() {
  [[ "${ZBR_INSTALLER:-0}" == "1" ]] || grep -q '^declare -x ZBR_INSTALLER="1"$' backup/settings.env 2> /dev/null
}

# acme_on: the service acme runs: ACME_ENABLED of .env is true, STF_URL is https and this is not the MCloud of
# Zebrunner CE
acme_on() {
  [[ "$(acme_setting ACME_ENABLED)" == "true" && "$(env_setting STF_URL)" == https://* ]] && ! acme_installer
}

# acme_names: the names of the certificate of the settings, space separated
acme_names() {
  local names
  names="$(acme_domains "$(acme_setting ACME_DOMAINS)" "$(env_setting STF_URL)" | tr '\n' ' ')"
  echo "${names% }"
}

# acme_server: the directory of the CA, Let's Encrypt by default
acme_server() {
  local server
  server="$(acme_setting ACME_SERVER)"
  echo "${server:-$ACME_DEFAULT_SERVER}"
}

# acme_settings_problems: the settings of ACME of .env the service acme cannot work with, a line each
acme_settings_problems() {
  acme_problems "$(acme_setting ACME_EMAIL)" "$(acme_setting ACME_DNS_PROVIDER)" "$(acme_setting ACME_DOMAINS)" \
    "$(env_setting STF_URL)" "$(acme_setting ACME_SERVER)" "$(acme_setting ACME_RENEW_DAYS)"
}

# check_acme: the settings of ACME of .env for start: warns about ACME_ENABLED that is not true or false and about
# ACME where it gives no certificate (http, Zebrunner CE), the service acme does not run then, and about a missing
# acme.env; fails with ACME on for the settings the service cannot work with
check_acme() {
  local value problems
  value="$(acme_setting ACME_ENABLED)"
  case "$value" in
  true) ;;
  "" | false)
    return 0
    ;;
  *)
    echo_warning "ACME_ENABLED of .env is '${value}', not true or false: the certificate is not renewed (README.md#acme)."
    return 0
    ;;
  esac
  if acme_installer; then
    echo_warning "ACME_ENABLED=true of .env is not used in the MCloud of Zebrunner CE: its nginx in front has the certificate (README.md#zebrunner-ce)."
    return 0
  fi
  if [[ "$(env_setting STF_URL)" != https://* ]]; then
    echo_warning "ACME_ENABLED=true of .env needs an https STF_URL, the service acme does not run: set up MCloud with https, ./zebrunner.sh setup (README.md#acme)."
    return 0
  fi
  problems="$(acme_settings_problems)"
  if [[ -n "$problems" ]]; then
    ui_callout error "The services are not started, the settings of ACME of .env are not valid: $(tr '\n' ';' <<< "$problems" | sed -e 's/;$//' -e 's/;/; /g'). Set them, then ./zebrunner.sh start (README.md#acme)."
    return 1
  fi
  if [[ ! -f "$ACME_ENV" ]]; then
    echo_warning "${ACME_ENV} is missing: the DNS provider $(acme_setting ACME_DNS_PROVIDER) of the service acme gets no credentials but the ones of its environment (e.g. an IAM role of the instance). Put its variables of lego there, an empty file for none (README.md#acme)."
  fi
}

# acme_certificate_ready: the certificate of stf-proxy is there, of its key, not the self-signed pair of the repositories
# (its key is public) and not expired: stf-proxy starts with it
acme_certificate_ready() {
  local dir="configuration/stf-proxy/ssl"
  [[ -z "$(certificate_missing)" ]] && ! certificate_mismatch &&
    [[ "$(file_sha256 "${dir}/ssl.crt")" != "$SHARED_SSL_CRT_SHA256" && "$(file_sha256 "${dir}/ssl.key")" != "$SHARED_SSL_KEY_SHA256" ]] &&
    { ! command -v openssl > /dev/null 2>&1 || openssl x509 -noout -checkend 0 -in "${dir}/ssl.crt" > /dev/null 2>&1; }
}

# remove_acme_off: without ACME (ACME_ENABLED is not true, http, Zebrunner CE) the container acme of an earlier start
# is removed: with the settings it was made with it would still replace the certificate of the user
remove_acme_off() {
  if acme_on; then
    return 0
  fi
  if [[ "$(docker ps -aq --filter "label=com.docker.compose.project=$(compose_project)" \
    --filter "label=com.docker.compose.service=acme" --format '{{.Names}}' 2> /dev/null)" == "acme" ]]; then
    docker compose --profile acme rm -sf acme > /dev/null 2>&1
    ui_info "ACME is off: the service acme of an earlier start is removed, the certificate is the one of the user (README.md#acme)."
  fi
}

# acme_wait <seconds>: waits for the certificate of the service acme; fails after the seconds or when the service does
# not run, with the last lines of its log
acme_wait() {
  local start="$SECONDS"
  until acme_certificate_ready; do
    if [[ $((SECONDS - start)) -ge "$1" || "$(docker inspect --format '{{.State.Running}}' acme 2> /dev/null)" != "true" ]]; then
      docker logs --tail 10 acme 2>&1
      return 1
    fi
    sleep 2
  done
}

# ensure_acme_certificate: with ACME on, the first certificate before the services start (stf-proxy does not start
# without one): the service acme is started (again: it checks the certificate at its start) and start waits for its
# certificate ACME_WAIT_SECONDS at most; a valid certificate is renewed in the background
ensure_acme_certificate() {
  if ! acme_on || acme_certificate_ready; then
    return 0
  fi
  ui_info "stf-proxy has no valid certificate: the service acme gets the one of $(acme_names) from $(acme_server) with the DNS-01 challenge of $(acme_setting ACME_DNS_PROVIDER), it takes a few minutes."
  if ! docker compose --profile acme up -d --force-recreate acme; then
    ui_callout error "The services are not started: the service acme does not start (README.md#acme)."
    return 1
  fi
  if ! ui_spin "The certificate of $(acme_names) from ACME" acme_wait "$ACME_WAIT_SECONDS"; then
    ui_callout error "The services are not started: the service acme got no certificate (its log is above, docker logs acme). Check the settings of ACME of .env, the credentials of the DNS provider in ${ACME_ENV} and their rights on the zone of $(acme_names), then ./zebrunner.sh start (README.md#acme)."
    return 1
  fi
}

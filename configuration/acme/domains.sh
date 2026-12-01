#!/bin/bash
# The settings of the certificate of the service acme (README.md#acme), shared by configuration/acme/acme.sh in the
# alpine image and zebrunner.sh on the host: the names of the certificate and the check of the settings of .env.
# Keep it compatible with the macOS system bash 3.2 and busybox (CONVENTIONS.md).

# the directory of Let's Encrypt, the CA of an empty ACME_SERVER
ACME_DEFAULT_SERVER="https://acme-v02.api.letsencrypt.org/directory"

# acme_domains <ACME_DOMAINS> <STF_URL>: the names of the certificate, one per line in lower case: the ones of
# ACME_DOMAINS (comma or space separated), the host of STF_URL when it is empty
acme_domains() {
  local list="$1"
  local host
  if [[ -z "${list//[, ]/}" ]]; then
    host="${2#*://}"
    host="${host%%/*}"
    list="${host%:*}"
  fi
  tr ',' ' ' <<< "$list" | tr ' ' '\n' | tr '[:upper:]' '[:lower:]' | sed '/^$/d'
}

# acme_valid_domain <name>: a DNS name of two labels at least, or a wildcard of one (*.example.com); an address or a
# single label (localhost) gets no certificate of a public CA
acme_valid_domain() {
  [[ ${#1} -le 253 && "$1" =~ ^(\*\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ]]
}

# acme_problems <ACME_EMAIL> <ACME_DNS_PROVIDER> <ACME_DOMAINS> <STF_URL> <ACME_SERVER> <ACME_RENEW_DAYS>: the
# settings the service acme cannot work with, a line each (empty: none)
acme_problems() {
  local email="$1"
  local provider="$2"
  local server="${5:-$ACME_DEFAULT_SERVER}"
  local days="$6"
  local domains domain
  if [[ ! "$email" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
    echo "ACME_EMAIL '${email}' is not an email address: the CA registers the account with it"
  fi
  if [[ ! "$provider" =~ ^[a-z0-9][a-z0-9.-]*$ ]]; then
    echo "ACME_DNS_PROVIDER '${provider}' is not the code of a DNS provider of lego (e.g. route53, cloudflare)"
  fi
  domains="$(acme_domains "$3" "$4")"
  if [[ -z "$domains" ]]; then
    echo "the certificate has no name: set ACME_DOMAINS or the host of STF_URL"
  fi
  # a loop of lines: a wildcard name is no pattern of files
  while IFS= read -r domain; do
    if [[ -n "$domain" ]] && ! acme_valid_domain "$domain"; then
      echo "'${domain}' is not a DNS name a public CA certifies (not an address, two labels at least)"
    fi
  done <<< "$domains"
  if [[ ! "$server" =~ ^https://[^[:space:]]+$ ]]; then
    echo "ACME_SERVER '${server}' is not the https URL of the directory of an ACME CA"
  fi
  if [[ -n "$days" && ! "$days" =~ ^[1-9][0-9]{0,3}$ ]]; then
    echo "ACME_RENEW_DAYS '${days}' is not a number of days"
  fi
}

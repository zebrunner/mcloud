#!/bin/bash
# The reload of nginx for a new certificate (README.md#acme) in stf-proxy and mcloud-mdm-mqtt with ACME_ENABLED=true:
# the entrypoint of the nginx image runs the scripts of /docker-entrypoint.d before nginx, this one leaves a loop that
# checks ssl.crt and ssl.key of /etc/nginx/ssl every SSL_RELOAD_SECONDS and reloads nginx when they changed and its
# configuration passes nginx -t; a pair in the middle of its change waits for the next check, nginx serves the
# certificate it read until then. The service acme only writes the files: no container gets the socket of docker.
# Without ACME_ENABLED=true it does nothing, a certificate put there by hand needs ./zebrunner.sh restart.
# tests/acme_docker_test.sh runs it in the nginx image.

SSL_DIR="${SSL_DIR:-/etc/nginx/ssl}"
SSL_RELOAD_SECONDS="${SSL_RELOAD_SECONDS:-60}"

# log <level> <message>: a line of the log of the container
log() {
  echo "[$(date '+%d/%m/%Y %H:%M:%S')] [$1] $2"
}

# ssl_sum: the checksum of the certificate and its key
ssl_sum() {
  cat "${SSL_DIR}/ssl.crt" "${SSL_DIR}/ssl.key" 2> /dev/null | cksum
}

# watch_ssl: reloads nginx after every change of the certificate or its key, forever
watch_ssl() {
  local last current output
  last="$(ssl_sum)"
  while sleep "$SSL_RELOAD_SECONDS"; do
    current="$(ssl_sum)"
    if [[ "$current" == "$last" ]]; then
      continue
    fi
    last="$current"
    if ! output="$(nginx -t 2>&1)"; then
      log "WARN" "The certificate of ${SSL_DIR} changed, nginx keeps the one it has: nginx -t fails: $(tail -n 1 <<< "$output")"
      continue
    fi
    if nginx -s reload > /dev/null 2>&1; then
      log "INFO" "The certificate of ${SSL_DIR} changed: nginx is reloaded."
    else
      log "WARN" "The certificate of ${SSL_DIR} changed, nginx -s reload failed: nginx keeps the one it has."
    fi
  done
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  if [[ "${ACME_ENABLED:-false}" != "true" ]]; then
    exit 0
  fi
  if [[ ! "$SSL_RELOAD_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
    SSL_RELOAD_SECONDS=60
  fi
  # the entrypoint goes on to nginx, the loop stays; no input: the stdin is the list of the scripts of the entrypoint
  watch_ssl < /dev/null &
  log "INFO" "The certificate of ${SSL_DIR} is checked every ${SSL_RELOAD_SECONDS} seconds: a new one reloads nginx."
fi

#!/bin/bash
# The trust of the STF units and of the MDM in a certificate of stf-proxy of no public CA (README.md#https), sourced by
# zebrunner.sh: a self-signed certificate (the one of a LAN without a DNS name) or one of a private CA. The STF units
# fetch the files of the storage from STF_URL (the screenshots, the apps) and the MDM gives the devices the CA of its
# server, so ./zebrunner.sh setup and start write the CA of such a certificate into TRUST_DIR and its path in the
# containers into STF_URL_CA_FILE of .env (NODE_EXTRA_CA_CERTS of the STF units, MDM_TLS_CA_FILE and HMDM_TLS_CA_FILE of
# mcloud-mdm in docker-compose.yml). A certificate of a public CA changes nothing.
# Keep it compatible with the macOS system bash 3.2 (CONVENTIONS.md).

# the folder of the CA the containers read (docker-compose.yml), written by setup and start
TRUST_DIR="configuration/ca"
# the folder of TRUST_DIR in the containers
TRUST_MOUNT="/etc/mcloud/ca"
# the certificate of stf-proxy and the CA of a private one, put there by the user
TRUST_CRT="configuration/stf-proxy/ssl/ssl.crt"
TRUST_CA="configuration/stf-proxy/ssl/ca.crt"

# trust_certs <file>: the PEM certificates of a file, nothing else of it (e.g. a private key put there by mistake)
trust_certs() {
  awk '/^-----BEGIN CERTIFICATE-----/ { cert = 1 } cert { print } /^-----END CERTIFICATE-----/ { cert = 0 }' "$1" 2> /dev/null
}

# trust_verifies <CA file> <certificate file>: openssl verifies the first certificate of the file with the CAs of the
# CA file, the next ones of the file are its chain
trust_verifies() {
  openssl verify -CAfile "$1" -untrusted "$2" "$2" > /dev/null 2>&1
}

# trust_self_signed <file>: the certificate of the file is self-signed: its own subject is its issuer and it verifies
# itself
trust_self_signed() {
  local subject issuer
  subject="$(openssl x509 -noout -subject -in "$1" 2> /dev/null)"
  issuer="$(openssl x509 -noout -issuer -in "$1" 2> /dev/null)"
  [[ -n "$subject" && "${subject#subject=}" == "${issuer#issuer=}" ]] && trust_verifies "$1" "$1"
}

# trust_anchor: prints the CA (PEM) the STF units and the MDM trust for the certificate of stf-proxy: the certificates
# of TRUST_CA when they verify it, otherwise, when no CA of this server verifies it, its self-signed certificate (itself
# or the root of its chain). Returns 1 when none is needed (http, no certificate, a public CA, no openssl to tell), 2 for
# a TRUST_CA that does not verify the certificate, 3 for a certificate no CA of this server verifies without the
# self-signed root of its chain (a private CA without TRUST_CA)
trust_anchor() {
  local work cert
  if [[ "$(env_setting STF_URL)" != https://* || ! -f "$TRUST_CRT" ]]; then
    return 1
  fi
  if ! openssl version > /dev/null 2>&1; then
    # the CA of the user is taken as it is, nothing tells a self-signed certificate
    if [[ -f "$TRUST_CA" && -n "$(trust_certs "$TRUST_CA")" ]]; then
      trust_certs "$TRUST_CA"
      return 0
    fi
    return 1
  fi
  if [[ -f "$TRUST_CA" ]]; then
    if [[ -n "$(trust_certs "$TRUST_CA")" ]] && trust_verifies "$TRUST_CA" "$TRUST_CRT"; then
      trust_certs "$TRUST_CA"
      return 0
    fi
    return 2
  fi
  # the CAs of this server (the default store of openssl): a certificate of a public CA
  if openssl verify -untrusted "$TRUST_CRT" "$TRUST_CRT" > /dev/null 2>&1; then
    return 1
  fi
  work="$(mktemp -d 2> /dev/null)" || return 1
  # every certificate of the file in a file of its own, in their order
  trust_certs "$TRUST_CRT" | awk -v dir="$work" '
    /^-----BEGIN CERTIFICATE-----/ { n++; file = sprintf("%s/cert-%03d.pem", dir, n) }
    file != "" { print > file }
    /^-----END CERTIFICATE-----/ { close(file); file = "" }
  '
  for cert in "$work"/cert-*.pem; do
    if [[ -f "$cert" ]] && trust_self_signed "$cert" && trust_verifies "$cert" "$TRUST_CRT"; then
      cat "$cert"
      rm -rf "$work"
      return 0
    fi
  done
  rm -rf "$work"
  return 3
}

# trust_file: the name of the file of the CA in TRUST_DIR for the CA of stdin: ca-<the first 12 characters of its
# SHA-256>.pem, a new name for a new CA, so docker compose up recreates the containers that read it at their start
trust_file() {
  local sha
  if command -v sha256sum > /dev/null 2>&1; then
    sha="$(sha256sum | cut -c1-12)"
  else
    sha="$(shasum -a 256 | cut -c1-12)"
  fi
  echo "ca-${sha}.pem"
}

# write_trust [setup]: the CA of trust_anchor into TRUST_DIR and STF_URL_CA_FILE of .env, its path in the containers;
# none (http, a public CA): no file there and an empty STF_URL_CA_FILE. Reports a new CA and a ca.crt of another
# certificate; the setup also a certificate of a private CA without ca.crt. Fails only when the file is not written
write_trust() {
  local anchor status name file
  local value=""
  anchor="$(trust_anchor)"
  status=$?
  mkdir -p "$TRUST_DIR" 2> /dev/null && chmod 755 "$TRUST_DIR" 2> /dev/null
  if [[ "$status" -eq 0 ]]; then
    name="$(printf '%s\n' "$anchor" | trust_file)"
    # the containers read it as another user: readable for everyone, a certificate is no secret
    if ! { printf '%s\n' "$anchor" > "${TRUST_DIR}/${name}"; } 2> /dev/null || ! chmod 644 "${TRUST_DIR}/${name}" 2> /dev/null; then
      ui_callout error "${TRUST_DIR}/${name} is not writable for $(id -un): make ${TRUST_DIR} writable for it, then run ./zebrunner.sh start (README.md#https)."
      return 1
    fi
    value="${TRUST_MOUNT}/${name}"
  fi
  for file in "$TRUST_DIR"/ca-*.pem; do
    if [[ -f "$file" && "${file##*/}" != "$name" ]]; then
      rm -f "$file"
    fi
  done
  if [[ "$value" != "$(env_setting STF_URL_CA_FILE)" ]] || ! grep -q '^STF_URL_CA_FILE=' .env; then
    set_line .env "STF_URL_CA_FILE=${value}"
    if [[ "$status" -eq 0 ]]; then
      if [[ -f "$TRUST_CA" ]]; then
        ui_info "The STF units and the MDM trust the certificate of STF_URL by its CA of ${TRUST_CA} (${TRUST_DIR}/${name}, README.md#https)."
      else
        ui_info "The STF units and the MDM trust the self-signed certificate of STF_URL (${TRUST_DIR}/${name}, README.md#https)."
      fi
    fi
  fi
  case "$status" in
  2)
    echo_warning "${TRUST_CA} is not the CA of ${TRUST_CRT} (or not a PEM certificate): the STF units and the MDM do not trust the certificate of STF_URL, the screenshots and the installs of the apps fail. Put the certificate of the CA that issued ${TRUST_CRT} there or remove it, then run ./zebrunner.sh start (README.md#https)."
    ;;
  3)
    if [[ "${1:-}" == "setup" ]]; then
      echo_warning "No CA of this server verifies ${TRUST_CRT} and it has no self-signed root: the STF units and the MDM trust the public CAs only. For a certificate of a private CA put the certificate of the CA into ${TRUST_CA}, then run ./zebrunner.sh start (README.md#https)."
    fi
    ;;
  esac
  return 0
}

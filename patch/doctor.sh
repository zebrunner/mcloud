#!/bin/bash
# ./zebrunner.sh doctor: the diagnostics of the MCloud server (README.md#doctor), sourced by zebrunner.sh. Every check
# prints ok, warn or FAIL with its fix, the summary counts them; nothing is changed. The checks of a node are the ones
# of ./zebrunner.sh nodes check, the ones of the host of a node are ./zebrunner.sh doctor of mcloud-agent.
# Keep it compatible with the macOS system bash 3.2 (CONVENTIONS.md).

DOCTOR_OK=0
DOCTOR_WARN=0
DOCTOR_FAIL=0
# the ports the nodes connect to on AGENTS_ADDRESS (docker-compose.yml, README.md#firewall): the grid (the
# registration of Appium) and ZeroMQ of STF (stf-triproxy-app, stf-triproxy-dev)
DOCTOR_NODE_PORTS="4446 7250 7270"
# the disk of docker: a warning and a failure from this usage, percent
DOCTOR_DISK_WARN=85
DOCTOR_DISK_FAIL=95
# the certificate of https: a warning when it expires within this many seconds (30 days)
DOCTOR_CERT_DAYS=30
# the WireGuard tunnel of the nodes: a warning for a peer without a handshake within this many seconds (a node sends
# a keepalive every 25 seconds, WireGuard makes a new handshake every 2 minutes)
DOCTOR_WG_HANDSHAKE_SECONDS=180
# the encrypted backup: a warning when its newest archive is older than this many days
DOCTOR_BACKUP_DAYS=7

# doctor_ok <message>: a passed check
doctor_ok() {
  DOCTOR_OK=$((DOCTOR_OK + 1))
  ui_ok "$1"
}

# doctor_warn <message> [<fix>]: a check that may break something
doctor_warn() {
  DOCTOR_WARN=$((DOCTOR_WARN + 1))
  ui_warn "$@"
}

# private_url_host <url>: whether the host of the URL is a loopback or private address, or a name of a local network
# (localhost, *.local, *.lan, *.internal, *.home.arpa)
private_url_host() {
  local host="${1#*://}"
  host="${host%%[/:]*}"
  host="$(tr '[:upper:]' '[:lower:]' <<< "$host")"
  [[ "$host" =~ ^(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.) || "$host" == localhost ||
    "$host" =~ \.(local|lan|internal|home\.arpa)$ ]]
}

# doctor_fail <message> [<fix>]: a check that breaks something
doctor_fail() {
  DOCTOR_FAIL=$((DOCTOR_FAIL + 1))
  ui_fail "$@"
}

# doctor_value <file> <name>: the value of a variable of an env file, without its quotes; the last line wins
doctor_value() {
  sed -n "s/^${2}=//p" "$1" 2> /dev/null | tail -n 1 | sed -e "s/^'\(.*\)'$/\1/" -e 's/^"\(.*\)"$/\1/'
}

# version_at_least <version> <minimum>: succeeds when the version (e.g. 2.29.7, v2.24.0-desktop.1) is the minimum or
# newer, by its first three numbers
version_at_least() {
  local version="${1#v}"
  local minimum="$2"
  local i a b
  version="${version%%[-+]*}"
  for i in 1 2 3; do
    a="$(cut -d . -f "$i" <<< "$version")"
    b="$(cut -d . -f "$i" <<< "$minimum")"
    [[ "$a" =~ ^[0-9]+$ ]] || a=0
    [[ "$b" =~ ^[0-9]+$ ]] || b=0
    if ((10#$a > 10#$b)); then
      return 0
    fi
    if ((10#$a < 10#$b)); then
      return 1
    fi
  done
  return 0
}

# file_mode <file>: the permissions of a file, octal (GNU or BSD stat)
file_mode() {
  stat -c '%a' "$1" 2> /dev/null || stat -f '%Lp' "$1" 2> /dev/null
}

# agents_ip: the address the ports of the nodes are published on, the loopback address for every address; the
# WireGuard address of the server with the tunnel of the nodes
agents_ip() {
  local address
  if wg_on && address="$(wg_server)"; then
    echo "$address"
    return
  fi
  address="$(doctor_value .env AGENTS_ADDRESS)"
  case "$address" in
  "" | 0.0.0.0 | "::" | "[::]") echo 127.0.0.1 ;;
  *) echo "$address" ;;
  esac
}

# port_open <host> <port>: succeeds when a TCP connection to the port is accepted within 2 seconds: curl of telnet://
# waits for the server after the connection, so its time of the connection tells it, not its exit code
port_open() {
  local connected
  connected="$(curl -s -o /dev/null -w '%{time_connect}' --connect-timeout 2 --max-time 2 "telnet://${1}:${2}" < /dev/null 2> /dev/null)"
  [[ -n "$connected" && ! "$connected" =~ ^[0.]+$ ]]
}

# host_has_address <address>: succeeds when the address is one of the network interfaces of this server; 2 when the
# addresses are unknown (no ip and no ifconfig)
host_has_address() {
  local addresses
  if command -v ip > /dev/null 2>&1; then
    addresses="$(ip -o addr show 2> /dev/null)"
  elif command -v ifconfig > /dev/null 2>&1; then
    addresses="$(ifconfig 2> /dev/null)"
  else
    return 2
  fi
  grep -qE "inet6? (addr:)?${1//./\\.}([/ ]|$)" <<< "$addresses"
}

# doctor_host: docker, docker compose, the disk of docker and the infra network; fails when docker does not answer
doctor_host() {
  local server compose root usage
  ui_section "Host"
  server="$(docker version --format '{{.Server.Version}}' 2> /dev/null)"
  if [[ -z "$server" ]]; then
    doctor_fail "Docker does not answer: its daemon does not run, or $(id -un) may not use it." \
      "start docker (sudo systemctl start docker); add $(id -un) to the group docker (sudo usermod -aG docker $(id -un)) and sign in again"
    return 1
  fi
  doctor_ok "Docker ${server}"
  compose="$(docker compose version --short 2> /dev/null)"
  if [[ -z "$compose" ]]; then
    doctor_fail "docker compose (the plugin of Docker, v2) is missing." "install the docker compose plugin (https://docs.docker.com/compose/install/linux/)"
  elif ! version_at_least "$compose" 2.24.0; then
    doctor_fail "docker compose ${compose}: docker-compose.yml needs 2.24.0 or newer (the optional env files of its services)." \
      "update the docker compose plugin"
  else
    doctor_ok "docker compose ${compose}"
  fi
  root="$(docker info --format '{{.DockerRootDir}}' 2> /dev/null)"
  root="${root:-/var/lib/docker}"
  usage="$(df -P "$root" 2> /dev/null | awk 'NR == 2 { sub("%", "", $5); print $5 }')"
  if [[ ! "$usage" =~ ^[0-9]+$ ]]; then
    ui_info "The disk of docker (${root}) is not checked: not readable from this server (e.g. the VM of Docker Desktop)."
  elif [[ "$usage" -ge "$DOCTOR_DISK_FAIL" ]]; then
    doctor_fail "The disk of docker (${root}) is ${usage}% full: the database of STF and the logs stop when it is full." \
      "docker system prune; smaller LOG_MAX_SIZE and LOG_MAX_FILE of .env; a bigger disk"
  elif [[ "$usage" -ge "$DOCTOR_DISK_WARN" ]]; then
    doctor_warn "The disk of docker (${root}) is ${usage}% full." "docker system prune; smaller LOG_MAX_SIZE and LOG_MAX_FILE of .env"
  else
    doctor_ok "The disk of docker (${root}): ${usage}% used"
  fi
  if docker network inspect infra > /dev/null 2>&1; then
    doctor_ok "The docker network infra exists"
  else
    doctor_warn "The docker network infra is missing: the services do not run." "./zebrunner.sh start creates it"
  fi
  return 0
}

# doctor_settings: STF_URL, AGENTS_ADDRESS, ADB_RELAY_PORTS and ADB_RELAY_ADDRESSES of .env, the secrets of variables.env, the files of the
# secrets and the encrypted backup
doctor_settings() {
  local url host agents name value missing public private_files file mode address absent unchecked
  local secrets_ok=1
  ui_section "Settings" "" ".env, variables.env"
  url="$(doctor_value .env STF_URL)"
  host="${url#*://}"
  host="${host%%/*}"
  host="${host%:*}"
  if [[ ! "$url" =~ ^https?://[^/:]+(:[0-9]{1,5})?$ ]]; then
    doctor_fail "STF_URL of .env '${url}' is not <http|https>://<host>[:<port>]." "./zebrunner.sh setup"
  elif [[ "$url" == http://* && "$host" != localhost && "$host" != 127.0.0.1 ]]; then
    doctor_warn "STF_URL ${url} is http: the passwords of the sign-in, the access tokens of the tests and the join strings of the nodes travel unencrypted." \
      "./zebrunner.sh setup with https and the certificate of ${host} (README.md#https)"
  else
    doctor_ok "STF_URL ${url}"
  fi
  if [[ "$(doctor_value variables.env STF_URL)" != "$url" ]]; then
    doctor_warn "STF_URL of variables.env is not the one of .env: the links of STF lead elsewhere." "./zebrunner.sh setup writes both"
  fi
  agents="$(doctor_value .env AGENTS_ADDRESS)"
  if wg_on; then
    agents="wireguard"
  fi
  case "$agents" in
  wireguard)
    ui_info "AGENTS_ADDRESS is not used: the ports of the nodes are on the WireGuard address of the server (NODES_WIREGUARD=true)."
    ;;
  "" | 0.0.0.0)
    doctor_warn "AGENTS_ADDRESS of .env is 0.0.0.0: the nodes reach MCloud at the host of STF_URL (${host}), which a node in the network of the server or on the server itself often does not reach (NAT hairpin)." \
      "set AGENTS_ADDRESS of .env to the LAN address of the server, then ./zebrunner.sh restart (README.md#devices-on-the-mcloud-server)"
    ;;
  *)
    host_has_address "$agents"
    case $? in
    0) doctor_ok "AGENTS_ADDRESS ${agents} is an address of this server" ;;
    1)
      doctor_fail "AGENTS_ADDRESS ${agents} of .env is not an address of this server: docker can't publish the ports of the nodes there." \
        "set AGENTS_ADDRESS of .env to an address of this server (its LAN address), then ./zebrunner.sh restart"
      ;;
    *) ui_info "AGENTS_ADDRESS ${agents} is not checked: no ip and no ifconfig on this server." ;;
    esac
    ;;
  esac
  # adb-relay relays the ports of ADB_RELAY_PORTS only: the nodes choose the remote debug ports of their devices
  if [[ "$(doctor_value .env ADB_RELAY)" == "true" ]]; then
    value="$(doctor_value .env ADB_RELAY_PORTS)"
    if ! valid_port_range "$value"; then
      doctor_fail "ADB_RELAY=true without a valid ADB_RELAY_PORTS ('${value}'): adb-relay relays no device." \
        "set ADB_RELAY_PORTS of .env to the range of the remote debug ports opened in the firewall (e.g. 7400-7999), then ./zebrunner.sh restart (README.md#remote-debug-through-the-adb-relay)"
    else
      doctor_ok "adb-relay relays the remote debug ports ${value} (the ports of MCloud excluded)"
    fi
    value="$(doctor_value .env ADB_RELAY_CLIENT_CONNECTIONS)"
    if [[ "$value" == "0" ]]; then
      doctor_warn "ADB_RELAY_CLIENT_CONNECTIONS=0: one client address may take every connection of adb-relay from the other users." \
        "set ADB_RELAY_CLIENT_CONNECTIONS of .env to the most adb sessions of one address (64 by default), then ./zebrunner.sh restart (README.md#remote-debug-through-the-adb-relay)"
    elif [[ -n "$value" && ! "$value" =~ ^[1-9][0-9]{0,4}$ ]]; then
      doctor_warn "ADB_RELAY_CLIENT_CONNECTIONS of .env '${value}' is not a number of connections: adb-relay takes 64 connections of one client address at a time." \
        "set ADB_RELAY_CLIENT_CONNECTIONS of .env to a number 1-99999 (0: no limit), then ./zebrunner.sh restart (README.md#remote-debug-through-the-adb-relay)"
    else
      doctor_ok "adb-relay takes ${value:-64} connections of one client address at a time"
    fi
    value="$(doctor_value .env ADB_RELAY_ADDRESSES)"
    if ! valid_relay_addresses "$value"; then
      doctor_fail "ADB_RELAY_ADDRESSES of .env '${value}' is not a list of IPv4 addresses: adb-relay relays no device." \
        "set ADB_RELAY_ADDRESSES of .env to the addresses of this server the users reach (e.g. its LAN address), empty for every address, then ./zebrunner.sh restart (README.md#remote-debug-through-the-adb-relay)"
    elif [[ -n "$value" ]]; then
      absent=""
      unchecked=""
      for address in ${value//,/ }; do
        host_has_address "$address"
        case $? in
        0) ;;
        1) absent="${absent:+${absent} }${address}" ;;
        *) unchecked=1 ;;
        esac
      done
      if [[ -n "$absent" ]]; then
        doctor_fail "ADB_RELAY_ADDRESSES of .env has ${absent}, not an address of this server: adb-relay can't listen there." \
          "set ADB_RELAY_ADDRESSES of .env to the addresses of this server the users reach (its LAN address), then ./zebrunner.sh restart (README.md#remote-debug-through-the-adb-relay)"
      elif [[ -n "$unchecked" ]]; then
        ui_info "ADB_RELAY_ADDRESSES ${value} is not checked: no ip and no ifconfig on this server."
      else
        doctor_ok "adb-relay listens on ${value} only"
      fi
    fi
  fi
  value="$(doctor_value variables.env SECRET)"
  if [[ -z "$value" || "$value" == "password" ]]; then
    secrets_ok=0
    doctor_fail "SECRET of variables.env is empty or the default one: anyone can make the sessions and the access tokens of STF." \
      "./zebrunner.sh setup generates it for a new deployment; a change ends the sessions and invalidates the access tokens (README.md#configuration)"
  fi
  missing=""
  for name in STF_STORAGE_TOKEN RETHINKDB_ENV_AUTHKEY GRID_AUTH_SECRET; do
    if [[ -z "$(doctor_value variables.env "$name")" ]]; then
      missing="${missing:+${missing}, }${name}"
    fi
  done
  if [[ -n "$missing" ]]; then
    secrets_ok=0
    doctor_fail "Empty secrets of variables.env: ${missing}." "./zebrunner.sh setup generates them (GRID_AUTH_SECRET: ./zebrunner.sh start)"
  fi
  missing=""
  for name in STF_ZMQ_CURVE_SERVER_SECRET_KEY STF_ZMQ_CURVE_SERVER_PUBLIC_KEY STF_ZMQ_CURVE_SECRET_KEY; do
    if [[ ! "$(doctor_value variables.env "$name")" =~ ^[0-9a-f]{64}$ ]]; then
      missing="${missing:+${missing}, }${name}"
    fi
  done
  if [[ -n "$missing" ]]; then
    secrets_ok=0
    doctor_fail "The CURVE keys of ZeroMQ of variables.env are not 64 hex characters: ${missing}; the nodes can't connect." \
      "./zebrunner.sh setup generates them (README.md#authentication-of-the-nodes)"
  elif command -v python3 > /dev/null 2>&1; then
    public="$(doctor_value variables.env STF_ZMQ_CURVE_SERVER_SECRET_KEY | python3 "${BASEDIR}/patch/curve_keygen.py" - 2> /dev/null |
      sed -n 's/^public=//p')"
    if [[ -n "$public" && "$public" != "$(doctor_value variables.env STF_ZMQ_CURVE_SERVER_PUBLIC_KEY)" ]]; then
      secrets_ok=0
      doctor_fail "STF_ZMQ_CURVE_SERVER_PUBLIC_KEY of variables.env is not the public key of STF_ZMQ_CURVE_SERVER_SECRET_KEY: the nodes can't connect." \
        "./zebrunner.sh setup generates the pair; the nodes get the new public key with a new invite"
    fi
  fi
  if [[ "$(doctor_value .env AUTH_SYSTEM)" == "auth-mock" && -z "$(doctor_value variables.env STF_AUTH_MOCK_BASIC_AUTH_PASSWORD)" ]]; then
    secrets_ok=0
    doctor_fail "The mock sign-in has no password (STF_AUTH_MOCK_BASIC_AUTH_PASSWORD of variables.env): anyone signs in as any user." \
      "./zebrunner.sh setup generates it"
  fi
  if [[ "$(doctor_value .env AUTH_SYSTEM)" == "auth-mock" && -z "$(doctor_value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD)" ]]; then
    secrets_ok=0
    doctor_fail "The mock sign-in has no password of the admins (STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD of variables.env): whoever has the password of the users signs in as an admin of STF." \
      "./zebrunner.sh start generates it (README.md#sign-in)"
  fi
  if wg_on; then
    value="$(doctor_value variables.env NODES_WG_PRIVATE_KEY)"
    if [[ ! "$value" =~ $WG_KEY_REGEX ]]; then
      secrets_ok=0
      doctor_fail "NODES_WG_PRIVATE_KEY of variables.env is not a WireGuard key: the tunnel of the nodes does not start." \
        "./zebrunner.sh start makes it when it is empty (README.md#wireguard-tunnel-of-the-nodes)"
    else
      public="$(wg_public_key <<< "$value")"
      if [[ -n "$public" && "$public" != "$(doctor_value .env NODES_WG_PUBLIC_KEY)" ]]; then
        secrets_ok=0
        doctor_fail "NODES_WG_PUBLIC_KEY of .env is not the public key of NODES_WG_PRIVATE_KEY of variables.env: the nodes get another key than the one of the tunnel." \
          "./zebrunner.sh restart writes it, then a new invite of every node"
      fi
    fi
  fi
  if [[ "$secrets_ok" -eq 1 ]]; then
    doctor_ok "The secrets of variables.env are set"
  fi
  # the mock sign-in trusts every holder of the shared password of the users (README.md#sign-in)
  if [[ "$(doctor_value .env AUTH_SYSTEM)" == "auth-mock" ]] && ! private_url_host "$(doctor_value .env STF_URL)"; then
    doctor_warn "The mock sign-in is on at a public address: whoever has the password of the users signs in as any user who is not an admin, with the devices and the access tokens of that user." \
      "the sign-in oauth2 or ldap of ./zebrunner.sh setup for a farm on the internet (README.md#sign-in)"
  fi
  # the OAuth2 sign-in identifies a user by the email: without OAUTH_DOMAIN every account of the provider signs in
  if [[ "$(doctor_value .env AUTH_SYSTEM)" == "auth-oauth2" ]]; then
    value="$(doctor_value variables.env OAUTH_DOMAIN)"
    if [[ -n "$value" ]]; then
      doctor_ok "The OAuth2 sign-in takes the emails of ${value} only"
    elif [[ "$(doctor_value variables.env OAUTH_ALLOW_MISSING_EMAIL_VERIFIED)" == "true" ]]; then
      doctor_fail "OAUTH_DOMAIN of variables.env is empty and OAUTH_ALLOW_MISSING_EMAIL_VERIFIED is true: every account of the OAuth2 provider signs in to STF, also with an email the provider did not verify (e.g. the one of the admin)." \
        "set OAUTH_DOMAIN of variables.env to the email domain of the users, then ./zebrunner.sh restart (README.md#sign-in)"
    else
      doctor_warn "OAUTH_DOMAIN of variables.env is empty: every account of the OAuth2 provider with a verified email signs in to STF (with a public provider such as Google: anyone)." \
        "set OAUTH_DOMAIN of variables.env to the email domain of the users, then ./zebrunner.sh restart (README.md#sign-in)"
    fi
  fi
  private_files=""
  for file in variables.env grid.env backup/settings.env configuration/stf-proxy/ssl/ssl.key configuration/adb-relay/stf-token \
    "$WG_KEY_FILE" "$WG_TOKEN_FILE" "$ACME_ENV"; do
    mode="$(file_mode "$file")"
    if [[ -f "$file" && "$mode" =~ ^[0-7]*[0-7][1-7]$|^[0-7]*[1-7][0-7]$ ]]; then
      private_files="${private_files:+${private_files}, }${file} (${mode})"
    fi
  done
  if [[ -n "$private_files" ]]; then
    doctor_warn "Files with secrets are readable by other users of this server: ${private_files}." \
      "./zebrunner.sh start makes them readable for their owner only (README.md#files-and-secrets)"
  else
    doctor_ok "The files with secrets are readable for their owner only"
  fi
  doctor_trusted_proxies
  doctor_backup
}

# address_covered <address> <address or network>: the address is the other one or in its network (IPv4 with a prefix
# length; IPv6 only as the same address)
address_covered() {
  local address network prefix size
  if [[ "$1" != *:* ]] && address="$(wg_ip_int "$1")" && network="$(wg_ip_int "${2%/*}")"; then
    prefix=32
    if [[ "$2" == */* ]]; then
      prefix="${2#*/}"
    fi
    [[ "$prefix" =~ ^[0-9]{1,2}$ ]] && ((10#$prefix <= 32)) || return 1
    size=$((1 << (32 - 10#$prefix)))
    ((address / size == network / size))
  else
    [[ "$(tr '[:upper:]' '[:lower:]' <<< "$1")" == "$(tr '[:upper:]' '[:lower:]' <<< "$2")" ]]
  fi
}

# doctor_trusted_proxies: TRUSTED_PROXY_ADDRESSES of .env must not cover the gateway of the docker network infra: docker
# gives stf-proxy every connection of this server and of the containers of its other networks to the published ports,
# and the IPv6 clients docker-proxy forwards, from it (README.md#a-proxy-in-front-of-stf-proxy)
doctor_trusted_proxies() {
  local value entry gateway covered=""
  value="$(doctor_value .env TRUSTED_PROXY_ADDRESSES)"
  [[ -n "$value" ]] || return 0
  for gateway in $(docker network inspect infra --format '{{range .IPAM.Config}}{{.Gateway}} {{end}}' 2> /dev/null); do
    for entry in ${value//,/ }; do
      if address_covered "$gateway" "$entry"; then
        covered="${covered:+${covered}, }${entry} (the gateway ${gateway})"
      fi
    done
  done
  if [[ -n "$covered" ]]; then
    doctor_warn "TRUSTED_PROXY_ADDRESSES of .env has ${covered} of the docker network infra: every connection of this server and of its other containers to the published ports of stf-proxy, and the IPv6 clients docker-proxy forwards, come from the gateway and set their own X-Forwarded-For and X-Forwarded-Proto (another client address for the MDM sites, the limits and the logs)." \
      "set TRUSTED_PROXY_ADDRESSES of .env to the address of the proxy only, not a docker network, then ./zebrunner.sh start (README.md#a-proxy-in-front-of-stf-proxy)"
  else
    doctor_ok "TRUSTED_PROXY_ADDRESSES ${value}: the proxies in front of stf-proxy, not the gateway of the docker network infra"
  fi
}

# doctor_backup: with BACKUP_AGE_RECIPIENTS of .env, its settings and the newest encrypted archive of backup
# (README.md#encrypted-backup)
doctor_backup() {
  local newest
  if ! backup_encrypted_on; then
    return 0
  fi
  if ! backup_settings; then
    doctor_warn "${BACKUP_PROBLEM}: ./zebrunner.sh backup makes no encrypted archive." \
      "set it in .env (README.md#encrypted-backup)"
    return 0
  fi
  newest="$(backup_archives | head -n 1)"
  if [[ -z "$newest" ]]; then
    doctor_warn "BACKUP_AGE_RECIPIENTS of .env is set and ${BACKUP_ENCRYPTED_DIR} has no encrypted archive." \
      "./zebrunner.sh backup (README.md#encrypted-backup)"
  elif [[ -z "$(find "$newest" -mtime -"$DOCTOR_BACKUP_DAYS" 2> /dev/null)" ]]; then
    doctor_warn "The newest encrypted backup ${newest} is older than ${DOCTOR_BACKUP_DAYS} days." \
      "./zebrunner.sh backup (README.md#encrypted-backup)"
  else
    doctor_ok "The newest encrypted backup: ${newest}"
  fi
}

# doctor_acme: the settings of ACME of .env with ACME_ENABLED=true (README.md#acme)
doctor_acme() {
  local value problems line days
  value="$(acme_setting ACME_ENABLED)"
  case "$value" in
  "" | false)
    return 0
    ;;
  true) ;;
  *)
    doctor_warn "ACME_ENABLED of .env is '${value}', not true or false: the certificate is not renewed." \
      "set it to true or false, then ./zebrunner.sh start (README.md#acme)"
    return 0
    ;;
  esac
  if acme_installer; then
    ui_info "ACME_ENABLED=true of .env is not used in the MCloud of Zebrunner CE: its nginx in front has the certificate."
    return 0
  fi
  if [[ "$(env_setting STF_URL)" != https://* ]]; then
    doctor_warn "ACME_ENABLED=true of .env needs an https STF_URL: the service acme does not run." \
      "./zebrunner.sh setup with https (README.md#acme)"
    return 0
  fi
  problems="$(acme_settings_problems)"
  if [[ -n "$problems" ]]; then
    while IFS= read -r line; do
      doctor_fail "ACME: ${line}." "set it in .env, then ./zebrunner.sh start (README.md#acme)"
    done <<< "$problems"
    return 0
  fi
  days="$(acme_setting ACME_RENEW_DAYS)"
  doctor_ok "ACME: the service acme renews the certificate of $(acme_names) from $(acme_server) with the DNS-01 challenge of $(acme_setting ACME_DNS_PROVIDER), ${days:-30} days before its expiry"
  if [[ ! -f "$ACME_ENV" ]]; then
    doctor_warn "${ACME_ENV} is missing: the DNS provider gets no credentials but the ones of the environment of acme (e.g. an IAM role of the instance)." \
      "put the variables of lego of the DNS provider there, an empty file for none (README.md#acme)"
  fi
}

# doctor_tls: the certificate of stf-proxy for https: there, its key, the shared pair of Zebrunner CE, its expiry, its
# host and the trust of the STF units and of the MDM in it; the settings of ACME
doctor_tls() {
  local dir="configuration/stf-proxy/ssl"
  local missing host end check subject issuer renew
  local warn_days="$DOCTOR_CERT_DAYS"
  local acme=""
  ui_section "TLS" "" "$dir"
  doctor_acme
  # the workaround of an earlier MCloud for a self-signed certificate (README.md#https)
  if [[ "$(doctor_value variables.env NODE_TLS_REJECT_UNAUTHORIZED)" == "0" ]]; then
    doctor_warn "NODE_TLS_REJECT_UNAUTHORIZED=0 of variables.env turns off the check of every certificate of the STF units: a server on the way to STF_URL, OAuth2 or LDAP gets their requests." \
      "remove it from variables.env, then ./zebrunner.sh restart: the STF units trust a self-signed certificate of STF_URL or the CA of ${TRUST_CA} (README.md#https)"
  fi
  if acme_on && [[ -z "$(acme_settings_problems)" ]]; then
    acme=1
    # acme renews it ACME_RENEW_DAYS before its expiry, a check every 12 hours: a day later it failed; never more than
    # the days without ACME (an ACME_RENEW_DAYS of the validity or longer is a third of it in acme)
    warn_days="$(acme_setting ACME_RENEW_DAYS)"
    warn_days=$((${warn_days:-30} - 1))
    if ((warn_days > DOCTOR_CERT_DAYS)); then
      warn_days="$DOCTOR_CERT_DAYS"
    fi
  fi
  renew="renew it into ${dir}/ssl.crt and ssl.key, then ./zebrunner.sh restart (README.md#https)"
  if [[ -n "$acme" ]]; then
    renew="docker logs acme: the service acme renews it (README.md#acme)"
  fi
  if ! grep -q '^[[:space:]]*ssl_certificate[[:space:]]' configuration/stf-proxy/nginx.conf 2> /dev/null; then
    ui_info "stf-proxy serves http: no certificate."
    doctor_trust
    return 0
  fi
  missing="$(certificate_missing)"
  if [[ -n "$missing" ]]; then
    if [[ -n "$acme" ]]; then
      doctor_fail "stf-proxy serves https and its certificate is missing: ${missing}; it does not start." \
        "./zebrunner.sh start: the service acme gets it, docker logs acme tells why it did not (README.md#acme)"
    else
      doctor_fail "stf-proxy serves https and its certificate is missing: ${missing}; it does not start." \
        "put the certificate (PEM) of the host of STF_URL into ${dir}/ssl.crt and its key into ${dir}/ssl.key, then ./zebrunner.sh start (README.md#https)"
    fi
    return 0
  fi
  if [[ "$(file_sha256 "${dir}/ssl.crt")" == "$SHARED_SSL_CRT_SHA256" || "$(file_sha256 "${dir}/ssl.key")" == "$SHARED_SSL_KEY_SHA256" ]]; then
    doctor_fail "The certificate is the self-signed pair of the repository of Zebrunner CE, its private key is public: anyone can read and change the traffic of MCloud." \
      "replace it with the certificate of the host of STF_URL and its key (README.md#https)"
  fi
  if ! command -v openssl > /dev/null 2>&1; then
    doctor_warn "openssl is missing: the certificate is not checked." "install openssl"
    return 0
  fi
  if certificate_mismatch; then
    doctor_fail "${dir}/ssl.key is not the key of ${dir}/ssl.crt (or one of them is not PEM): stf-proxy does not start." \
      "put the key of that certificate there, then ./zebrunner.sh start (README.md#https)"
    return 0
  fi
  end="$(openssl x509 -noout -enddate -in "${dir}/ssl.crt" 2> /dev/null | sed 's/^notAfter=//')"
  if ! openssl x509 -noout -checkend 0 -in "${dir}/ssl.crt" > /dev/null 2>&1; then
    if [[ -n "$acme" ]]; then
      doctor_fail "The certificate expired on ${end}: the browsers, the tests and the nodes refuse it." "$renew"
    else
      doctor_fail "The certificate expired on ${end}: the browsers, the tests and the nodes refuse it." \
        "renew it into ${dir}/ssl.crt and ssl.key, then ./zebrunner.sh restart; the nodes of a self-signed one get its pin with a new invite (README.md#https)"
    fi
  elif ! openssl x509 -noout -checkend $((warn_days * 86400)) -in "${dir}/ssl.crt" > /dev/null 2>&1; then
    doctor_warn "The certificate expires on ${end}, within ${warn_days} days." "$renew"
  else
    doctor_ok "The certificate is valid until ${end}"
  fi
  host="$(doctor_value .env STF_URL)"
  host="${host#*://}"
  host="${host%%/*}"
  host="${host%:*}"
  if [[ "$host" =~ ^[0-9.]+$ ]]; then
    check="$(openssl x509 -noout -checkip "$host" -in "${dir}/ssl.crt" 2> /dev/null)"
  else
    check="$(openssl x509 -noout -checkhost "$host" -in "${dir}/ssl.crt" 2> /dev/null)"
  fi
  case "$check" in
  *"does NOT match"*)
    doctor_fail "The certificate is not of ${host}, the host of STF_URL: the browsers, the tests and the nodes refuse it." \
      "put the certificate of ${host} into ${dir}/ssl.crt and its key into ${dir}/ssl.key, then ./zebrunner.sh restart"
    ;;
  *"does match"*) doctor_ok "The certificate is of ${host}" ;;
  *) ui_info "The host of the certificate is not checked: the openssl of this server has no -checkhost." ;;
  esac
  subject="$(openssl x509 -noout -subject -in "${dir}/ssl.crt" 2> /dev/null | sed 's/^subject=//')"
  issuer="$(openssl x509 -noout -issuer -in "${dir}/ssl.crt" 2> /dev/null | sed 's/^issuer=//')"
  if [[ -n "$subject" && "$subject" == "$issuer" ]]; then
    ui_info "The certificate is self-signed: the nodes trust its pin (the join string), the browsers and the tests warn."
  fi
  doctor_trust
}

# doctor_trust: the CA of a certificate of no public CA the STF units and the MDM trust (patch/trust.sh): the one of the
# certificate, written by the last start, and a ca.crt of the certificate
doctor_trust() {
  local anchor status name
  local current
  anchor="$(trust_anchor)"
  status=$?
  current="$(doctor_value .env STF_URL_CA_FILE)"
  case "$status" in
  0)
    name="$(printf '%s\n' "$anchor" | trust_file)"
    if [[ "$current" != "${TRUST_MOUNT}/${name}" || ! -f "${TRUST_DIR}/${name}" ]]; then
      doctor_warn "The STF units and the MDM do not trust the certificate of STF_URL yet: it changed since the last start." \
        "./zebrunner.sh start (README.md#https)"
    elif [[ -f "$TRUST_CA" ]]; then
      doctor_ok "The STF units and the MDM trust the certificate by its CA of ${TRUST_CA}"
    else
      doctor_ok "The STF units and the MDM trust the self-signed certificate"
    fi
    ;;
  2)
    doctor_fail "${TRUST_CA} is not the CA of the certificate (or not a PEM certificate): the STF units and the MDM do not trust it, the screenshots and the installs of the apps fail." \
      "put the certificate of the CA that issued ${TRUST_CRT} into ${TRUST_CA} or remove it, then ./zebrunner.sh start (README.md#https)"
    ;;
  3)
    doctor_warn "No CA of this server verifies the certificate and it has no self-signed root: the STF units and the MDM trust the public CAs only, the screenshots and the installs of the apps fail for a certificate of a private CA." \
      "put the certificate of its CA into ${TRUST_CA}, then ./zebrunner.sh start (README.md#https)"
    ;;
  *)
    if [[ -n "$current" ]]; then
      doctor_warn "The STF units and the MDM still trust the CA of an earlier certificate: the certificate changed since the last start." \
        "./zebrunner.sh start (README.md#https)"
    fi
    ;;
  esac
}

# doctor_services: every service of docker-compose.yml (with the profiles of ADB_RELAY and MDM_ENABLED) is created
# and runs (healthy where it has a healthcheck) without restarting again and again; the one-shot services (stf-migrate,
# mcloud-mdm-hmdm-init and mcloud-mdm-ca of the MDM) run once at the start and exit with 0
doctor_services() {
  local profiles=()
  local services ps service line state health code name restarts dir
  local count=0
  local problems=0
  ui_section "Services" "" "docker compose ps"
  dir="$(docker ps -a --filter "label=com.docker.compose.project=$(compose_project)" \
    --filter "label=com.docker.compose.service=rethinkdb" --format '{{.Label "com.docker.compose.project.working_dir"}}' \
    2> /dev/null | head -1)"
  if [[ -n "$dir" && -d "$dir" && "$(cd "$dir" && pwd -P)" != "$(pwd -P)" ]]; then
    doctor_fail "The services of the docker compose project $(compose_project) are the MCloud of ${dir}, not of this folder: the checks below would be the ones of that MCloud." \
      "use that folder, or remove that MCloud first (./zebrunner.sh down in ${dir}) (README.md#troubleshooting)"
    return 1
  fi
  if [[ "$(doctor_value .env ADB_RELAY)" == "true" ]]; then
    profiles+=(--profile adb-relay)
  fi
  if [[ "$(doctor_value .env MDM_ENABLED)" == "true" ]]; then
    profiles+=(--profile mdm)
  fi
  if wg_on; then
    profiles+=(--profile wireguard)
  fi
  if acme_on; then
    profiles+=(--profile acme)
  fi
  if ! services="$(docker compose "${profiles[@]+"${profiles[@]}"}" config --services 2>&1)"; then
    doctor_fail "docker compose does not read docker-compose.yml: $(head -n 1 <<< "$services")" "./zebrunner.sh setup, then ./zebrunner.sh start"
    return 1
  fi
  ps="$(docker compose "${profiles[@]+"${profiles[@]}"}" ps -a --format '{{.Service}}|{{.State}}|{{.Health}}|{{.ExitCode}}|{{.Name}}' 2> /dev/null)"
  for service in $services; do
    line="$(grep "^${service}|" <<< "$ps" | head -n 1)"
    if [[ -z "$line" ]]; then
      problems=$((problems + 1))
      doctor_fail "${service} is not created." "./zebrunner.sh start"
      continue
    fi
    IFS='|' read -r _ state health code name <<< "$line"
    # the one-shot services: running is still at work, exited with 0 is done
    if [[ "$service" == "stf-migrate" || "$service" == "mcloud-mdm-hmdm-init" || "$service" == "mcloud-mdm-ca" ]]; then
      if [[ "$state" == "exited" && "$code" != "0" ]]; then
        problems=$((problems + 1))
        if [[ "$service" == "stf-migrate" ]]; then
          doctor_fail "stf-migrate, the migration of the database of STF, failed (exit ${code}): STF does not start." "docker logs ${name}"
        elif [[ "$service" == "mcloud-mdm-ca" ]]; then
          doctor_fail "mcloud-mdm-ca, the copy of the certificate of the SCEP CA for NanoHUB, failed (exit ${code}): NanoHUB does not start, the MDM of iOS does not work." \
            "docker logs ${name}; docker logs mcloud-mdm; ./zebrunner.sh start (README.md#mdm)"
        else
          doctor_fail "mcloud-mdm-hmdm-init, the setup of the admin of Headwind MDM, failed (exit ${code}): mcloud-mdm does not log in to Headwind MDM, the MDM of Android does not work." \
            "docker logs ${name}; ./zebrunner.sh start (README.md#mdm)"
        fi
      else
        count=$((count + 1))
      fi
      continue
    fi
    case "${state}:${health}" in
    running: | running:healthy)
      count=$((count + 1))
      ;;
    running:starting)
      problems=$((problems + 1))
      doctor_warn "${service} is starting." "run ./zebrunner.sh doctor again in a minute; docker logs ${name}"
      ;;
    running:unhealthy)
      problems=$((problems + 1))
      if [[ "$service" == "mcloud-grid" ]]; then
        # the healthcheck of the grid: the hub answers in time and registers the nodes; docker does not restart an unhealthy
        # service, the image of the grid stops a hub unhealthy for 5 minutes and docker starts it again
        doctor_fail "mcloud-grid is unhealthy: the hub does not answer in time or does not register the nodes." \
          "docker logs ${name} (HEALTH, NODE REGISTRATION); it restarts itself after 5 minutes of it, or docker restart ${name} at once"
      elif [[ "$service" == "acme" ]]; then
        # the last check of acme failed: the current certificate stays until it expires
        doctor_fail "acme got no new certificate at its last check, it tries again every hour: the current one stays until it expires." \
          "docker logs ${name}: the settings of ACME of .env, the credentials of ${ACME_ENV} and their rights on the DNS zone (README.md#acme)"
      else
        doctor_fail "${service} is unhealthy." "docker logs ${name}"
      fi
      ;;
    *)
      problems=$((problems + 1))
      doctor_fail "${service} is ${state}$([[ "$state" == "exited" ]] && echo " (exit ${code})")." "docker logs ${name}; ./zebrunner.sh start"
      continue
      ;;
    esac
    restarts="$(docker inspect --format '{{.RestartCount}}' "$name" 2> /dev/null)"
    if [[ "$restarts" =~ ^[0-9]+$ && "$restarts" -gt 3 ]]; then
      problems=$((problems + 1))
      doctor_warn "${service} restarted ${restarts} times." "docker logs ${name}"
    fi
  done
  if [[ "$problems" -eq 0 ]]; then
    doctor_ok "The ${count} services run (healthy where they have a healthcheck)"
  fi
}

# doctor_api: STF_TOKEN is a valid access token of an admin of STF, the grid has the same one and answers
doctor_api() {
  local token body email grid code
  ui_section "STF API" "" "STF_TOKEN of variables.env"
  token="$(stf_token)"
  if [[ -z "$token" ]]; then
    doctor_fail "STF_TOKEN of variables.env is empty: the grid reserves no device, the node commands and adb-relay do not work." \
      "./zebrunner.sh restart makes it (README.md#stf_token)"
  elif stf_api GET /api/v1/user; then
    # shellcheck disable=SC2154 # api_body and api_status are set by stf_api of zebrunner.sh
    body="$api_body"
    email="$(json_value email <<< "$body")"
    if [[ "$(json_value privilege <<< "$body")" == "admin" ]]; then
      doctor_ok "STF_TOKEN is an access token of the admin ${email}"
    else
      doctor_fail "STF_TOKEN is an access token of ${email}, not of an admin: the grid can't reserve the devices for every user." \
        "an access token of an admin of STF (Settings, Keys) as STF_TOKEN, or an empty STF_TOKEN and ./zebrunner.sh restart (README.md#stf_token)"
    fi
  else
    doctor_fail "The STF API with STF_TOKEN failed: $(api_reason)."
  fi
  grid="$(doctor_value grid.env STF_TOKEN)"
  if [[ -n "$token" && "$grid" != "$token" ]]; then
    doctor_warn "The grid has another STF_TOKEN than variables.env (grid.env)." "./zebrunner.sh restart"
  fi
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "http://$(agents_ip):4446/grid/api/proxy?id=none" 2> /dev/null)"
  if [[ "$code" == "200" ]]; then
    doctor_ok "The grid answers on $(agents_ip):4446"
  else
    doctor_fail "The grid does not answer on $(agents_ip):4446 (HTTP ${code:-000}): the nodes can't register Appium." \
      "docker logs mcloud-grid; docker logs stf-proxy; ./zebrunner.sh start"
  fi
  doctor_nodes_grid
  # the nodes of an earlier release get their node token back from the grid, a plain registration without the tunnel
  # sends it unencrypted (README.md#grid-of-the-nodes)
  if [[ "$(doctor_value .env NODE_LEGACY_REGISTRATION)" == "false" ]]; then
    doctor_ok "The grid takes the nodes with a hub token over TLS or the WireGuard tunnel only (NODE_LEGACY_REGISTRATION=false)"
  else
    ui_info "The grid also takes the nodes of earlier releases and the plain registrations without the tunnel (deprecated): set NODE_LEGACY_REGISTRATION=false in .env once every node is updated, then ./zebrunner.sh restart (README.md#grid-of-the-nodes)."
  fi
}

# doctor_nodes_grid: the grid of the nodes on STF_PORT (/grid/register, /grid/api/proxy, README.md#grid-of-the-nodes):
# the nodes without the WireGuard tunnel register there over the TLS of STF_URL; with the tunnel every node registers
# through it and STF_PORT answers these paths 404
doctor_nodes_grid() {
  local url port code
  url="$(doctor_value .env STF_URL)"
  port="$(doctor_value .env STF_PORT)"
  code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "${url%%://*}://127.0.0.1:${port}/grid/api/proxy?id=none" 2> /dev/null)"
  if wg_on && [[ "$code" == "404" ]]; then
    doctor_ok "The grid of the nodes is closed on STF_PORT: every node registers through the WireGuard tunnel"
  elif wg_on && [[ "$code" == "200" ]]; then
    doctor_warn "The grid of the nodes answers on STF_PORT (/grid/register, /grid/api/proxy) although every node registers through the WireGuard tunnel." \
      "./zebrunner.sh start; a configuration/stf-proxy/nginx.conf changed by hand needs the include of nodes-grid.conf and the checks of \$nodes_grid_tls of nginx.conf.original (README.md#grid-of-the-nodes)"
  elif wg_on; then
    doctor_warn "The grid of the nodes on STF_PORT could not be checked (HTTP ${code:-000})." "docker logs stf-proxy; ./zebrunner.sh start"
  elif [[ "$code" == "200" ]]; then
    doctor_ok "The nodes register over STF_URL on STF_PORT (/grid/register, /grid/api/proxy)"
  else
    doctor_fail "The grid of the nodes does not answer on STF_PORT (HTTP ${code:-000}): the nodes can't register Appium over STF_URL." \
      "docker logs stf-proxy; ./zebrunner.sh start (README.md#grid-of-the-nodes)"
  fi
}

# closed_ports <host> <ports>: the ports of the list that do not accept a connection on the host, comma separated
closed_ports() {
  local port
  local closed=""
  for port in $2; do
    if ! port_open "$1" "$port"; then
      closed="${closed:+${closed}, }${port}"
    fi
  done
  echo "$closed"
}

# doctor_ports: STF_URL answers from this server, the ports of the nodes listen on AGENTS_ADDRESS; with the WireGuard
# tunnel docker publishes them on the loopback address and the relay of wireguard listens on the WireGuard address of
# the server for them (the firewall of the server is not seen from here)
doctor_ports() {
  local url code closed ports
  ui_section "Ports" "" "README.md#firewall"
  url="$(doctor_value .env STF_URL)"
  code="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 10 "${url}/" 2> /dev/null)"
  if [[ "$code" =~ ^[234][0-9][0-9]$ ]]; then
    doctor_ok "STF_URL ${url} answers from this server (HTTP ${code})"
  else
    doctor_warn "STF_URL ${url} does not answer from this server: its name does not resolve here, or the router does not send its public address back inside (NAT hairpin); the users and the nodes outside may still reach it." \
      "curl -kI ${url} from the machine of a user; a node in the network of the server joins with AGENTS_ADDRESS (README.md#nodes-in-a-private-network)"
  fi
  ports="$DOCTOR_NODE_PORTS"
  if [[ "$(doctor_value .env MDM_ENABLED)" == "true" ]]; then
    ports="${ports} $(doctor_value .env MDM_MQTT_PORT)"
  fi
  if wg_on; then
    closed="$(closed_ports 127.0.0.1 "$DOCTOR_NODE_PORTS")"
    if [[ -n "$closed" ]]; then
      doctor_fail "Ports of the nodes are not published on 127.0.0.1 (stf-proxy 4446, stf-triproxy-dev 7250 and 7270): ${closed}." \
        "./zebrunner.sh start; docker ps (README.md#wireguard-tunnel-of-the-nodes)"
    else
      doctor_ok "The ports of the nodes are published on 127.0.0.1: ${DOCTOR_NODE_PORTS// /, }"
    fi
  fi
  closed="$(closed_ports "$(agents_ip)" "$ports")"
  if [[ -n "$closed" ]] && wg_on; then
    doctor_fail "Ports of the nodes do not listen on $(agents_ip): ${closed}; the relay of the service wireguard listens there." \
      "docker logs wireguard; ./zebrunner.sh start (README.md#wireguard-tunnel-of-the-nodes)"
  elif [[ -n "$closed" ]]; then
    doctor_fail "Ports of the nodes do not listen on $(agents_ip): ${closed}." "./zebrunner.sh start; docker ps (README.md#firewall)"
  else
    doctor_ok "The ports of the nodes listen on $(agents_ip): ${ports// /, }"
  fi
  if wg_on; then
    ui_info "The firewall of the server must let the nodes in on the UDP port $(doctor_value .env NODES_WG_PORT) (WireGuard) and on STF_PORT, the users on STF_PORT; 4446, 7250 and 7270 are on the WireGuard address only, no rule for them. The firewall is not seen from here (README.md#firewall)."
  else
    ui_info "The firewall of the server must let the nodes in on these ports and on STF_PORT, the users on STF_PORT; it is not seen from here (README.md#firewall)."
  fi
}

# doctor_wireguard: the WireGuard tunnel of the nodes (NODES_WIREGUARD=true): its network, the interface on the server
# with its address, and per active node its peer and the latest handshake (README.md#wireguard-tunnel-of-the-nodes)
doctor_wireguard() {
  local network server handshakes nodes line label status address key latest age now
  ui_section "WireGuard" "" "README.md#wireguard-tunnel-of-the-nodes"
  network="$(doctor_value .env NODES_WG_NETWORK)"
  if ! server="$(wg_server_address "$network")"; then
    doctor_fail "NODES_WG_NETWORK of .env '${network}' is not a private network <address>/<16-30> without the host bits, out of ${WG_DEVICE_NETWORKS}: the tunnel does not start." \
      "set it (e.g. 10.234.0.0/24), then ./zebrunner.sh restart"
    return 0
  fi
  doctor_ok "NODES_WG_NETWORK ${network}, the server is ${server}, its UDP endpoint $(doctor_value .env NODES_WG_ENDPOINT)"
  host_has_address "$server"
  case $? in
  0) doctor_ok "The interface mcloud of the server has ${server}" ;;
  1)
    doctor_fail "${server} is not an address of this server: the service wireguard does not run, the nodes reach nothing." \
      "docker logs wireguard (the wireguard module of the kernel, Linux 5.6+); ./zebrunner.sh start"
    return 0
    ;;
  *) ui_info "The interface of the tunnel is not checked: no ip and no ifconfig on this server." ;;
  esac
  if [[ -z "$(stf_token)" ]]; then
    doctor_fail "STF_TOKEN of variables.env is empty: the tunnel lets no node in." "./zebrunner.sh restart makes it (README.md#stf_token)"
    return 0
  fi
  if ! stf_api GET /api/v1/nodes; then
    ui_info "The peers are not checked: the list of the nodes failed."
    return 0
  fi
  # shellcheck disable=SC2154 # set by stf_api of zebrunner.sh
  nodes="$(tr -d '\n' <<< "$api_body" | tr '{}' '\n' | grep '"label"')"
  # <public key> <epoch of the latest handshake, 0 for none> per peer; read only
  handshakes="$(docker exec wireguard wg show mcloud latest-handshakes 2> /dev/null)"
  now="$(date +%s)"
  while read -r line; do
    [[ -n "$line" ]] || continue
    label="$(json_value label <<< "$line")"
    status="$(json_value status <<< "$line")"
    address="$(json_value address <<< "$line")"
    key="$(json_value wgPublicKey <<< "$line")"
    if [[ "$status" != "active" ]]; then
      continue
    fi
    if [[ -z "$key" ]]; then
      doctor_warn "Node ${label} (${address}) enrolled without a WireGuard key: it has no tunnel, the server does not reach it." \
        "update mcloud-agent of the node, then a new invite: ./zebrunner.sh node-invite ${label}"
      continue
    fi
    latest="$(awk -v key="$key" '$1 == key { print $2 }' <<< "$handshakes")"
    if [[ -z "$latest" ]]; then
      doctor_fail "Node ${label} (${address}) is no peer of the tunnel." \
        "docker logs wireguard tells why (its address out of NODES_WG_NETWORK, a key of another node); ./zebrunner.sh start"
    elif [[ ! "$latest" =~ ^[0-9]+$ || "$latest" -eq 0 ]]; then
      doctor_warn "Node ${label} (${address}): no handshake of the tunnel yet." \
        "on the node: ./zebrunner.sh doctor of mcloud-agent; the firewall of the server lets in the UDP port $(doctor_value .env NODES_WG_PORT)"
    else
      age=$((now - latest))
      if [[ "$age" -gt "$DOCTOR_WG_HANDSHAKE_SECONDS" ]]; then
        doctor_warn "Node ${label} (${address}): the latest handshake of the tunnel was ${age} seconds ago." \
          "on the node: ./zebrunner.sh doctor of mcloud-agent (the interface mcloud is up); the firewall of the server lets in the UDP port $(doctor_value .env NODES_WG_PORT)"
      else
        doctor_ok "Node ${label} (${address}): the latest handshake of the tunnel ${age} seconds ago"
      fi
    fi
  done <<< "$nodes"
}

# doctor_mdm: the MDM: the binding of the nodes, the secrets of the Android agents and their setup, a node on this server
doctor_mdm() {
  ui_section "MDM" "" "README.md#mdm"
  doctor_mdm_binding
  doctor_mdm_android
  doctor_mdm_legacy_setup
  doctor_mdm_server_node
}

# doctor_mdm_server_node: MDM_SERVER_NODE, the paths of the nodes of the MDM for the gateway of the docker network infra,
# the address of the calls of a node on this server (README.md#devices-on-the-mcloud-server)
doctor_mdm_server_node() {
  local value gateways gateway missing=""
  value="$(doctor_value .env MDM_SERVER_NODE)"
  case "$value" in
  "" | false) return 0 ;;
  true) ;;
  *)
    doctor_fail "MDM_SERVER_NODE of .env is '${value}', not true or false: a node on this server does not reach the MDM." \
      "set it to true or false, then ./zebrunner.sh restart"
    return 0
    ;;
  esac
  gateways="$(docker network inspect infra --format '{{range .IPAM.Config}}{{.Gateway}} {{end}}' 2> /dev/null | xargs)"
  for gateway in $gateways; do
    if ! grep -qxF "  ${gateway} 1;" configuration/stf-proxy/mdm/http-mdm.conf 2> /dev/null; then
      missing="${missing:+${missing} }${gateway}"
    fi
  done
  if [[ -z "$gateways" ]]; then
    doctor_fail "MDM_SERVER_NODE=true, but the docker network infra has no gateway: a node on this server does not reach the MDM." \
      "./zebrunner.sh start creates the network infra"
  elif [[ -n "$missing" ]]; then
    doctor_fail "MDM_SERVER_NODE=true, but stf-proxy refuses the gateway ${missing} of the docker network infra (it changed since the last start): a node on this server does not reach the MDM." \
      "./zebrunner.sh start writes it"
  else
    doctor_ok "MDM_SERVER_NODE=true: a node on this server reaches the paths of the nodes of the MDM from the gateway ${gateways} of the docker network infra"
  fi
  # docker-proxy gives a container of an IPv4-only network the IPv6 clients of its published ports from the gateway
  if command -v ip > /dev/null 2>&1 && ip -6 addr show scope global 2> /dev/null | grep -q 'inet6 ' &&
    [[ "$(docker network inspect infra --format '{{.EnableIPv6}}' 2> /dev/null)" != "true" ]]; then
    doctor_warn "MDM_SERVER_NODE=true and this server has a global IPv6 address: docker-proxy may give stf-proxy the IPv6 clients of STF_PORT from the gateway of the docker network infra too, and then they reach the paths of the nodes of the MDM (still with a node token) from any site." \
      "close STF_PORT to IPv6 in the firewall of the server, or MDM_SERVER_NODE=false (README.md#devices-on-the-mcloud-server)"
  fi
}

# doctor_mdm_legacy_setup: MDM_ANDROID_LEGACY_SETUP, the setup of the Android agents with their secret in a command line
# of the device (README.md#secrets-of-the-android-agents)
doctor_mdm_legacy_setup() {
  case "$(doctor_value .env MDM_ANDROID_LEGACY_SETUP)" in
  "" | false)
    doctor_ok "MDM_ANDROID_LEGACY_SETUP=false: the secrets of the Android agents go into no command line of their devices"
    ;;
  true)
    doctor_warn "MDM_ANDROID_LEGACY_SETUP=true: the setup and the release of the Android agents may put their secret (and the shared secret of Headwind MDM) into a command line of the device, readable by the remote debug of its users while it runs." \
      "MDM_ANDROID_LEGACY_SETUP=false of .env once every node has the staged setup (mcloud-agent) and no Android 8 device is enrolled with it, then ./zebrunner.sh restart (README.md#secrets-of-the-android-agents)"
    ;;
  *)
    doctor_fail "MDM_ANDROID_LEGACY_SETUP of .env is '$(doctor_value .env MDM_ANDROID_LEGACY_SETUP)', not true or false: mcloud-mdm does not start." \
      "set it to true or false, then ./zebrunner.sh restart"
    ;;
  esac
}

# doctor_mdm_android: the secrets of the Android agents (README.md#mdm): mcloud-mdm -android-agents of the running
# service counts the agents by the secret they used last and lists the ones to enroll again
doctor_mdm_android() {
  local allowed out first rest shared
  allowed="$(doctor_value .env MDM_ANDROID_SHARED_SECRET_ALLOWED)"
  case "$allowed" in
  "" | true | false) ;;
  *)
    doctor_fail "MDM_ANDROID_SHARED_SECRET_ALLOWED of .env is '${allowed}', not true or false: mcloud-mdm does not start." \
      "set it to true or false, then ./zebrunner.sh restart"
    return 0
    ;;
  esac
  if ! out="$(docker exec mcloud-mdm /opt/zebrunner/mcloud-mdm -android-agents 2>&1)"; then
    if grep -q 'flag provided but not defined' <<< "$out"; then
      doctor_fail "mcloud-mdm of TAG_MDM has no gateway of the Android agents: stf-proxy sends /hmdm and MQTT there, the agents reach no server." \
        "update TAG_MDM, then ./zebrunner.sh restart"
    else
      doctor_warn "The secrets of the Android agents are not read: $(head -n 1 <<< "$out")" "docker logs mcloud-mdm"
    fi
    return 0
  fi
  first="$(head -n 1 <<< "$out")"
  rest="$(tail -n +2 <<< "$out" | cut -d ' ' -f 1-2 | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
  shared="$(sed -nE 's/.* ([0-9]+) shared secret.*/\1/p' <<< "$first")"
  if grep -q 'no MDM_ANDROID_DEVICE_KEY' <<< "$first"; then
    doctor_warn "${first}: every Android agent has the shared secret of Headwind MDM." "./zebrunner.sh start writes MDM_ANDROID_DEVICE_KEY into mdm.env"
  elif [[ -n "$rest" && "$allowed" == "false" && "${shared:-0}" -gt 0 ]]; then
    doctor_fail "${first}; MDM_ANDROID_SHARED_SECRET_ALLOWED=false cuts off: ${rest}" \
      "./zebrunner.sh mdm enroll <devices> of mcloud-agent on their nodes (the agent 6.40.2-mcloud+)"
  elif [[ -n "$rest" ]]; then
    doctor_warn "${first}; to enroll again: ${rest}" "./zebrunner.sh mdm enroll <devices> of mcloud-agent on their nodes (the agent 6.40.2-mcloud+)"
  else
    doctor_ok "$first"
  fi
  if [[ "$allowed" == "true" && -z "$rest" ]]; then
    doctor_warn "MDM_ANDROID_SHARED_SECRET_ALLOWED=true and every Android agent has the secret of its device: the shared secret of Headwind MDM is still accepted." \
      "MDM_ANDROID_SHARED_SECRET_ALLOWED=false of .env refuses the shared secret, then ./zebrunner.sh restart (README.md#secrets-of-the-android-agents)"
  elif [[ "$allowed" == "true" ]]; then
    doctor_warn "MDM_ANDROID_SHARED_SECRET_ALLOWED=true: the Android agents not enrolled again keep the shared secret of Headwind MDM, the same on all of them." \
      "enroll them again, then MDM_ANDROID_SHARED_SECRET_ALLOWED=false of .env and ./zebrunner.sh restart (README.md#secrets-of-the-android-agents)"
  fi
}

# doctor_mdm_binding: the binding of the MDM calls of the nodes to their own devices (MDM_ENFORCE_NODE_BINDING): its
# STF token, the header of the locations of stf-proxy, and what mcloud-mdm logged since its start
doctor_mdm_binding() {
  local logs
  case "$(doctor_value .env MDM_ENFORCE_NODE_BINDING)" in
  false)
    doctor_warn "MDM_ENFORCE_NODE_BINDING=false: every node acts on the MDM of every device (enroll, rename, release) and gets the secrets of every Android agent." \
      "MDM_ENFORCE_NODE_BINDING=true of .env (an STF and mcloud-mdm with the binding), then ./zebrunner.sh restart (README.md#node-binding-of-the-mdm)"
    return 0
    ;;
  "" | true) ;;
  *)
    doctor_fail "MDM_ENFORCE_NODE_BINDING of .env is '$(doctor_value .env MDM_ENFORCE_NODE_BINDING)', not true or false: mcloud-mdm does not start." \
      "set it to true or false, then ./zebrunner.sh restart"
    return 0
    ;;
  esac
  if [[ -z "$(stf_token)" ]]; then
    doctor_fail "MDM_ENFORCE_NODE_BINDING=true needs STF_TOKEN of variables.env: mcloud-mdm does not start." "./zebrunner.sh restart makes it (README.md#stf_token)"
    return 0
  fi
  if ! grep -q 'X-MCloud-Node' configuration/stf-proxy/mdm/server-mdm.conf 2> /dev/null; then
    doctor_fail "The locations of stf-proxy do not pass the node of the token (X-MCloud-Node): mcloud-mdm refuses every MDM call of the nodes." "./zebrunner.sh start writes them"
    return 0
  fi
  # the log of mcloud-mdm since its last start: a start begins with the banner of the device listener, the
  # confirmation comes before "mcloud-mdm started"
  logs="$(docker logs mcloud-mdm 2>&1 | awk '/mcloud-mdm .*device listener/ { buf = "" } { buf = buf $0 "\n" } END { printf "%s", buf }')"
  if ! grep -q 'MDM_ENFORCE_NODE_BINDING: the nodes act' <<< "$logs"; then
    doctor_warn "mcloud-mdm did not confirm MDM_ENFORCE_NODE_BINDING at its start: a TAG_MDM before the binding ignores it, every node acts on every device." \
      "update TAG_MDM, then ./zebrunner.sh restart; docker logs mcloud-mdm"
  elif grep -q 'the proxy names no node' <<< "$(docker logs --since 1h mcloud-mdm 2>&1)"; then
    doctor_fail "mcloud-mdm refused MDM calls of the nodes in the last hour: stf-api sends no X-MCloud-Node (a TAG_STF before it)." \
      "update TAG_STF, then ./zebrunner.sh restart; or MDM_ENFORCE_NODE_BINDING=false"
  else
    doctor_ok "MDM_ENFORCE_NODE_BINDING: the nodes act on the MDM of their own devices only"
  fi
}

# doctor_nodes: the enrolled nodes; ./zebrunner.sh nodes check of every active one
doctor_nodes() {
  local nodes line label address status seen
  ui_section "Nodes" "" "./zebrunner.sh nodes"
  if [[ -z "$(stf_token)" ]]; then
    ui_info "The nodes are not checked: STF_TOKEN is empty."
    return 0
  fi
  if ! stf_api GET /api/v1/nodes; then
    # shellcheck disable=SC2154 # set by stf_api of zebrunner.sh
    if [[ "$api_status" == "404" ]]; then
      ui_info "The STF of TAG_STF has no registry of the nodes."
    else
      doctor_fail "The list of the nodes failed: $(api_reason)."
    fi
    return 0
  fi
  nodes="$(tr -d '\n' <<< "$api_body" | tr '{}' '\n' | grep '"label"')"
  if [[ -z "$nodes" ]]; then
    doctor_warn "No node is enrolled: MCloud has no device." "./zebrunner.sh node-invite <label> <address> (README.md#nodes)"
    return 0
  fi
  while read -r line; do
    label="$(json_value label <<< "$line")"
    address="$(json_value address <<< "$line")"
    status="$(json_value status <<< "$line")"
    seen="$(json_time lastSeenAt <<< "$line")"
    if [[ "$status" != "active" ]]; then
      ui_info "Node ${label} (${address}) is ${status}."
    elif (nodes_check "$label" > /dev/null 2>&1); then
      doctor_ok "Node ${label} (${address}, last seen ${seen}): ./zebrunner.sh nodes check ${label} passes"
    else
      doctor_fail "Node ${label} (${address}, last seen ${seen}): a check of the node fails." "./zebrunner.sh nodes check ${label}"
    fi
  done <<< "$nodes"
}

# doctor: all the checks of the server (README.md#doctor); fails when one of them fails
doctor() {
  if ! require_setup; then
    return 1
  fi
  DOCTOR_OK=0
  DOCTOR_WARN=0
  DOCTOR_FAIL=0
  ui_banner "MCloud" "$(mcloud_tag)"
  if doctor_host; then
    doctor_settings
    doctor_tls
    if doctor_services; then
      doctor_api
      doctor_ports
      if wg_on; then
        doctor_wireguard
      fi
      if [[ "$(doctor_value .env MDM_ENABLED)" == "true" ]]; then
        doctor_mdm
      fi
      doctor_nodes
    fi
  else
    doctor_settings
    doctor_tls
    ui_info "The services, the STF API, the ports and the nodes are not checked: docker does not answer."
  fi
  ui_summary "$DOCTOR_OK" "$DOCTOR_WARN" "$DOCTOR_FAIL"
  [[ "$DOCTOR_FAIL" -eq 0 ]]
}

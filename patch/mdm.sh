#!/bin/bash
# The MDM of the devices (README.md#mdm): mcloud-mdm with NanoHUB (iOS) and Headwind MDM (Android), the services of the
# profile mdm of docker-compose.yml. Its settings are MDM_* of .env; ./zebrunner.sh setup and start write the secrets
# (mdm.env), the locations of stf-proxy (configuration/stf-proxy/mdm) and the configuration of the MQTT proxy
# (configuration/mdm/mqtt.conf). Sourced by zebrunner.sh and by the tests after patch/utility.sh and patch/ui.sh; keep it
# compatible with the macOS system bash 3.2 (CONVENTIONS.md).

MDM_ENV="mdm.env"
# the env files of the MDM services, each with the secrets of its service only (write_mdm_service_envs)
MDM_ENV_DIR="configuration/mdm/env"
MDM_SERVICES="mcloud-mdm mcloud-mdm-nanohub mcloud-mdm-mysql mcloud-mdm-hmdm mcloud-mdm-postgres mcloud-mdm-hmdm-init"
MDM_PROXY_DIR="configuration/stf-proxy/mdm"
MDM_MQTT_CONF="configuration/mdm/mqtt.conf"
MDM_AGENT_APK="configuration/mdm/android/mcloud-mdm-agent.apk"
# the volumes of the MDM with its state (README.md#mdm), archived by backup into backup/mdm-<volume>.tar.gz: the SCEP CA and
# the unlock tokens (mcloud-mdm-data), NanoHUB (mysql), Headwind MDM (postgres, its configuration); mcloud-mdm-ca (a copy
# of the certificate of mcloud-mdm-data) and mcloud-mdm-hmdm-work (the checked downloads of Headwind MDM) are made again
MDM_STATE_VOLUMES="mcloud-mdm-data mcloud-mdm-mysql mcloud-mdm-postgres mcloud-mdm-hmdm-config"

# mdm_setting <name>: the value of a setting of .env
mdm_setting() {
  sed -n "s/^$1=//p" .env 2> /dev/null | tail -n 1
}

# mdm_secret <name>: the value of a secret of mdm.env
mdm_secret() {
  sed -n "s/^$1=//p" "$MDM_ENV" 2> /dev/null | tail -n 1
}

# mdm_addresses: the valid addresses of MDM_SITE_ADDRESSES of .env (IPv4 or IPv6, with or without a prefix length), one
# per line; the invalid ones are reported and skipped
mdm_addresses() {
  local value
  local address
  value="$(mdm_setting MDM_SITE_ADDRESSES)"
  for address in ${value//,/ }; do
    if [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?$ || "$address" =~ ^[0-9A-Fa-f:]*:[0-9A-Fa-f:]*(/[0-9]{1,3})?$ ]]; then
      echo "$address"
    else
      echo_warning "'${address}' of MDM_SITE_ADDRESSES of .env is not an address (203.0.113.10 or 203.0.113.0/24): skipped." >&2
    fi
  done
}

# mdm_server_gateways: with MDM_SERVER_NODE=true of .env the gateways of the docker network infra, one per line, nothing
# otherwise: docker gives stf-proxy the connections of this server to its published ports from them (docker-proxy, the
# NAT hairpin), so the MDM calls of a node on this server (README.md#devices-on-the-mcloud-server)
mdm_server_gateways() {
  local gateway
  [[ "$(mdm_setting MDM_SERVER_NODE)" == "true" ]] || return 0
  for gateway in $(docker network inspect infra --format '{{range .IPAM.Config}}{{.Gateway}} {{end}}' 2> /dev/null); do
    if [[ "$gateway" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ || "$gateway" =~ ^[0-9A-Fa-f:]*:[0-9A-Fa-f:]*$ ]]; then
      echo "$gateway"
    fi
  done
}

# mdm_volume_exists <volume>: the docker volume of a volume of docker-compose.yml of this folder exists
mdm_volume_exists() {
  docker volume inspect "$(compose_project)_$1" > /dev/null 2>&1
}

# mdm_state_volumes: the volumes of MDM_STATE_VOLUMES of this folder that exist, separated by spaces
mdm_state_volumes() {
  local volume
  local found=""
  for volume in $MDM_STATE_VOLUMES; do
    if mdm_volume_exists "$volume"; then
      found="${found:+${found} }${volume}"
    fi
  done
  echo "$found"
}

# MDM_EARLIER_DEFAULTS: the settings of .env.original whose default became the safe one, with the value of an earlier
# MCloud: an MDM that ran with it keeps it (its devices and nodes may need it), the doctor warns while it is on
# (README.md#mdm); a new MDM gets the default
MDM_EARLIER_DEFAULTS="MDM_ENFORCE_NODE_BINDING=false MDM_ANDROID_SHARED_SECRET_ALLOWED=true MDM_ANDROID_LEGACY_SETUP=true"

# mdm_ran_before: the MDM of this folder has state (a volume of MDM_STATE_VOLUMES exists): it ran before
mdm_ran_before() {
  [[ -n "$(mdm_state_volumes)" ]]
}

# mdm_earlier_value <name>: the value of a setting of MDM_EARLIER_DEFAULTS in an earlier MCloud, nothing for another one
mdm_earlier_value() {
  local pair
  for pair in $MDM_EARLIER_DEFAULTS; do
    if [[ "${pair%%=*}" == "$1" ]]; then
      echo "${pair#*=}"
    fi
  done
}

# mdm_keep_earlier <previous .env>: the setup wrote the defaults of .env.original; a setting of MDM_EARLIER_DEFAULTS the
# previous .env had not gets its earlier value when the MDM ran before
mdm_keep_earlier() {
  local pair
  [[ -n "$1" ]] || return 0
  for pair in $MDM_EARLIER_DEFAULTS; do
    if ! grep -q "^${pair%%=*}=" <<< "$1" && mdm_ran_before; then
      set_line .env "$pair"
    fi
  done
}

# mdm_env_keys: the settings of the MDM and the tags of its images of .env.original that the .env of an earlier MCloud
# has not (docker compose reads the tags of the profile mdm even when it is off), with their defaults; the earlier
# value of a setting of MDM_EARLIER_DEFAULTS for an MDM that ran before
mdm_env_keys() {
  local line
  local earlier
  local ran=""
  [[ -f .env && -f .env.original ]] || return 0
  if [[ -s .env && -n "$(tail -c 1 .env)" ]]; then
    echo >> .env
  fi
  while IFS= read -r line; do
    if ! grep -q "^${line%%=*}=" .env; then
      earlier="$(mdm_earlier_value "${line%%=*}")"
      if [[ -n "$earlier" && -z "$ran" ]]; then
        ran=no
        if mdm_ran_before < /dev/null; then
          ran=yes
        fi
      fi
      if [[ -n "$earlier" && "$ran" == "yes" ]]; then
        line="${line%%=*}=${earlier}"
      fi
      printf '%s\n' "$line" >> .env
    fi
  done < <(grep -E '^(MDM_[A-Z_]+|TAG_MDM[A-Z_]*|TAG_NANOHUB|TAG_HMDM)=' .env.original)
}

# mdm_check [setup]: succeeds when the MDM runs (MDM_ENABLED=true of .env with an https STF_URL); the problems are
# reported (the setup: not the STF_TOKEN that ./zebrunner.sh start makes)
mdm_check() {
  local enabled
  local url
  local stf_token
  enabled="$(mdm_setting MDM_ENABLED)"
  case "$enabled" in
  true) ;;
  "" | false)
    return 1
    ;;
  *)
    echo_warning "MDM_ENABLED of .env is '${enabled}', not true or false: the MDM is off."
    return 1
    ;;
  esac
  url="$(mdm_setting STF_URL)"
  if [[ "$url" != https://* ]]; then
    echo_warning "MDM_ENABLED=true needs https, STF_URL of .env is ${url}: the devices reach the MDM over https only, the MDM is off (README.md#mdm)."
    return 1
  fi
  # the invalid addresses are reported here, once a start
  if [[ -z "$(mdm_addresses)" ]]; then
    echo_warning "MDM_SITE_ADDRESSES of .env has no address: no device and no node reaches the MDM. Set the fixed public addresses of the sites of the devices (README.md#mdm)."
  fi
  case "$(mdm_setting MDM_SERVER_NODE)" in
  "" | false) ;;
  true)
    # the setup may run before the network infra exists, start creates it first
    if [[ "${1:-}" != "setup" && -z "$(mdm_server_gateways)" ]]; then
      echo_warning "MDM_SERVER_NODE=true, but the docker network infra has no gateway: a node on this server does not reach the MDM (README.md#devices-on-the-mcloud-server)."
    fi
    ;;
  *)
    echo_warning "MDM_SERVER_NODE of .env is '$(mdm_setting MDM_SERVER_NODE)', not true or false: a node on this server does not reach the MDM (README.md#devices-on-the-mcloud-server)."
    ;;
  esac
  case "$(mdm_setting MDM_ENFORCE_NODE_BINDING)" in
  false) ;;
  "" | true)
    stf_token="$(sed -n "s/^STF_TOKEN=//p" variables.env 2> /dev/null | tail -n 1)"
    if [[ -z "${stf_token//[\'\"]/}" && "${1:-}" != "setup" ]]; then
      echo_warning "MDM_ENFORCE_NODE_BINDING=true needs STF_TOKEN of variables.env (mcloud-mdm asks STF for the node of each device, ./zebrunner.sh start makes it): mcloud-mdm does not start without it (README.md#mdm)."
    fi
    ;;
  *)
    echo_warning "MDM_ENFORCE_NODE_BINDING of .env is '$(mdm_setting MDM_ENFORCE_NODE_BINDING)', not true or false: mcloud-mdm does not start (README.md#mdm)."
    ;;
  esac
  case "$(mdm_setting MDM_ANDROID_SHARED_SECRET_ALLOWED)" in
  "" | true | false) ;;
  *)
    echo_warning "MDM_ANDROID_SHARED_SECRET_ALLOWED of .env is '$(mdm_setting MDM_ANDROID_SHARED_SECRET_ALLOWED)', not true or false: mcloud-mdm does not start (README.md#mdm)."
    ;;
  esac
  case "$(mdm_setting MDM_ANDROID_LEGACY_SETUP)" in
  "" | true | false) ;;
  *)
    echo_warning "MDM_ANDROID_LEGACY_SETUP of .env is '$(mdm_setting MDM_ANDROID_LEGACY_SETUP)', not true or false: mcloud-mdm does not start (README.md#mdm)."
    ;;
  esac
  if [[ ! -f "$MDM_AGENT_APK" ]]; then
    echo_warning "${MDM_AGENT_APK} is missing: no Android device is enrolled. Put the agent there (make agent of zebrunner/mcloud-mdm, README.md#mdm)."
  fi
  return 0
}

# write_mdm_env: mdm.env, the secrets of the MDM services, for the owner only; the ones of the previous mdm.env are kept
# (a new password of a database would lock its services out of it)
write_mdm_env() {
  local token
  local admin_token
  local api_key
  local mysql_password
  local hmdm_password
  local hmdm_secret
  local hmdm_sql_password
  local hmdm_mqtt_admin_password
  local device_key
  local device_key_previous
  token="$(mdm_secret MDM_ENROLL_TOKEN)"
  admin_token="$(mdm_secret MDM_ADMIN_TOKEN)"
  api_key="$(mdm_secret NANOHUB_API_KEY)"
  mysql_password="$(mdm_secret MYSQL_PASSWORD)"
  hmdm_password="$(mdm_secret HMDM_PASSWORD)"
  hmdm_secret="$(mdm_secret HMDM_SHARED_SECRET)"
  hmdm_sql_password="$(mdm_secret SQL_PASS)"
  hmdm_mqtt_admin_password="$(mdm_secret HMDM_MQTT_ADMIN_PASSWORD)"
  device_key="$(mdm_secret MDM_ANDROID_DEVICE_KEY)"
  device_key_previous="$(mdm_secret MDM_ANDROID_DEVICE_KEY_PREVIOUS)"
  # a secret a database of the MDM has already is never made again (#340): a new one would lock its service out, and a
  # new shared secret the Android agents out (only a factory reset removes their device owner then); a missing mdm.env
  # (another clone, a deleted file) is restored first. The secrets of a database that does not exist yet are new (the
  # first start, the MDM of an earlier MCloud without Headwind MDM)
  local missing=""
  if [[ -z "$mysql_password" ]] && mdm_volume_exists mcloud-mdm-mysql; then
    missing="MYSQL_PASSWORD (mcloud-mdm-mysql)"
  fi
  if [[ -z "$hmdm_password" || -z "$hmdm_secret" || -z "$hmdm_sql_password" ]] && mdm_volume_exists mcloud-mdm-postgres; then
    missing="${missing:+${missing}, }HMDM_PASSWORD, HMDM_SHARED_SECRET and SQL_PASS (mcloud-mdm-postgres)"
  fi
  if [[ -n "$missing" ]]; then
    ui_callout error "${MDM_ENV} has no ${missing}, but the volumes of the MDM of this folder have their databases: new secrets would lock the MDM out of its databases and the Android agents out of the MDM, only a factory reset removes their device owner then. Restore ${MDM_ENV} (${MDM_ENV}.bak of ./zebrunner.sh backup, or the copy of the store of the secrets) and start again. To start the MDM from scratch on purpose, every device enrolling again: ./zebrunner.sh down, then docker volume rm the volumes $(compose_project)_mcloud-mdm-* (README.md#mdm)."
    return 1
  fi
  : "${token:=$(random_string 48)}"
  : "${admin_token:=$(random_string 48)}"
  : "${api_key:=$(random_string 48)}"
  : "${mysql_password:=$(random_string 32)}"
  : "${hmdm_password:=$(random_string 32)}"
  : "${hmdm_secret:=$(random_string 32)}"
  : "${hmdm_sql_password:=$(random_string 32)}"
  : "${hmdm_mqtt_admin_password:=$(random_string 32)}"
  : "${device_key:=$(random_string 64)}"
  # the access token of STF (STF_TOKEN of variables.env, the one of the grid): the names, nodes and users of the devices
  # in the admin UI; read again at every start
  local stf_token
  stf_token="$(sed -n "s/^STF_TOKEN=//p" variables.env 2> /dev/null | tail -n 1)"
  stf_token="${stf_token//[\'\"]/}"
  if ! (umask 077 && {
    echo "# written by ./zebrunner.sh setup and start (README.md#mdm): the secrets of the MDM services, kept from setup to"
    echo "# setup; keep a copy in the store of the secrets: without MDM_ANDROID_DEVICE_KEY, HMDM_SHARED_SECRET and the server"
    echo "# only a factory reset removes the device owner of the Android agents"
    echo "# mcloud-mdm: the enrollment token of the nodes (stf-proxy sends it), the API key of NanoHUB"
    echo "MDM_ENROLL_TOKEN=${token}"
    echo "NANOHUB_API_KEY=${api_key}"
    echo "# mcloud-mdm: every request of the admin listener needs it (the password of the admin UI through the ssh tunnel,"
    echo "# stf-proxy sends it for MDM_ADMIN_PUBLIC=true, NanoHUB in its webhook URL)"
    echo "MDM_ADMIN_TOKEN=${admin_token}"
    echo "NANOHUB_WEBHOOK_URL=http://admin:${admin_token}@mcloud-mdm:8081/webhook"
    echo "# NanoHUB and MySQL"
    echo "MYSQL_PASSWORD=${mysql_password}"
    echo "NANOHUB_STORAGE_DSN=nanohub:${mysql_password}@tcp(mcloud-mdm-mysql:3306)/nanohub?parseTime=true"
    echo "# Headwind MDM: the password of its admin, the shared secret of the agents, the password of its PostgreSQL"
    echo "HMDM_PASSWORD=${hmdm_password}"
    echo "HMDM_SHARED_SECRET=${hmdm_secret}"
    echo "SHARED_SECRET=${hmdm_secret}"
    echo "SQL_PASS=${hmdm_sql_password}"
    echo "POSTGRES_PASSWORD=${hmdm_sql_password}"
    echo "# mcloud-mdm: the key of the secrets of the Android agents, one per device (a rotation: the old key as"
    echo "# MDM_ANDROID_DEVICE_KEY_PREVIOUS until every agent is enrolled again, README.md#mdm)"
    echo "MDM_ANDROID_DEVICE_KEY=${device_key}"
    if [[ -n "$device_key_previous" ]]; then
      echo "MDM_ANDROID_DEVICE_KEY_PREVIOUS=${device_key_previous}"
    fi
    echo "# Headwind MDM: the admin of its MQTT broker (Headwind MDM publishes the pushes with it, no agent needs it)"
    echo "HMDM_MQTT_ADMIN_PASSWORD=${hmdm_mqtt_admin_password}"
    echo "PGPASSWORD=${hmdm_sql_password}"
    if [[ -n "$stf_token" ]]; then
      echo "# mcloud-mdm: the API of STF with STF_TOKEN of variables.env (written again at every start)"
      echo "MDM_STF_URL=http://stf-api:3000"
      echo "MDM_STF_TOKEN=${stf_token}"
    fi
  } 2> /dev/null > "$MDM_ENV"); then
    ui_callout error "${MDM_ENV} is not writable for $(id -un): remove it only if the MDM never ran (its databases keep the passwords), make it writable and run ./zebrunner.sh start (README.md#troubleshooting)."
    return 1
  fi
  chmod 600 "$MDM_ENV"
}

# mdm_service_secrets <service>: the names of the secrets of mdm.env a service reads, nothing else of mdm.env reaches it
mdm_service_secrets() {
  case "$1" in
  mcloud-mdm) echo "MDM_ENROLL_TOKEN NANOHUB_API_KEY MDM_ADMIN_TOKEN HMDM_PASSWORD HMDM_SHARED_SECRET MDM_ANDROID_DEVICE_KEY MDM_ANDROID_DEVICE_KEY_PREVIOUS MDM_STF_URL MDM_STF_TOKEN" ;;
  mcloud-mdm-nanohub) echo "NANOHUB_API_KEY NANOHUB_STORAGE_DSN NANOHUB_WEBHOOK_URL" ;;
  mcloud-mdm-mysql) echo "MYSQL_PASSWORD" ;;
  mcloud-mdm-hmdm) echo "SQL_PASS SHARED_SECRET HMDM_MQTT_ADMIN_PASSWORD" ;;
  mcloud-mdm-postgres) echo "POSTGRES_PASSWORD" ;;
  mcloud-mdm-hmdm-init) echo "PGPASSWORD HMDM_PASSWORD" ;;
  esac
}

# write_mdm_service_envs: configuration/mdm/env/<service>.env of every MDM service (docker-compose.yml) from mdm.env, for
# the owner only: a service gets its own secrets, not the admin token of STF or the passwords of the other services
write_mdm_service_envs() {
  local service
  local name
  local value
  mkdir -p "$MDM_ENV_DIR" && chmod 700 "$MDM_ENV_DIR"
  for service in $MDM_SERVICES; do
    if ! (umask 077 && {
      echo "# written by ./zebrunner.sh start from mdm.env (README.md#mdm): the secrets of ${service} only"
      for name in $(mdm_service_secrets "$service"); do
        value="$(mdm_secret "$name")"
        if [[ -n "$value" ]]; then
          echo "${name}=${value}"
        fi
      done
    } 2> /dev/null > "${MDM_ENV_DIR}/${service}.env"); then
      ui_callout error "${MDM_ENV_DIR}/${service}.env is not writable for $(id -un): remove it and run ./zebrunner.sh start (README.md#troubleshooting)."
      return 1
    fi
    chmod 600 "${MDM_ENV_DIR}/${service}.env"
  done
}

# write_mdm_proxy <on|off>: the locations of the MDM for stf-proxy and the configuration of the MQTT proxy (on), none
# of them (off); MDM_PROXY_CHANGED=1 when the files of stf-proxy changed (a running stf-proxy reads them again)
# read by zebrunner.sh
# shellcheck disable=SC2034
MDM_PROXY_CHANGED=""
write_mdm_proxy() {
  local before
  local after
  local addresses
  local address
  local gateway
  local token
  local admin_token
  MDM_PROXY_CHANGED=""
  before="$(cat "${MDM_PROXY_DIR}"/*.conf 2> /dev/null)"
  if [[ "$1" != "on" ]]; then
    rm -f "${MDM_PROXY_DIR}"/*.conf "$MDM_MQTT_CONF"
  else
    addresses="$(mdm_addresses 2> /dev/null)"
    token="$(mdm_secret MDM_ENROLL_TOKEN)"
    admin_token="$(mdm_secret MDM_ADMIN_TOKEN)"
    mkdir -p "$MDM_PROXY_DIR"
    {
      echo "# written by ./zebrunner.sh setup and start from MDM_SITE_ADDRESSES of .env (README.md#mdm): the sites of the"
      echo "# devices and of the nodes, the only addresses that reach the MDM"
      echo "geo \$mdm_device_site {"
      echo "  default 0;"
      for address in $addresses; do
        echo "  ${address} 1;"
      done
      echo "}"
      echo "# the paths of the nodes: the sites and, with MDM_SERVER_NODE=true, the gateway of the docker network infra, the"
      echo "# address of the calls of a node on this server (README.md#devices-on-the-mcloud-server)"
      echo "geo \$mdm_node_site {"
      echo "  default 0;"
      for address in $addresses; do
        echo "  ${address} 1;"
      done
      for gateway in $(mdm_server_gateways); do
        if ! grep -qxF "$gateway" <<< "$addresses"; then
          echo "  ${gateway} 1;"
        fi
      done
      echo "}"
    } > "${MDM_PROXY_DIR}/http-mdm.conf"
    if ! (umask 077 && mdm_locations "$token" "$admin_token" 2> /dev/null > "${MDM_PROXY_DIR}/server-mdm.conf"); then
      ui_callout error "${MDM_PROXY_DIR}/server-mdm.conf is not writable for $(id -un): remove it and run ./zebrunner.sh start (README.md#troubleshooting)."
      return 1
    fi
    chmod 600 "${MDM_PROXY_DIR}/server-mdm.conf"
    mdm_mqtt_conf "$addresses" > "$MDM_MQTT_CONF"
  fi
  after="$(cat "${MDM_PROXY_DIR}"/*.conf 2> /dev/null)"
  if [[ "$before" != "$after" ]]; then
    # shellcheck disable=SC2034
    MDM_PROXY_CHANGED=1
  fi
}

# mdm_locations <enrollment token> <admin token>: the locations of the MDM in the server of stf-proxy (mcloud-mdm proxy.conf)
mdm_locations() {
  # the variables of nginx
  # shellcheck disable=SC2016
  printf '%s\n' '# written by ./zebrunner.sh setup and start (README.md#mdm): the paths of the devices and of the nodes, from the' \
    '# addresses of MDM_SITE_ADDRESSES only (the paths of the nodes also from a node on this server, MDM_SERVER_NODE); the' \
    '# API of NanoHUB, the device listener of mcloud-mdm and the web panel of Headwind MDM are not published; the address' \
    '# and the scheme of the client are the ones of stf-proxy (or of a proxy' \
    '# of TRUSTED_PROXY_ADDRESSES in front of it): the forwarding headers of any other client never reach the MDM' \
    '' \
    '# iOS: the MDM protocol (NanoHUB checks the signature of the device identity of every request)' \
    'location ~ ^/(mdm|checkin)$ {' \
    '  if ($mdm_device_site = 0) {' \
    '    return 403;' \
    '  }' \
    '  proxy_set_header Host $host;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    '  set $upstream_nanohub mcloud-mdm-nanohub:9004;' \
    '  proxy_pass http://$upstream_nanohub;' \
    '}' \
    '' \
    '# SCEP of the iOS devices (one-time challenges): no credentials of the client' \
    'location = /scep {' \
    '  if ($mdm_device_site = 0) {' \
    '    return 403;' \
    '  }' \
    '  proxy_set_header Host $host;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    '  proxy_set_header Authorization "";' \
    '  proxy_set_header Cookie "";' \
    '  set $upstream_mdm mcloud-mdm:8080;' \
    '  proxy_pass http://$upstream_mdm;' \
    '}' \
    '' \
    '# the agent APK the nodes install: no credentials of the client' \
    'location = /android/agent.apk {' \
    '  if ($mdm_node_site = 0) {' \
    '    return 403;' \
    '  }' \
    '  proxy_set_header Host $host;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    '  proxy_set_header Authorization "";' \
    '  proxy_set_header Cookie "";' \
    '  set $upstream_mdm mcloud-mdm:8080;' \
    '  proxy_pass http://$upstream_mdm;' \
    '}' \
    '' \
    '# the nodes: their node token (MCLOUD_NODE_TOKEN of mcloud-agent) checked by stf-api, then the enrollment token' \
    'location ~ ^/(mdm/(enroll|status|release)|android/(enroll|status|release))$ {' \
    '  if ($mdm_node_site = 0) {' \
    '    return 403;' \
    '  }' \
    '  auth_request /_mdm_node_auth;' \
    '  # the label of the node of the token (stf-api answers it in X-MCloud-Node), never the one of the client: an empty' \
    '  # one is not sent; mcloud-mdm acts only on the devices of that node with MDM_ENFORCE_NODE_BINDING=true' \
    '  auth_request_set $mdm_node $upstream_http_x_mcloud_node;' \
    '  proxy_set_header X-MCloud-Node $mdm_node;' \
    '  proxy_set_header Host $host;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    "  proxy_set_header Authorization \"Bearer $1\";" \
    '  set $upstream_mdm mcloud-mdm:8080;' \
    '  proxy_pass http://$upstream_mdm;' \
    '}' \
    'location = /_mdm_node_auth {' \
    '  internal;' \
    '  set $upstream_node_auth stf-api:3000;' \
    '  proxy_pass http://$upstream_node_auth/api/v1/nodes/self;' \
    '  proxy_pass_request_body off;' \
    '  proxy_pass_request_headers off;' \
    '  proxy_set_header Content-Length "";' \
    '  proxy_set_header Authorization $http_authorization;' \
    '  proxy_set_header Host stf-proxy;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    '}' \
    '' \
    '# Android: the paths of the agents of Headwind MDM under /hmdm, to the gateway of mcloud-mdm: it checks the secret of' \
    '# the device of each agent and signs for Headwind MDM; the URI as the agent sent and signed it (no rewrite, no URI' \
    '# in proxy_pass); long polling holds a request for a while' \
    'location ~ ^/hmdm/(rest/public/sync/(configuration/[^/]+|info)|rest/(notification/polling|notifications/device)/[^/]+|rest/plugins/(deviceinfo/deviceinfo/public|deviceinfo/deviceinfo-plugin-settings/device|devicelog/log/list|devicelog/log/rules)/[^/]+|files/[^/]+)$ {' \
    '  if ($mdm_device_site = 0) {' \
    '    return 403;' \
    '  }' \
    '  proxy_set_header Host $host;' \
    '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
    '  proxy_set_header X-Forwarded-For $remote_addr;' \
    '  proxy_set_header X-Real-IP $remote_addr;' \
    '  proxy_read_timeout 120s;' \
    '  set $upstream_agents mcloud-mdm:8080;' \
    '  proxy_pass http://$upstream_agents;' \
    '}' \
    '# the other paths of Headwind MDM (its web panel, the API of the admins): a regex after the one above, a prefix' \
    '# location with ^~ would hide it' \
    'location ~ ^/hmdm(/|$) {' \
    '  return 404;' \
    '}'
  if [[ "$(mdm_setting MDM_ADMIN_PUBLIC)" == "true" ]]; then
    # shellcheck disable=SC2016
    printf '%s\n' '' \
      '# MDM_ADMIN_PUBLIC=true: the admin UI of mcloud-mdm for the admins of STF; Host with its port, the UI compares it' \
      '# with the Origin of its POSTs' \
      'location = /mcloud/mdm {' \
      '  return 302 /mcloud/mdm/;' \
      '}' \
      'location ^~ /mcloud/mdm/ {' \
      '  auth_request /_hub_auth/admin;' \
      '  error_page 401 = @console_sign_in;' \
      '  set $upstream_mdm_admin mcloud-mdm:8081;' \
      '  rewrite ^/mcloud/mdm(/.*)$ $1 break;' \
      '  proxy_set_header Host $http_host;' \
      '  proxy_set_header X-Forwarded-Proto $forwarded_proto;' \
      '  proxy_set_header X-Forwarded-For $remote_addr;' \
      '  proxy_set_header X-Real-IP $remote_addr;' \
      '  # the admin token of mcloud-mdm, never the one of a client' \
      "  proxy_set_header Authorization \"Bearer ${2}\";" \
      '  proxy_pass http://$upstream_mdm_admin;' \
      '}'
  fi
}

# mdm_mqtt_conf <addresses>: the nginx of mcloud-mdm-mqtt: MQTT over TLS of the Android agents with the certificate of
# stf-proxy, from the addresses only, to the MQTT proxy of mcloud-mdm (it authenticates each agent with the secret of
# its device, the broker of Headwind MDM stays inside)
mdm_mqtt_conf() {
  local address
  echo "# written by ./zebrunner.sh setup and start (README.md#mdm): MQTT over TLS of the Android agents"
  echo "events {}"
  echo "stream {"
  echo "  server {"
  echo "    listen 31443 ssl;"
  echo "    ssl_certificate /etc/nginx/ssl/ssl.crt;"
  echo "    ssl_certificate_key /etc/nginx/ssl/ssl.key;"
  echo "    ssl_protocols TLSv1.2 TLSv1.3;"
  for address in $1; do
    echo "    allow ${address};"
  done
  echo "    deny all;"
  echo "    resolver 127.0.0.11 valid=30s;"
  # the variable of nginx
  # shellcheck disable=SC2016
  echo '    set $upstream_mqtt mcloud-mdm:1883;'
  # shellcheck disable=SC2016
  echo '    proxy_pass $upstream_mqtt;'
  echo "  }"
  echo "}"
}

# write_mdm [setup]: everything of the MDM for the settings of .env; MDM_ON=1 when it runs (the profile mdm), read by
# zebrunner.sh
# shellcheck disable=SC2034
MDM_ON=""
write_mdm() {
  MDM_ON=""
  mdm_env_keys
  if mdm_check "${1:-}"; then
    write_mdm_env || return 1
    write_mdm_service_envs || return 1
    write_mdm_proxy on || return 1
    # shellcheck disable=SC2034
    MDM_ON=1
  else
    write_mdm_proxy off
  fi
}

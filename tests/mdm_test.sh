#!/bin/bash
# Tests of the MDM of zebrunner.sh (patch/mdm.sh, README.md#mdm): MDM_* of .env, the secrets of mdm.env, the locations of
# stf-proxy, the MQTT proxy and the profile mdm of start, stop, down and shutdown; docker and curl are stubs (the
# locations themselves are checked in nginx by tests/mdm_proxy_docker_test.sh).
source "$(dirname "$0")/lib.sh"
# shellcheck source=../patch/utility.sh
source "${REPO}/patch/utility.sh"
# shellcheck source=../patch/ui.sh
source "${REPO}/patch/ui.sh"

MCLOUD="${WORK}/mcloud"
copy_repo "$MCLOUD"

# docker records its calls; the volumes of ${STUB_DIR}/volumes exist (one per line, docker volume ls lists them), the
# gateways of the network infra are the ones of ${STUB_DIR}/gateways; curl answers the address of ifconfig.me
# shellcheck disable=SC2016
stub docker '(IFS="|"; echo "docker|$*") >> "${STUB_DIR}/calls.log"
[[ "$1" == "inspect" ]] && echo true
[[ "$1 $2 $3" == "network inspect infra" && "$*" == *Gateway* ]] && cat "${STUB_DIR}/gateways" 2> /dev/null
[[ "$1 $2" == "volume inspect" ]] && { grep -qx "$3" "${STUB_DIR}/volumes" 2> /dev/null || exit 1; }
[[ "$1 $2" == "volume ls" ]] && cat "${STUB_DIR}/volumes" 2> /dev/null
exit 0'
# shellcheck disable=SC2016
stub curl '[[ "$*" == *ifconfig.me* ]] && echo 203.0.113.10 && exit 0
cat > /dev/null
printf "\n000"'

# zbr <stdin text> <zebrunner.sh arguments...>: zebrunner.sh of the copy without the user's environment
zbr() {
  local input="$1"
  shift
  printf '%b' "$input" | env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
    /bin/bash "${MCLOUD}/zebrunner.sh" "$@" 2>&1 | unwrap
  return "${PIPESTATUS[1]}"
}

# compose_calls: the calls of docker compose but the creation of STF_TOKEN (compose run of stf-migrate) and the list of
# the images of the pull of start (compose config --images)
compose_calls() {
  calls docker | grep '^compose|' | grep -v -e '^compose|run|' -e '^compose|.*config|--images'
}

# setting <name> <value>: a setting of .env of the copy
setting() {
  set_line "${MCLOUD}/.env" "$1=$2"
}

# value <file> <name>: the value of a variable of an env file of the copy
value() {
  sed -n "s/^$2=//p" "${MCLOUD}/$1"
}

# geo <name>: the addresses of a geo of the locations of stf-proxy, one per line
geo() {
  sed -n "/^geo \\\$$1 {/,/^}/s/^  \(.*\) 1;\$/\1/p" "${MCLOUD}/configuration/stf-proxy/mdm/http-mdm.conf"
}

# mode <file>: the permissions of a file of the copy, as ls shows them (-rw-------)
mode() {
  # shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
  ls -l "${MCLOUD}/$1" | cut -c1-10
}

# exists <file>: yes when the file of the copy exists
exists() {
  [[ -e "${MCLOUD}/$1" ]] && echo yes || echo no
}

PROXY="configuration/stf-proxy/mdm"

# the answers of the interactive setup: https on mcloud.example.com:443, the admin, the mock sign-in (confirmed at the
# public address), no WireGuard tunnel, no start
mkdir -p "${MCLOUD}/configuration/stf-proxy/ssl"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=mcloud.example.com" \
  -keyout "${MCLOUD}/configuration/stf-proxy/ssl/ssl.key" -out "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt" > /dev/null 2>&1
SETUP_ANSWERS="https\nmcloud.example.com\n443\ny\n\n\ny\nmock\ny\nn\nn\n"

section "the MDM is off by default"
zbr "$SETUP_ANSWERS" setup > /dev/null
check "MDM_ENABLED is false in .env.original" "false" "$(sed -n 's/^MDM_ENABLED=//p' "${REPO}/.env.original")"
check "the safe defaults of .env.original: the binding of the nodes, no shared secret, no secret in a command line" \
  "true:false:false" "$(cd "$REPO" && printf '%s:%s:%s' "$(sed -n 's/^MDM_ENFORCE_NODE_BINDING=//p' .env.original)" \
    "$(sed -n 's/^MDM_ANDROID_SHARED_SECRET_ALLOWED=//p' .env.original)" "$(sed -n 's/^MDM_ANDROID_LEGACY_SETUP=//p' .env.original)")"
for default in MDM_ENFORCE_NODE_BINDING:-true MDM_ANDROID_SHARED_SECRET_ALLOWED:-false MDM_ANDROID_LEGACY_SETUP:-false; do
  check_contains "mcloud-mdm gets ${default%%:*}, ${default#*-} by default" \
    "- ${default%%:*}=\${${default}}" "$(cat "${REPO}/docker-compose.yml")"
done
check "the setup writes no mdm.env" "no" "$(exists mdm.env)"
check "the setup writes no location of the MDM" "" "$(ls "${MCLOUD}/${PROXY}"/*.conf 2> /dev/null)"
reset_calls
zbr "" start > /dev/null
check "start without the MDM starts no profile mdm" "compose|up|-d" "$(compose_calls)"

section "MDM_ENABLED needs https and true or false"
setting MDM_ENABLED yes
output="$(zbr "" start)"
check_contains "an invalid MDM_ENABLED is reported" "MDM_ENABLED of .env is 'yes', not true or false: the MDM is off." "$output"
check "an invalid MDM_ENABLED starts no profile mdm" "no" "$(exists mdm.env)"
setting MDM_ENABLED true
setting STF_URL http://mcloud.example.com:8082
output="$(zbr "" start)"
check_contains "http is reported" "MDM_ENABLED=true needs https, STF_URL of .env is http://mcloud.example.com:8082" "$output"
check "http starts no MDM" "no" "$(exists mdm.env)"
setting STF_URL https://mcloud.example.com:443

section "the MDM on"
setting MDM_SITE_ADDRESSES "203.0.113.10, 198.51.100.0/24,2001:db8::/32,not-an-address"
reset_calls
output="$(zbr "" start)"
check "start with the MDM starts the profile mdm" "compose|--profile|mdm|up|-d" "$(compose_calls)"
check_contains "an invalid address is reported" "'not-an-address' of MDM_SITE_ADDRESSES of .env is not an address" "$output"
check_contains "the missing agent APK is reported" "configuration/mdm/android/mcloud-mdm-agent.apk is missing" "$output"
check_contains "start shows the ssh tunnel of the admin UI" "ssh -L 9101:127.0.0.1:9101 <server>" "$output"
check "mdm.env is readable for its owner only" "-rw-------" "$(mode mdm.env)"
token="$(value mdm.env MDM_ENROLL_TOKEN)"
check "the enrollment token is generated" "48" "${#token}"
admin_token="$(value mdm.env MDM_ADMIN_TOKEN)"
check "the admin token is generated" "48" "${#admin_token}"
check "NanoHUB posts its webhook with the admin token" "http://admin:${admin_token}@mcloud-mdm:8081/webhook" \
  "$(value mdm.env NANOHUB_WEBHOOK_URL)"
check_not_contains "the admin token is not in the compose file" "NANOHUB_WEBHOOK_URL" "$(cat "${MCLOUD}/docker-compose.yml")"
for name in NANOHUB_API_KEY MYSQL_PASSWORD HMDM_PASSWORD HMDM_SHARED_SECRET SQL_PASS HMDM_MQTT_ADMIN_PASSWORD; do
  check "${name} is generated" "yes" "$([[ -n "$(value mdm.env "$name")" ]] && echo yes)"
done
check "NanoHUB gets the password of MySQL" "nanohub:$(value mdm.env MYSQL_PASSWORD)@tcp(mcloud-mdm-mysql:3306)/nanohub?parseTime=true" \
  "$(value mdm.env NANOHUB_STORAGE_DSN)"
check "Headwind MDM gets the shared secret of the agents" "$(value mdm.env HMDM_SHARED_SECRET)" "$(value mdm.env SHARED_SECRET)"
check "PostgreSQL and Headwind MDM share its password" "$(value mdm.env SQL_PASS):$(value mdm.env SQL_PASS)" \
  "$(value mdm.env POSTGRES_PASSWORD):$(value mdm.env PGPASSWORD)"
# the env file of every MDM service: the names of its secrets only, the values of mdm.env
names() {
  sed -n 's/^\([A-Z_]*\)=.*/\1/p' "${MCLOUD}/configuration/mdm/env/$1.env" | tr '\n' ' '
}
check "mcloud-mdm gets its tokens and the key of the secrets of the Android agents" \
  "MDM_ENROLL_TOKEN NANOHUB_API_KEY MDM_ADMIN_TOKEN HMDM_PASSWORD HMDM_SHARED_SECRET MDM_ANDROID_DEVICE_KEY " "$(names mcloud-mdm)"
device_key="$(value mdm.env MDM_ANDROID_DEVICE_KEY)"
check "the key of the secrets of the Android agents is generated" "64" "${#device_key}"
check "the key of the secrets of the Android agents goes to mcloud-mdm only" "configuration/mdm/env/mcloud-mdm.env" \
  "$(cd "$MCLOUD" && grep -l "$device_key" configuration/mdm/env/*.env)"
check "NanoHUB gets its API key, its database and its webhook" "NANOHUB_API_KEY NANOHUB_STORAGE_DSN NANOHUB_WEBHOOK_URL " \
  "$(names mcloud-mdm-nanohub)"
check "MySQL gets its password only" "MYSQL_PASSWORD " "$(names mcloud-mdm-mysql)"
check "Headwind MDM gets its database, the secret of the agents and the admin password of its MQTT broker" \
  "SQL_PASS SHARED_SECRET HMDM_MQTT_ADMIN_PASSWORD " "$(names mcloud-mdm-hmdm)"
mqtt_admin_password="$(value mdm.env HMDM_MQTT_ADMIN_PASSWORD)"
check "the admin password of the MQTT broker: 32 letters and digits" "32" "$(tr -dc 'A-Za-z0-9' <<< "$mqtt_admin_password" | wc -c | tr -d ' ')"
check "the admin password of the MQTT broker goes to Headwind MDM only" "configuration/mdm/env/mcloud-mdm-hmdm.env" \
  "$(cd "$MCLOUD" && grep -l "$mqtt_admin_password" configuration/mdm/env/*.env)"
check "PostgreSQL gets its password only" "POSTGRES_PASSWORD " "$(names mcloud-mdm-postgres)"
check "the init of Headwind MDM gets its database and the password of the admin" "PGPASSWORD HMDM_PASSWORD " \
  "$(names mcloud-mdm-hmdm-init)"
check "the values are the ones of mdm.env" "$(value mdm.env MYSQL_PASSWORD)" \
  "$(value configuration/mdm/env/mcloud-mdm-mysql.env MYSQL_PASSWORD)"
for service in mcloud-mdm mcloud-mdm-nanohub mcloud-mdm-mysql mcloud-mdm-hmdm mcloud-mdm-postgres mcloud-mdm-hmdm-init; do
  check "the env file of ${service} is readable for its owner only" "-rw-------" "$(mode "configuration/mdm/env/${service}.env")"
done
check "the sites of stf-proxy: the valid addresses" "203.0.113.10
198.51.100.0/24
2001:db8::/32" "$(geo mdm_device_site)"
check "the paths of the nodes: the sites only by default" "$(geo mdm_device_site)" "$(geo mdm_node_site)"
check "the locations of stf-proxy are readable for their owner only" "-rw-------" "$(mode "${PROXY}/server-mdm.conf")"
locations="$(cat "${MCLOUD}/${PROXY}/server-mdm.conf")"
check_contains "stf-proxy calls mcloud-mdm with the enrollment token" "proxy_set_header Authorization \"Bearer ${token}\";" "$locations"
check_contains "stf-proxy checks the node token" "proxy_pass http://\$upstream_node_auth/api/v1/nodes/self;" "$locations"
check_contains "stf-proxy takes the node of the token from stf-api" \
  "auth_request_set \$mdm_node \$upstream_http_x_mcloud_node;" "$locations"
check_contains "stf-proxy passes the node of the token to mcloud-mdm" "proxy_set_header X-MCloud-Node \$mdm_node;" "$locations"
# forwarded <text>: how many locations send the scheme, X-Forwarded-For and X-Real-IP of stf-proxy, <n>:<n>:<n>
forwarded() {
  printf '%s:%s:%s' "$(grep -cF "X-Forwarded-Proto \$forwarded_proto;" <<< "$1")" \
    "$(grep -cF "X-Forwarded-For \$remote_addr;" <<< "$1")" "$(grep -cF "X-Real-IP \$remote_addr;" <<< "$1")"
}
check "every location of the MDM sends the scheme and the address of stf-proxy" "6:6:6" "$(forwarded "$locations")"
check_not_contains "no forwarding header of a client reaches the MDM" "\$http_x_" "$locations"
check_not_contains "no forwarding header of a client is added to" "proxy_add_x_forwarded_for" "$locations"
check_not_contains "the admin UI is not published by default" "/mcloud/mdm/" "$locations"
check_not_contains "the admin token is not in the locations by default" "$admin_token" "$locations"
check_contains "the agents of Headwind MDM go to the gateway of mcloud-mdm" "set \$upstream_agents mcloud-mdm:8080;" "$locations"
check_not_contains "the gateway gets the URI the agents signed: no rewrite of /hmdm" "rewrite ^/hmdm" "$locations"
check_not_contains "Headwind MDM is not published" "mcloud-mdm-hmdm" "$locations"
check_contains "MQTT goes to the MQTT proxy of mcloud-mdm" "set \$upstream_mqtt mcloud-mdm:1883;" "$(cat "${MCLOUD}/configuration/mdm/mqtt.conf")"
check_not_contains "the broker of Headwind MDM is not published" "mcloud-mdm-hmdm" "$(cat "${MCLOUD}/configuration/mdm/mqtt.conf")"
check "the MQTT proxy allows the valid addresses only" "    allow 203.0.113.10;
    allow 198.51.100.0/24;
    allow 2001:db8::/32;
    deny all;" "$(grep -E '^ +(allow|deny) ' "${MCLOUD}/configuration/mdm/mqtt.conf")"
check_contains "a running stf-proxy reads the new locations" "exec|stf-proxy|nginx|-s|reload" "$(calls docker)"

section "the access token of STF"
check "no STF_TOKEN: no API of STF" "" "$(value mdm.env MDM_STF_URL)"
check_contains "the node binding is on by default: start reports a missing STF_TOKEN" \
  "MDM_ENFORCE_NODE_BINDING=true needs STF_TOKEN of variables.env" "$output"
check_not_contains "the setup does not: start makes STF_TOKEN" "MDM_ENFORCE_NODE_BINDING" "$(zbr "$SETUP_ANSWERS" setup)"
setting MDM_ENFORCE_NODE_BINDING false
check_not_contains "the node binding off needs no STF_TOKEN" "MDM_ENFORCE_NODE_BINDING" "$(zbr "" start)"
setting MDM_ENFORCE_NODE_BINDING yes
check_contains "an invalid MDM_ENFORCE_NODE_BINDING is reported" \
  "MDM_ENFORCE_NODE_BINDING of .env is 'yes', not true or false: mcloud-mdm does not start" "$(zbr "" start)"
setting MDM_ENFORCE_NODE_BINDING true
set_line "${MCLOUD}/variables.env" "STF_TOKEN=stf-token-123"
check_not_contains "MDM_ENFORCE_NODE_BINDING=true with STF_TOKEN is no problem" "MDM_ENFORCE_NODE_BINDING" "$(zbr "" start)"
setting MDM_ENFORCE_NODE_BINDING false
setting MDM_ANDROID_SHARED_SECRET_ALLOWED maybe
check_contains "an invalid MDM_ANDROID_SHARED_SECRET_ALLOWED is reported" \
  "MDM_ANDROID_SHARED_SECRET_ALLOWED of .env is 'maybe', not true or false: mcloud-mdm does not start" "$(zbr "" start)"
setting MDM_ANDROID_SHARED_SECRET_ALLOWED false
setting MDM_ANDROID_LEGACY_SETUP sometimes
check_contains "an invalid MDM_ANDROID_LEGACY_SETUP is reported" \
  "MDM_ANDROID_LEGACY_SETUP of .env is 'sometimes', not true or false: mcloud-mdm does not start" "$(zbr "" start)"
setting MDM_ANDROID_LEGACY_SETUP false
check "STF_TOKEN of variables.env goes to mcloud-mdm" "http://stf-api:3000|stf-token-123" "$(value mdm.env MDM_STF_URL)|$(value mdm.env MDM_STF_TOKEN)"
check "the token of STF goes to mcloud-mdm only" "configuration/mdm/env/mcloud-mdm.env" \
  "$(cd "$MCLOUD" && grep -l stf-token-123 configuration/mdm/env/*.env)"
set_line "${MCLOUD}/variables.env" "STF_TOKEN=stf-token-456"
zbr "" start > /dev/null
check "a new STF_TOKEN replaces it at the next start" "stf-token-456" "$(value mdm.env MDM_STF_TOKEN)"
set_line "${MCLOUD}/variables.env" "STF_TOKEN="

section "the next start keeps the secrets"
reset_calls
output="$(zbr "" start)"
check "the enrollment token is kept" "$token" "$(value mdm.env MDM_ENROLL_TOKEN)"
check "the admin token is kept" "$admin_token" "$(value mdm.env MDM_ADMIN_TOKEN)"
check "the admin password of the MQTT broker is kept" "$mqtt_admin_password" "$(value mdm.env HMDM_MQTT_ADMIN_PASSWORD)"
check "the key of the secrets of the Android agents is kept" "$device_key" "$(value mdm.env MDM_ANDROID_DEVICE_KEY)"
grep -v '^MDM_ANDROID_DEVICE_KEY=' "${MCLOUD}/mdm.env" > "${WORK}/mdm.env.old" && cp "${WORK}/mdm.env.old" "${MCLOUD}/mdm.env"
echo "MDM_ANDROID_DEVICE_KEY_PREVIOUS=${device_key}" >> "${MCLOUD}/mdm.env"
zbr "" start > /dev/null
new_key="$(value mdm.env MDM_ANDROID_DEVICE_KEY)"
check "the mdm.env of an earlier MCloud gets a key of the secrets of the Android agents, the others are kept" "64:${token}" \
  "${#new_key}:$(value mdm.env MDM_ENROLL_TOKEN)"
check "a previous key of a rotation is kept and goes to mcloud-mdm" "${device_key}:${device_key}" \
  "$(value mdm.env MDM_ANDROID_DEVICE_KEY_PREVIOUS):$(value configuration/mdm/env/mcloud-mdm.env MDM_ANDROID_DEVICE_KEY_PREVIOUS)"
grep -v '^MDM_ANDROID_DEVICE_KEY' "${MCLOUD}/mdm.env" > "${WORK}/mdm.env.old" && cp "${WORK}/mdm.env.old" "${MCLOUD}/mdm.env"
echo "MDM_ANDROID_DEVICE_KEY=${device_key}" >> "${MCLOUD}/mdm.env"
zbr "" start > /dev/null
grep -v '^HMDM_MQTT_ADMIN_PASSWORD=' "${MCLOUD}/mdm.env" > "${WORK}/mdm.env.old" && cp "${WORK}/mdm.env.old" "${MCLOUD}/mdm.env"
zbr "" start > /dev/null
check "the mdm.env of an earlier MCloud gets an admin password of the MQTT broker, the other secrets are kept" "32:${token}" \
  "$(value mdm.env HMDM_MQTT_ADMIN_PASSWORD | tr -d '\n' | wc -c | tr -d ' '):$(value mdm.env MDM_ENROLL_TOKEN)"
check "Headwind MDM gets the new one" "$(value mdm.env HMDM_MQTT_ADMIN_PASSWORD)" \
  "$(value configuration/mdm/env/mcloud-mdm-hmdm.env HMDM_MQTT_ADMIN_PASSWORD)"
check_not_contains "unchanged locations are not read again" "exec|stf-proxy|nginx|-s|reload" "$(calls docker)"
zbr "$SETUP_ANSWERS" setup > /dev/null
check "the setup keeps the enrollment token" "$token" "$(value mdm.env MDM_ENROLL_TOKEN)"
check "the setup keeps the MDM settings of .env" "true" "$(value .env MDM_ENABLED)"
touch "${MCLOUD}/configuration/mdm/android/mcloud-mdm-agent.apk"
check_not_contains "the agent APK is there" "mcloud-mdm-agent.apk is missing" "$(zbr "" start)"

section "the secrets of the databases of the MDM are never made again"
printf '%s\n' mcloud_mcloud-mdm-data mcloud_mcloud-mdm-mysql mcloud_mcloud-mdm-postgres > "${WORK}/volumes"
cp "${MCLOUD}/mdm.env" "${WORK}/mdm.env.kept"
rm -f "${MCLOUD}/mdm.env"
reset_calls
output="$(zbr "" start)"
check "a missing mdm.env with the volumes of the MDM fails the start" "1" "$?"
check_contains "the secrets of the databases are named" "mdm.env has no MYSQL_PASSWORD (mcloud-mdm-mysql), HMDM_PASSWORD, HMDM_SHARED_SECRET and SQL_PASS (mcloud-mdm-postgres)" "$output"
check_contains "the restore of mdm.env is explained" "Restore mdm.env (mdm.env.bak of ./zebrunner.sh backup" "$output"
check "no new mdm.env, nothing started" "no:" "$(exists mdm.env):$(compose_calls | grep '|up|')"
grep -v '^HMDM_SHARED_SECRET=' "${WORK}/mdm.env.kept" > "${MCLOUD}/mdm.env"
output="$(zbr "" start)"
check "a missing shared secret of the agents with the volume of Headwind MDM fails the start" "1" "$?"
check "no new shared secret" "" "$(value mdm.env HMDM_SHARED_SECRET)"
printf '%s\n' mcloud_mcloud-mdm-data mcloud_mcloud-mdm-mysql > "${WORK}/volumes"
zbr "" start > /dev/null
check "an MDM without the volume of Headwind MDM (an earlier MCloud) gets the secrets of Headwind MDM" "32:${token}" \
  "$(value mdm.env HMDM_SHARED_SECRET | tr -d '\n' | wc -c | tr -d ' '):$(value mdm.env MDM_ENROLL_TOKEN)"
cp "${WORK}/mdm.env.kept" "${MCLOUD}/mdm.env"

section "backup and restore of the volumes of the MDM"
# the volume of the configuration of Headwind MDM is gone: its archive of an earlier backup goes
printf '%s\n' mcloud_mcloud-mdm-data mcloud_mcloud-mdm-mysql mcloud_mcloud-mdm-postgres > "${WORK}/volumes"
touch "${MCLOUD}/backup/mdm-mcloud-mdm-hmdm-config.tar.gz"
reset_calls
zbr "" backup > /dev/null
alpine="alpine:$(value .env TAG_ALPINE)"
check "the archive of a volume that is gone is removed by backup" "no" "$(exists backup/mdm-mcloud-mdm-hmdm-config.tar.gz)"
check_not_contains "backup archives no volume that is gone" "mcloud-mdm-hmdm-config:/data" "$(calls docker)"
for volume in mcloud-mdm-data mcloud-mdm-mysql mcloud-mdm-postgres; do
  check_contains "backup archives ${volume}, for the user only" \
    "run|--rm|-v|mcloud_${volume}:/data:ro|-v|${MCLOUD}/backup:/var/backup|${alpine}|sh|-c|tar -czf /var/backup/mdm-${volume}.tar.gz -C /data . && chown $(id -u):$(id -g) /var/backup/mdm-${volume}.tar.gz && chmod 600 /var/backup/mdm-${volume}.tar.gz" \
    "$(calls docker)"
done
check_not_contains "backup leaves out the volumes made again" "mcloud-mdm-ca:/data" "$(calls docker)"
check "backup copies mdm.env with the volumes" "$token" "$(value mdm.env.bak MDM_ENROLL_TOKEN)"
# the stub writes no archive: the ones of the test
mkdir -p "${WORK}/vol" && echo state > "${WORK}/vol/state"
for volume in rethinkdb mdm-mcloud-mdm-data mdm-mcloud-mdm-mysql; do
  tar -czf "${MCLOUD}/backup/${volume}.tar.gz" -C "${WORK}/vol" .
done
rm -f "${MCLOUD}"/backup/mdm-mcloud-mdm-postgres.tar.gz
# another archive of backup/ is no volume of the MDM: restore leaves it alone
touch "${MCLOUD}/backup/mdm-mcloud-mdm-other.tar.gz"
mv "${MCLOUD}/mdm.env.bak" "${WORK}/mdm.env.bak"
reset_calls
output="$(zbr "" restore)"
check "restore of the volumes of the MDM without mdm.env.bak fails" "1" "$?"
check_contains "the missing mdm.env.bak is reported" "has the volumes of the MDM but no mdm.env.bak" "$output"
check "restore without mdm.env.bak changes nothing" "" "$(compose_calls)"
mv "${WORK}/mdm.env.bak" "${MCLOUD}/mdm.env.bak"
printf '%s\n' mcloud_mcloud-mdm-data > "${WORK}/volumes"
reset_calls
zbr "" restore > /dev/null
check "restore extracts the database, then the volumes of the MDM, then removes the containers" "rethinkdb
mcloud_mcloud-mdm-data
volume create mcloud_mcloud-mdm-mysql
mcloud_mcloud-mdm-mysql
down" "$(calls docker | sed -n -e 's/.*rethinkdb:.*/rethinkdb/p' -e 's/^run|--rm|-v|\(mcloud_mcloud-mdm-[a-z]*\):\/data|.*/\1/p' \
  -e 's/^volume|create|.*|\(mcloud_mcloud-mdm-[a-z]*\)$/volume create \1/p' -e 's/^compose|.*|down$/down/p')"
check_contains "an archive replaces the content of its volume" "find /data -mindepth 1 -delete && tar -xzf /var/backup/mdm-mcloud-mdm-data.tar.gz -C /data" "$(calls docker)"
check_contains "a new volume is one of the project of docker compose" "volume|create|--label|com.docker.compose.project=mcloud|--label|com.docker.compose.volume=mcloud-mdm-mysql|mcloud_mcloud-mdm-mysql" "$(calls docker)"
check_not_contains "restore takes no other archive" "mdm-mcloud-mdm-other" "$(calls docker)"
rm -f "${MCLOUD}/backup/mdm-mcloud-mdm-other.tar.gz"
rm -f "${WORK}/volumes"

section "a configuration of stf-proxy of a setup before the MDM"
cp "${MCLOUD}/.env" "${WORK}/env.current"
grep -vE '^(MDM_|TAG_MDM|TAG_NANOHUB|TAG_HMDM)' "${WORK}/env.current" > "${MCLOUD}/.env"
# no final newline
printf 'MDM_ENABLED=true\nMDM_SITE_ADDRESSES=203.0.113.10' >> "${MCLOUD}/.env"
zbr "" start > /dev/null
check "start adds the tags of the images of the MDM to the .env of an earlier MCloud" "$(value .env.original TAG_MDM):$(value .env.original TAG_NANOHUB):9101" \
  "$(value .env TAG_MDM):$(value .env TAG_NANOHUB):$(value .env MDM_ADMIN_PORT)"
check "start keeps the settings of .env" "true:203.0.113.10" "$(value .env MDM_ENABLED):$(value .env MDM_SITE_ADDRESSES)"
check "start adds the safe defaults to the .env of an earlier MCloud whose MDM never ran" "true:false:false" \
  "$(value .env MDM_ENFORCE_NODE_BINDING):$(value .env MDM_ANDROID_SHARED_SECRET_ALLOWED):$(value .env MDM_ANDROID_LEGACY_SETUP)"
grep -vE '^(MDM_ENFORCE|MDM_ANDROID)' "${WORK}/env.current" > "${MCLOUD}/.env"
printf '%s\n' mcloud_mcloud-mdm-data > "${WORK}/volumes"
zbr "" start > /dev/null
check "an MDM that ran keeps the earlier values (the doctor warns)" "false:true:true" \
  "$(value .env MDM_ENFORCE_NODE_BINDING):$(value .env MDM_ANDROID_SHARED_SECRET_ALLOWED):$(value .env MDM_ANDROID_LEGACY_SETUP)"
setting MDM_ENFORCE_NODE_BINDING true
zbr "" start > /dev/null
check "a value of .env is kept" "true" "$(value .env MDM_ENFORCE_NODE_BINDING)"
grep -v '^MDM_ANDROID_LEGACY_SETUP=' "${MCLOUD}/.env" > "${WORK}/env.old" && cp "${WORK}/env.old" "${MCLOUD}/.env"
zbr "$SETUP_ANSWERS" setup > /dev/null
check "the setup of an MDM that ran keeps the earlier value of a new setting and the values of .env" "true:true:true" \
  "$(value .env MDM_ENFORCE_NODE_BINDING):$(value .env MDM_ANDROID_SHARED_SECRET_ALLOWED):$(value .env MDM_ANDROID_LEGACY_SETUP)"
rm -f "${WORK}/volumes"
check "every setting once" "1" "$(grep -c '^MDM_ENABLED=' "${MCLOUD}/.env")"
cp "${WORK}/env.current" "${MCLOUD}/.env"
conf="${MCLOUD}/configuration/stf-proxy/nginx.conf"
generated="$(cat "$conf")"
grep -v 'include /etc/nginx/mdm/' "$conf" > "${WORK}/nginx.conf.old"
cp "${WORK}/nginx.conf.old" "$conf"
shasum -a 256 "$conf" 2> /dev/null | cut -d ' ' -f 1 > "${conf}.sha256" || sha256sum "$conf" | cut -d ' ' -f 1 > "${conf}.sha256"
reset_calls
zbr "" start > /dev/null
check "start writes the includes of the MDM into a generated configuration" "$generated" "$(cat "$conf")"
check_contains "a running stf-proxy reads it again" "exec|stf-proxy|nginx|-s|reload" "$(calls docker)"
check_not_contains "the configuration is still the generated one" "changed by hand" "$(zbr "" start)"
cp "${WORK}/nginx.conf.old" "$conf"
echo "# a change by hand" >> "$conf"
output="$(zbr "" start)"
check_contains "a configuration changed by hand is reported" "was changed by hand and has no includes of the MDM" "$output"
check_contains "a configuration changed by hand is kept" "# a change by hand" "$(cat "$conf")"
printf '%s\n' "$generated" > "$conf"
shasum -a 256 "$conf" 2> /dev/null | cut -d ' ' -f 1 > "${conf}.sha256" || sha256sum "$conf" | cut -d ' ' -f 1 > "${conf}.sha256"

section "the options"
setting MDM_ADMIN_PUBLIC true
zbr "" start > /dev/null
check_contains "MDM_ADMIN_PUBLIC=true publishes the admin UI for the admins of STF" "auth_request /_hub_auth/admin;" \
  "$(cat "${MCLOUD}/${PROXY}/server-mdm.conf")"
check_contains "stf-proxy calls the admin UI with the admin token" \
  "proxy_set_header Authorization \"Bearer ${admin_token}\";" "$(cat "${MCLOUD}/${PROXY}/server-mdm.conf")"
check "the admin UI gets the scheme and the address of stf-proxy too" "7:7:7" \
  "$(forwarded "$(cat "${MCLOUD}/${PROXY}/server-mdm.conf")")"
setting MDM_SITE_ADDRESSES ""
check_contains "no address is reported" "MDM_SITE_ADDRESSES of .env has no address" "$(zbr "" start)"
check "no address: nobody reaches the MDM" "" "$(grep ' 1;$' "${MCLOUD}/${PROXY}/http-mdm.conf")"
setting ADB_RELAY true
reset_calls
zbr "" start > /dev/null
check "adb-relay and the MDM" "compose|--profile|adb-relay|--profile|mdm|up|-d" "$(compose_calls)"
setting ADB_RELAY false

section "a node on the server"
setting MDM_ADMIN_PUBLIC false
setting MDM_SITE_ADDRESSES "203.0.113.10"
printf '172.18.0.1 fd00:18::1 \n' > "${WORK}/gateways"
zbr "" start > /dev/null
check "MDM_SERVER_NODE is false in .env.original" "false" "$(sed -n 's/^MDM_SERVER_NODE=//p' "${REPO}/.env.original")"
check "off: the gateway of infra reaches nothing" "203.0.113.10" "$(geo mdm_node_site)"
setting MDM_SERVER_NODE true
reset_calls
output="$(zbr "" start)"
check "on: the paths of the nodes for the sites and the gateways of infra" "203.0.113.10
172.18.0.1
fd00:18::1" "$(geo mdm_node_site)"
check "on: the paths of the devices for the sites only" "203.0.113.10" "$(geo mdm_device_site)"
check_contains "a running stf-proxy reads the gateways" "exec|stf-proxy|nginx|-s|reload" "$(calls docker)"
check_not_contains "a gateway is no problem" "MDM_SERVER_NODE" "$output"
# site_of <location>: the geo the location of stf-proxy that starts so checks
site_of() {
  awk -v start="location $1" 'index($0, start) == 1 { found = 1 } found && /if \(\$mdm_/ { print $2; exit }' \
    "${MCLOUD}/${PROXY}/server-mdm.conf" | tr -d '($'
}
for location in '~ ^/(mdm|checkin)$' '= /scep' '~ ^/hmdm/'; do
  check "${location}: the sites of the devices" "mdm_device_site" "$(site_of "$location")"
done
check "the paths of the nodes: the sites of the nodes" "mdm_node_site" \
  "$(site_of '~ ^/(mdm/(enroll|status|release)|android/(enroll|status|release))$')"
check "the agent APK: the sites of the nodes" "mdm_node_site" "$(site_of '= /android/agent.apk')"
check "MQTT: the sites only" "    allow 203.0.113.10;
    deny all;" "$(grep -E '^ +(allow|deny) ' "${MCLOUD}/configuration/mdm/mqtt.conf")"
setting MDM_SITE_ADDRESSES "203.0.113.10,172.18.0.1"
zbr "" start > /dev/null
check "a gateway of MDM_SITE_ADDRESSES once" "203.0.113.10
172.18.0.1
fd00:18::1" "$(geo mdm_node_site)"
setting MDM_SITE_ADDRESSES "203.0.113.10"
: > "${WORK}/gateways"
output="$(zbr "" start)"
check_contains "no gateway of infra is reported" "MDM_SERVER_NODE=true, but the docker network infra has no gateway" "$output"
check "no gateway: the sites only" "203.0.113.10" "$(geo mdm_node_site)"
check_not_contains "the setup does not report it: start creates infra" "MDM_SERVER_NODE" "$(zbr "$SETUP_ANSWERS" setup)"
setting MDM_SERVER_NODE yes
check_contains "an invalid MDM_SERVER_NODE is reported" \
  "MDM_SERVER_NODE of .env is 'yes', not true or false: a node on this server does not reach the MDM" "$(zbr "" start)"
setting MDM_SERVER_NODE false
rm -f "${WORK}/gateways"

section "stop, down, the MDM off, shutdown"
reset_calls
zbr "" stop > /dev/null
check "stop stops the MDM too" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|stop" "$(compose_calls)"
reset_calls
zbr "" down > /dev/null
check "down removes the MDM too" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down" "$(compose_calls)"
setting MDM_ENABLED false
reset_calls
zbr "" start > /dev/null
check "MDM_ENABLED=false starts no profile mdm" "compose|up|-d" "$(compose_calls)"
check "MDM_ENABLED=false removes the locations" "" "$(ls "${MCLOUD}/${PROXY}"/*.conf 2> /dev/null)"
check "MDM_ENABLED=false keeps mdm.env (the passwords of the databases)" "yes" "$(exists mdm.env)"
zbr "" backup > /dev/null
check "backup copies mdm.env" "$token" "$(value mdm.env.bak MDM_ENROLL_TOKEN)"
# shutdown_with <input> [<NAME=value>...]: a shutdown of a copy of the settings, with the volumes of the project
shutdown_with() {
  local input="$1"
  shift
  for file in .env variables.env mdm.env mdm.env.bak backup/settings.env; do
    cp "${MCLOUD}/${file}" "${WORK}/kept.${file//\//_}" 2> /dev/null
  done
  printf '%s\n' mcloud_stf-db-volume mcloud_mcloud-mdm-data mcloud_mcloud-mdm-mysql > "${WORK}/volumes"
  reset_calls
  printf '%b' "$input" | env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
    "$@" /bin/bash "${MCLOUD}/zebrunner.sh" shutdown 2>&1 | unwrap
}
# restore_settings: the settings of before shutdown_with
restore_settings() {
  for file in .env variables.env mdm.env mdm.env.bak backup/settings.env; do
    cp "${WORK}/kept.${file//\//_}" "${MCLOUD}/${file}" 2> /dev/null
  done
  rm -f "${WORK}/volumes"
}
output="$(shutdown_with 'y\nn\n')"
check_contains "shutdown explains what the devices lose with the MDM" "an Android device with the agent as its device owner can only be reset to factory settings" "$output"
check "a declined removal of the MDM keeps its volumes" "volume|rm|mcloud_stf-db-volume" "$(calls docker | grep '^volume|rm|')"
check "a declined removal of the MDM keeps mdm.env and its backup" "yes:yes" "$(exists mdm.env):$(exists mdm.env.bak)"
check_contains "the kept MDM is reported" "The MDM is kept: the volumes mcloud_mcloud-mdm-*, mdm.env and mdm.env.bak" "$output"
restore_settings
shutdown_with "" SHUTDOWN_CONFIRMED=1 > /dev/null
check "a shutdown of Zebrunner CE keeps the MDM" "volume|rm|mcloud_stf-db-volume:yes" "$(calls docker | grep '^volume|rm|'):$(exists mdm.env)"
restore_settings
shutdown_with "" SHUTDOWN_CONFIRMED=1 MDM_SHUTDOWN_CONFIRMED=1 > /dev/null
check "MDM_SHUTDOWN_CONFIRMED=1 removes the MDM too" "volume|rm|mcloud_stf-db-volume
volume|rm|mcloud_mcloud-mdm-data
volume|rm|mcloud_mcloud-mdm-mysql:no" "$(calls docker | grep '^volume|rm|'):$(exists mdm.env)"
restore_settings
shutdown_with 'y\ny\n' > /dev/null
check "shutdown removes the services" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down" "$(compose_calls | tail -n 1)"
check "a confirmed removal of the MDM removes its volumes" "volume|rm|mcloud_stf-db-volume
volume|rm|mcloud_mcloud-mdm-data
volume|rm|mcloud_mcloud-mdm-mysql" "$(calls docker | grep '^volume|rm|')"
check "shutdown removes mdm.env and its backup" "no:no" "$(exists mdm.env):$(exists mdm.env.bak)"
check "shutdown keeps the agent APK" "yes" "$(exists configuration/mdm/android/mcloud-mdm-agent.apk)"
rm -f "${WORK}/volumes"

finish

#!/bin/bash
# Tests of zebrunner.sh: its commands on a copy of the repository; docker and curl are stubs, docker only records
# its calls (the services themselves are checked by tests/compose_test.sh).
source "$(dirname "$0")/lib.sh"
# shellcheck source=../patch/utility.sh
source "${REPO}/patch/utility.sh"
# shellcheck source=../patch/ui.sh
source "${REPO}/patch/ui.sh"

MCLOUD="${WORK}/mcloud"
copy_repo "$MCLOUD"

# the stub body is expanded when the stub runs; NO_NETWORK=1: the infra network is missing; `compose ps` prints
# ${STUB_DIR}/running
# shellcheck disable=SC2016
stub docker '(IFS="|"; echo "docker|$*") >> "${STUB_DIR}/calls.log"
[[ "$1 $2" == "network inspect" && "$NO_NETWORK" == "1" ]] && exit 1
[[ "$1 $2" == "compose ps" ]] && cat "${STUB_DIR}/running" 2> /dev/null
# the images of compose config --images: the lines of ${STUB_DIR}/images, the ones of ${STUB_DIR}/local are on the server;
# docker pull: refused for the rate while ${STUB_DIR}/rate-limited has lines (one taken per pull), not found for the
# images of ${STUB_DIR}/missing
[[ "$1" == "compose" && "$*" == *"config --images"* ]] && cat "${STUB_DIR}/images" 2> /dev/null
[[ "$1 $2" == "image inspect" ]] && { grep -qx "$3" "${STUB_DIR}/local" 2> /dev/null || exit 1; }
if [[ "$1" == "pull" ]]; then
  grep -qx "${*: -1}" "${STUB_DIR}/missing" 2> /dev/null && { echo "manifest unknown" >&2; exit 1; }
  if [[ -s "${STUB_DIR}/rate-limited" ]]; then
    sed -i.orig 1d "${STUB_DIR}/rate-limited"
    echo "toomanyrequests: Rate exceeded" >&2
    exit 1
  fi
fi
# the volume of the database exists with ${STUB_DIR}/db-volume; docker ps: the folder of ${STUB_DIR}/project-dir runs it
# the volumes of the MDM: the ones of ${STUB_DIR}/volumes (one per line, docker volume ls lists them)
[[ "$1 $2" == "volume inspect" && "$3" == *_mcloud-mdm-* ]] && { grep -qx "$3" "${STUB_DIR}/volumes" 2> /dev/null || exit 1; }
[[ "$1 $2" == "volume inspect" ]] && { [[ -f "${STUB_DIR}/db-volume" ]] || exit 1; }
[[ "$1 $2" == "volume ls" ]] && cat "${STUB_DIR}/volumes" 2> /dev/null
[[ "$1" == "ps" ]] && cat "${STUB_DIR}/project-dir" 2> /dev/null
# docker inspect of stf-proxy: running unless ${STUB_DIR}/proxy-down; docker exec: the ports of ${STUB_DIR}/unreachable fail
[[ "$1" == "inspect" ]] && { [[ -f "${STUB_DIR}/proxy-down" ]] && echo false || echo true; }
[[ "$1" == "exec" ]] && grep -qx "${*: -1}" "${STUB_DIR}/unreachable" 2> /dev/null && exit 1
# docker run of age (the encrypted backup without age on the server): the input after a line of its own, not encrypted
[[ "$1" == "run" && "$*" == *"exec age"* ]] && { echo age-container; cat; }
# compose up of acme for the first certificate: the files of ${STUB_DIR}/acme-ssl are the certificate it gets
[[ "$*" == *"--force-recreate acme"* && -d "${STUB_DIR}/acme-ssl" ]] && cp "${STUB_DIR}/acme-ssl/"* configuration/stf-proxy/ssl/
# compose run of stf-migrate: the migration fails with ${STUB_DIR}/migrate-fails; stf token-add prints the token of
# ${STUB_DIR}/new-token, without it the STF image has no such command
if [[ "$1 $2" == "compose run" ]]; then
  if [[ "$*" == *"token-add"* ]]; then
    [[ -f "${STUB_DIR}/new-token" ]] || { echo "Unknown argument: token-add"; exit 1; }
    echo "INF/cli:token-add 1 [*] Access token \"mcloud\" of \"admin@zebrunner.com\" created"
    echo "token=$(cat "${STUB_DIR}/new-token")"
  elif [[ -f "${STUB_DIR}/migrate-fails" ]]; then
    echo "FTL/cli:migrate 1 [*] Migration had an error: connection refused"
    exit 1
  fi
fi
exit 0'
# curl: the address of ifconfig.me; the STF API answers ${STUB_DIR}/answer with the status ${STUB_DIR}/status (of
# ${STUB_DIR}/status.user for /api/v1/user when it exists; ${STUB_DIR}/answer.devices for /api/v1/devices and
# ${STUB_DIR}/answer.nodes with 200 for GET /api/v1/nodes when they exist), the configuration of stdin goes to
# ${STUB_DIR}/curl.stdin
# shellcheck disable=SC2016
stub curl '[[ "$*" == *ifconfig.me* ]] && echo 203.0.113.10 && exit 0
(IFS="|"; echo "curl|$*") >> "${STUB_DIR}/calls.log"
cat > "${STUB_DIR}/curl.stdin"
answer="${STUB_DIR}/answer"
status="${STUB_DIR}/status"
[[ "${*: -1}" == */api/v1/devices* && -f "${STUB_DIR}/answer.devices" ]] && answer="${STUB_DIR}/answer.devices"
[[ "${*: -1}" == */api/v1/nodes && -f "${STUB_DIR}/answer.nodes" ]] && answer="${STUB_DIR}/answer.nodes" && status="${STUB_DIR}/status.nodes"
[[ "${*: -1}" == */api/v1/user && -f "${STUB_DIR}/status.user" ]] && status="${STUB_DIR}/status.user"
cat "$answer" 2> /dev/null
printf "\n%s" "$(cat "$status" 2> /dev/null || echo 000)"'

# docker_calls: the calls of docker but the check of the containers of another folder (docker ps) and the creation of
# STF_TOKEN (compose run, see token_calls)
docker_calls() {
  calls docker | grep -v -e '^ps|' -e '^compose|run|' -e '^compose|.*config|--images' -e '^image|inspect|' -e '^pull|'
}

# token_calls: the calls of docker that create STF_TOKEN
token_calls() {
  calls docker | grep '^compose|run|'
}

# zbr <stdin text> <zebrunner.sh arguments...>: runs zebrunner.sh of the copy without the user's environment,
# with the NAME=value items of the zbr_env array
zbr_env=()
zbr() {
  local input="$1"
  shift
  printf '%b' "$input" | env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
    "${zbr_env[@]}" /bin/bash "${MCLOUD}/zebrunner.sh" "$@" 2>&1 | unwrap
  return "${PIPESTATUS[1]}"
}

# zbr_end <stdin text> <zebrunner.sh arguments...>: zbr for an input that ends, then "exit <status>"; at most 20
# seconds (timeout) and 50 lines: a question asked again forever is cut there
zbr_end() {
  local input="$1"
  shift
  {
    printf '%b' "$input" | env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
      "$TIMEOUT" 20 /bin/bash "${MCLOUD}/zebrunner.sh" "$@" 2>&1
    echo "exit $?"
  } | unwrap | head -n 50
}
TIMEOUT="$(command -v timeout || command -v gtimeout)"

# mode <file>: the permissions of a file of the copy, as ls shows them (-rw-------)
mode() {
  # shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
  ls -l "${MCLOUD}/$1" | cut -c1-10
}

# inode <file>: the inode of a file of the copy, the bind mount of a file sees a file written in place only
inode() {
  # shellcheck disable=SC2012 # one known file, ls is the same on Linux and macOS
  ls -i "${MCLOUD}/$1" | awk '{print $1}'
}

# value <file> <name>: the value of a variable of an env file of the copy
value() {
  sed -n "s/^$2=//p" "${MCLOUD}/$1"
}

# files_of <folder>: the names of the files of a folder, sorted, on one line
files_of() {
  local file
  for file in "$1"/* "$1"/.[!.]*; do
    if [[ -e "$file" ]]; then
      echo "${file##*/}"
    fi
  done | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'
}

# set_env <name> <value>: the line of a setting of .env of the copy, written in place
set_env() {
  grep -v "^$1=" "${MCLOUD}/.env" > "${WORK}/env.tmp"
  echo "$1=$2" >> "${WORK}/env.tmp"
  cat "${WORK}/env.tmp" > "${MCLOUD}/.env"
}

# sha256_of <file>: the SHA-256 of a file, independent of the one of zebrunner.sh
sha256_of() {
  python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
}

# curve_keys: ok when variables.env has the CURVE keys of a new deployment, 64 hex characters, the public key of the
# triproxies the one of their secret key (X25519 of patch/curve_keygen.py, the check of the keys of openssl too)
curve_keys() {
  local public
  local secret
  local units
  public="$(value variables.env STF_ZMQ_CURVE_SERVER_PUBLIC_KEY)"
  secret="$(value variables.env STF_ZMQ_CURVE_SERVER_SECRET_KEY)"
  units="$(value variables.env STF_ZMQ_CURVE_SECRET_KEY)"
  if [[ "$secret" =~ ^[0-9a-f]{64}$ && "$units" =~ ^[0-9a-f]{64}$ && "$units" != "$secret" &&
    "public=${public}" == "$(printf '%s\n' "$secret" | python3 "${REPO}/patch/curve_keygen.py" - | head -1)" ]]; then
    echo ok
  fi
}

# the answers of the interactive setup: protocol, host, port, confirmation, admin name, admin email, confirmation,
# the sign-in of the previous setup, no start of the services
answers() {
  printf '%s\n' "$1" "$2" "$3" y "$4" "$5" y mock y n n
}

# certificate <directory> <host>: a self-signed certificate and its key as ssl.crt and ssl.key of the directory
certificate() {
  mkdir -p "$1"
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$2" -keyout "$1/ssl.key" -out "$1/ssl.crt" > /dev/null 2>&1
}

# badge <title>: a title of patch/ui.sh without colors
badge() {
  printf '[ %s ]' "$1"
}

section "help"
output="$(zbr "" --help)"
check "--help succeeds" "0" "$?"
check "-h is --help" "$output" "$(zbr "" -h)"
check_contains "help starts with the banner of MCloud and its version" \
  "[ ZEBRUNNER ] MCloud" "$(sed -n 2p <<< "$output")"
stf_tag="$(sed -n 's/^TAG_STF=//p' "${REPO}/.env.original")"
check_contains "the banner shows the version of MCloud" "${stf_tag%-latest}" "$(sed -n 2p <<< "$output")"
check_contains "help shows the usage" "> ./zebrunner.sh <command> [options]" "$output"
for group in "SET UP" RUN MAINTAIN NODES HELP OPTIONS; do
  check_contains "help groups the commands: ${group}" "  $(badge "$group")" "$output"
done
for command in setup start stop restart down shutdown backup restore version doctor node-invite nodes help completion "--help,"; do
  check_contains "help lists ${command}" $'\n'"   ${command} " "$output"
done
check "the commands are in their groups" "SET UP setup RUN start stop restart down MAINTAIN backup restore shutdown version doctor NODES node-invite nodes nodes nodes nodes HELP help completion OPTIONS --help," \
  "$(sed -n -e 's/^  \[ \(.*\) \]$/\1/p' -e 's/^   \([^ ][^ ]*\).*/\1/p' <<< "$output" | tr '\n' ' ' | sed 's/ $//')"
for subcommand in "[list]" "check <label>" "revoke <label>" "delete <label>"; do
  check_contains "help lists nodes ${subcommand}" "   nodes       ${subcommand} " "$output"
done
check_contains "help shows the arguments of node-invite" "   node-invite <label> <address> [<minutes>]" "$output"
check_contains "help ends with the telegram channel" "For more help join telegram channel: https://t.me/zebrunner" "$(tail -1 <<< "$output")"
check "help is ASCII without a UTF-8 locale" "" "$(LC_ALL=C grep -n '[^ -~]' <<< "$output")"
check "help is --help" "$output" "$(zbr "" help)"
zbr "" > /dev/null
check "no command fails as before" "1" "$?"
check "no command shows the help" "$output" "$(zbr "")"
output="$(zbr "" unknown)"
check "an unknown command fails with 2" "2" "$?"
check_contains "an unknown command is named" "| Unknown command 'unknown'." "$output"
check_contains "an unknown command shows the usage" "> ./zebrunner.sh <command> [options]" "$output"
check_not_contains "an unknown command does not show the whole help" "[ SET UP ]" "$output"
check "an unknown command calls no tool" "" "$(calls docker)$(calls curl)"
for typo in "strat:'start'" "Setup:'setup'" "nodess:'nodes'" "node:'node-invite' or 'nodes'" "res:'restart' or 'restore'" \
  "versions:'version'" "--hlep:'--help'"; do
  check_contains "the command closest to ${typo%%:*}" "| Unknown command '${typo%%:*}'. Did you mean ${typo#*:}?" \
    "$(zbr "" "${typo%%:*}")"
done
check_contains "no command is close to xyz" "| Unknown command 'xyz'."$'\n' "$(zbr "" xyz)"
check_contains "an unknown command is shown without the escapes of the terminal" "| Unknown command 'a[31mb'." \
  "$(zbr "" "$(printf 'a\033[31mb')")"
check_contains "a long unknown command is cut: a pasted secret is not shown whole" \
  "| Unknown command 'mcloud-join://mcloud.example.com...'." "$(zbr "" "mcloud-join://mcloud.example.com:443?token=mci1.secret")"
check_not_contains "a long unknown command is cut before its end" "mci1.secret" \
  "$(zbr "" "mcloud-join://mcloud.example.com:443?token=mci1.secret")"

section "help of a command"
for command in setup start stop restart down shutdown backup restore version doctor node-invite nodes help completion; do
  output="$(zbr "" help "$command")"
  check "help ${command} succeeds" "0" "$?"
  check_contains "help ${command} shows its usage" "> ./zebrunner.sh ${command}" "$(sed -n 2p <<< "$output")"
  check "${command} --help is help ${command}" "$output" "$(zbr "" "$command" --help)"
  check "${command} -h is help ${command}" "$output" "$(zbr "" "$command" -h)"
  check "help ${command} is ASCII without a UTF-8 locale" "" "$(LC_ALL=C grep -n '[^ -~]' <<< "$output")"
done
check_contains "help node-invite explains its arguments" "   <minutes>                       The validity of the invite, 1-1440 minutes," \
  "$(zbr "" help node-invite)"
check_contains "help nodes explains its subcommands" "   revoke      <label>             The revocation of a node" "$(zbr "" help nodes)"
check "the help of a subcommand is the one of nodes" "$(zbr "" help nodes)" "$(zbr "" nodes check --help)"
output="$(zbr "" help strat)"
check "help of an unknown command fails with 2" "2" "$?"
check_contains "help of an unknown command shows the closest one" "| Unknown command 'strat'. Did you mean 'start'?" "$output"
reset_calls
zbr "" setup --help > /dev/null
check "setup --help asks nothing and writes nothing" "no:no:" \
  "$([[ -e "${MCLOUD}/.env" ]] && echo yes || echo no):$([[ -e "${MCLOUD}/variables.env" ]] && echo yes || echo no):$(calls docker)$(calls curl)"
zbr_env=(ZBR_INSTALLER=1)
zbr "" setup -h > /dev/null
zbr_env=()
check "setup -h of Zebrunner CE writes nothing" "no" "$([[ -e "${MCLOUD}/.env" ]] && echo yes || echo no)"
for command in start stop restart down backup restore doctor node-invite nodes; do
  zbr "" "$command" --help > /dev/null
  check "${command} --help runs nothing" "0:" "$?:$(calls docker)$(calls curl)"
done

section "setup"
output="$(zbr "$(answers "" mcloud.example.com "" "" "")" setup)"
check "the setup with the defaults succeeds" "0" "$?"
check "https is the default protocol, 443 the default port" "https://mcloud.example.com:443" "$(value .env STF_URL)"
check "STF_PORT 443 by default" "443" "$(value .env STF_PORT)"
check_contains "the missing certificate of the default https is reported" "https needs the certificate of mcloud.example.com" "$output"
# the other checks: http, the answers of the user
output="$(zbr "$(answers http mcloud.example.com 80 "" "")" setup)"
check "the setup succeeds" "0" "$?"
check_not_contains "the change of the protocol is not a change by hand of nginx.conf" "nginx.conf.previous" "$output"
check "the change of the protocol keeps no nginx.conf.previous" "no" \
  "$([[ -e "${MCLOUD}/configuration/stf-proxy/nginx.conf.previous" ]] && echo yes || echo no)"
check "STF_URL of .env" "http://mcloud.example.com:80" "$(value .env STF_URL)"
check "STF_PORT of .env" "80" "$(value .env STF_PORT)"
check "the mock sign-in" "auth-mock" "$(value .env AUTH_SYSTEM)"
check "the image tags of .env.original" "$(grep '^TAG_' "${REPO}/.env.original")" "$(grep '^TAG_' "${MCLOUD}/.env")"
check "STF_URL of variables.env" "http://mcloud.example.com:80" "$(value variables.env STF_URL)"
secret="$(value variables.env SECRET)"
storage_token="$(value variables.env STF_STORAGE_TOKEN)"
check "a new SECRET is generated" "48" "${#secret}"
check "STF_STORAGE_TOKEN is generated" "64" "${#storage_token}"
check "the admin name" "admin" "$(value variables.env STF_ADMIN_NAME)"
check "the admin email" "admin@zebrunner.com" "$(value variables.env STF_ADMIN_EMAIL)"
check "no Zebrunner sign-in" "" "$(value variables.env ZEBRUNNER_LOGIN_URL)"
check "variables.env ends with a newline" "" "$(tail -c 1 "${MCLOUD}/variables.env")"
check_contains "the enrollment of the nodes is explained" "./zebrunner.sh node-invite <label> <address>" "$output"
check "the mock sign-in by default" "auth-mock:auth/mock/" "$(value .env AUTH_SYSTEM):$(value .env AUTH_URL)"
check_not_contains "no device host is asked" "Device hosts" "$output"
for name in AGENT_HOSTS ADB_RELAY_HOSTS; do
  check "no ${name} in .env" "" "$(grep "^${name}=" "${MCLOUD}/.env")"
done
for name in NODE_REGISTRATION_TOKEN STF_ZMQ_CURVE_CLIENT_KEYS; do
  check "no ${name} in variables.env" "" "$(grep "^${name}=" "${MCLOUD}/variables.env")"
done
check_contains "AGENTS_ADDRESS 0.0.0.0 is reported" \
  "AGENTS_ADDRESS of .env is 0.0.0.0: the nodes reach MCloud at mcloud.example.com (the host of STF_URL" "$output"
check "no access token for adb-relay without its auto mode" "" "$(cat "${MCLOUD}/configuration/adb-relay/stf-token")"
check "the token file of adb-relay is readable for its owner only" "-rw-------" "$(mode configuration/adb-relay/stf-token)"
check_not_contains "no warning of the optional adb relay" "ADB_RELAY" "$output"
check "the mock sign-in is behind the basic authentication" "true" "$(value variables.env STF_AUTH_MOCK_USE_BASIC_AUTH)"
check "the user of the basic authentication" "'mcloud'" "$(value variables.env STF_AUTH_MOCK_BASIC_AUTH_USERNAME)"
mock_password="$(value variables.env STF_AUTH_MOCK_BASIC_AUTH_PASSWORD)"
check "the password of the basic authentication is generated" "26" "${#mock_password}"
check_contains "the password of the sign-in is shown" "the password ${mock_password}" "$output"
check "the user of the admins" "'mcloud-admin'" "$(value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_USERNAME)"
admin_password="$(value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD)"
check "the password of the admins is generated" "26" "${#admin_password}"
check_not_contains "the password of the admins is not the one of the users" "$mock_password" "$admin_password"
check_contains "the password of the admins is shown" "$admin_password" "$output"
check "the nginx configuration is the original one for http" "same" \
  "$(cmp -s "${MCLOUD}/configuration/stf-proxy/nginx.conf" "${REPO}/configuration/stf-proxy/nginx.conf.original" && echo same)"
check "the checksum of the nginx configuration is stored" "$(sha256_of "${MCLOUD}/configuration/stf-proxy/nginx.conf")" \
  "$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256")"
check_contains "the settings are saved" 'ZBR_HOSTNAME="mcloud.example.com"' "$(cat "${MCLOUD}/backup/settings.env")"
check_not_contains "the CURVE keys need no docker" "run|" "$(calls docker)"
keys="$(printf '%064d' 0)"
check "the CURVE keys of the triproxies and of the STF units" "ok" "$(curve_keys)"
server_secret="$(value variables.env STF_ZMQ_CURVE_SERVER_SECRET_KEY)"
password="$(value variables.env RETHINKDB_ENV_AUTHKEY)"
check "the password of RethinkDB is generated" "48" "${#password}"
check "variables.env is readable for its owner only" "-rw-------" "$(mode variables.env)"
check "backup/settings.env is readable for its owner only" "-rw-------" "$(mode backup/settings.env)"
check_contains ".env is readable" "-rw-r" "$(mode .env)"
check "the ports of the device hosts are published on every address" "0.0.0.0" "$(value .env AGENTS_ADDRESS)"
check "the nodes reach the host of STF_URL" "mcloud.example.com" "$(value .env NODES_HOST)"
check "the triproxies and the storage read the nodes from stf-api" "http://stf-api:3000" \
  "$(value variables.env STF_NODES_API_URL)"
check_contains "the start is suggested" "need to be started after setup" "$output"
check_contains "the setup starts with the banner of MCloud" "[ ZEBRUNNER ] MCloud" "$(sed -n 2p <<< "$output")"
check "the phases of the setup" "$(badge SETTINGS) 1/3|$(badge FILES) 2/3|$(badge "NEXT STEPS") 3/3" \
  "$(grep '^  \[ .* --* [0-9]' <<< "$output" | sed -e 's/^  //' -e 's/ -* / /' | paste -sd '|' -)"
check_contains "the written files are reported" "   ok   .env and variables.env are written" "$output"
check_contains "a warning is a callout" $'\n\n  | WARNING\n  | AGENTS_ADDRESS of .env is 0.0.0.0' "$output"
check_not_contains "no WARNING! prefix" "WARNING!" "$output"
check "the lines of the setup fit 80 columns" "" \
  "$(answers http mcloud.example.com 80 "" "" | env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb \
    COLUMNS=80 STUB_DIR="$WORK" /bin/bash "${MCLOUD}/zebrunner.sh" setup 2>&1 | awk 'length($0) > 80')"
check "the Playwright sessions are off by default" "false" "$(value variables.env PLAYWRIGHT_ENABLED)"
grid_secret="$(value variables.env GRID_AUTH_SECRET)"
check "the secret of the grid is generated" "48" "${#grid_secret}"
check "the grid gets STF_TOKEN, PLAYWRIGHT_ENABLED, METRICS_ENABLED, its settings and GRID_AUTH_SECRET of variables.env only" "STF_TOKEN=
PLAYWRIGHT_ENABLED=false
METRICS_ENABLED=false
GRID_NEW_SESSION_WAIT_TIMEOUT=600000
CHECK_APPIUM_STATUS=true
GRID_AUTH_SECRET=${grid_secret}" "$(grep -v '^#' "${MCLOUD}/grid.env")"
check "grid.env is readable for its owner only" "-rw-------" "$(mode grid.env)"
check "stf-proxy gets the secret of the grid" "map \"\" \$grid_auth_secret {
  default \"${grid_secret}\";
}" "$(grep -v '^#' "${MCLOUD}/configuration/stf-proxy/grid-auth.conf")"
check "the secret of stf-proxy is readable for its owner only" "-rw-------" "$(mode configuration/stf-proxy/grid-auth.conf)"

section "setup again"
replace "${MCLOUD}/variables.env" "STF_TOKEN=" "STF_TOKEN=api-token"
replace "${MCLOUD}/variables.env" "PLAYWRIGHT_ENABLED=false" "PLAYWRIGHT_ENABLED=true"
printf '%s\n' "STF_SESSION_TTL_SECONDS=3600" "STF_CUSTOM_KEY=${keys//0/a}" >> "${MCLOUD}/variables.env"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=0.0.0.0" "AGENTS_ADDRESS=10.0.0.5"
replace "${MCLOUD}/.env" "LOG_MAX_SIZE=50m" "LOG_MAX_SIZE=200m"
# the changes by hand of variables.env and .env, also of the variables the setup does not ask
replace "${MCLOUD}/variables.env" "STF_AUTH_MOCK_USE_BASIC_AUTH=true" "STF_AUTH_MOCK_USE_BASIC_AUTH=false"
replace "${MCLOUD}/variables.env" "STF_NODES_API_URL=http://stf-api:3000" "STF_NODES_API_URL=http://stf-api-2:3000"
replace "${MCLOUD}/variables.env" "RETHINKDB_PORT_28015_TCP=tcp://rethinkdb:28015" "RETHINKDB_PORT_28015_TCP=tcp://db.example.com:28015"
replace "${MCLOUD}/variables.env" "STF_ADMIN_NAME=admin" "STF_ADMIN_NAME=ops"
replace "${MCLOUD}/variables.env" "STF_ROOT_GROUP_NAME=MCloud" "STF_ROOT_GROUP_NAME='Mobile Lab'"
replace "${MCLOUD}/.env" "TAG_STF=" "TAG_STF=old-"
printf '%s\n' "COMPOSE_PROJECT_NAME=mcloud-prod" "AGENT_HOSTS=192.0.2.5" >> "${MCLOUD}/.env"
reset_calls
output="$(zbr "$(answers "" "" 8082 "" ops@example.com)" setup)"
check "the setup again calls no docker" "" "$(calls docker)"
check "the password of RethinkDB is kept" "$password" "$(value variables.env RETHINKDB_ENV_AUTHKEY)"
check "the CURVE keys are kept" "$server_secret" "$(value variables.env STF_ZMQ_CURVE_SERVER_SECRET_KEY)"
check "a variable added to variables.env is kept" "3600" "$(value variables.env STF_SESSION_TTL_SECONDS)"
check "another variable added to variables.env is kept" "${keys//0/a}" "$(value variables.env STF_CUSTOM_KEY)"
check "the address of the ports of the device hosts is kept" "10.0.0.5" "$(value .env AGENTS_ADDRESS)"
check "the nodes reach AGENTS_ADDRESS" "10.0.0.5" "$(value .env NODES_HOST)"
check_not_contains "no warning with the LAN address in AGENTS_ADDRESS" "AGENTS_ADDRESS of .env is 0.0.0.0" "$output"
check "the size of the log files is kept" "200m" "$(value .env LOG_MAX_SIZE)"
check "the default number of the log files" "5" "$(value .env LOG_MAX_FILE)"
check "the previous host is the default" "http://mcloud.example.com:8082" "$(value .env STF_URL)"
check "the new port" "8082" "$(value .env STF_PORT)"
check "SECRET is kept" "$secret" "$(value variables.env SECRET)"
check "STF_STORAGE_TOKEN is kept" "$storage_token" "$(value variables.env STF_STORAGE_TOKEN)"
check "STF_TOKEN is kept" "api-token" "$(value variables.env STF_TOKEN)"
check "GRID_AUTH_SECRET is kept" "$grid_secret" "$(value variables.env GRID_AUTH_SECRET)"
check "the Playwright sessions stay on" "true" "$(value variables.env PLAYWRIGHT_ENABLED)"
check "the option of the Playwright sessions is in variables.env once" "1" "$(grep -c '^PLAYWRIGHT_ENABLED=' "${MCLOUD}/variables.env")"
check "the grid gets the kept STF_TOKEN, PLAYWRIGHT_ENABLED and GRID_AUTH_SECRET" "STF_TOKEN=api-token
PLAYWRIGHT_ENABLED=true
METRICS_ENABLED=false
GRID_NEW_SESSION_WAIT_TIMEOUT=600000
CHECK_APPIUM_STATUS=true
GRID_AUTH_SECRET=${grid_secret}" "$(grep -v '^#' "${MCLOUD}/grid.env")"
check "the new admin email" "ops@example.com" "$(value variables.env STF_ADMIN_EMAIL)"
check "the admin name changed in variables.env is kept" "ops" "$(value variables.env STF_ADMIN_NAME)"
check_contains "the admin name of variables.env is the default of the question" \
  "Zebrunner MCloud admin username: ops; email: ops@example.com" "$output"
check "STF_AUTH_MOCK_USE_BASIC_AUTH is kept" "false" "$(value variables.env STF_AUTH_MOCK_USE_BASIC_AUTH)"
check "STF_NODES_API_URL is kept" "http://stf-api-2:3000" "$(value variables.env STF_NODES_API_URL)"
check "RETHINKDB_PORT_28015_TCP is kept" "tcp://db.example.com:28015" "$(value variables.env RETHINKDB_PORT_28015_TCP)"
check "a value with a space is kept in quotes" "'Mobile Lab'" "$(value variables.env STF_ROOT_GROUP_NAME)"
check "COMPOSE_PROJECT_NAME of .env is kept" "mcloud-prod" "$(value .env COMPOSE_PROJECT_NAME)"
check "a variable of an earlier MCloud is not kept in .env" "" "$(value .env AGENT_HOSTS)"
check "the image tags are the ones of .env.original" "$(grep '^TAG_' "${REPO}/.env.original")" "$(grep '^TAG_' "${MCLOUD}/.env")"
check "every variable of .env.original is in .env once" "" \
  "$(sed -n 's/^\([A-Z_]*\)=.*/\1/p' "${MCLOUD}/.env" | sort | uniq -d)"

check "the password of the sign-in is kept" "$mock_password" "$(value variables.env STF_AUTH_MOCK_BASIC_AUTH_PASSWORD)"
check "the password of the admins is kept" "$admin_password" "$(value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD)"

replace "${MCLOUD}/variables.env" "SECRET=${secret}" "SECRET=password"
zbr "$(answers "" "" "" "" "")" setup > /dev/null
secret="$(value variables.env SECRET)"
check "the placeholder SECRET is generated" "48" "${#secret}"
replace "${MCLOUD}/variables.env" "SECRET=${secret}" "SECRET="
zbr "$(answers "" "" "" "" "")" setup > /dev/null
secret="$(value variables.env SECRET)"
check "an empty SECRET is generated" "48" "${#secret}"
check "the added variables are added once" "1" "$(grep -c '^STF_CUSTOM_KEY=' "${MCLOUD}/variables.env")"
check "the values are kept by every setup" "false 'Mobile Lab' ops mcloud-prod" \
  "$(value variables.env STF_AUTH_MOCK_USE_BASIC_AUTH) $(value variables.env STF_ROOT_GROUP_NAME) $(value variables.env STF_ADMIN_NAME) $(value .env COMPOSE_PROJECT_NAME)"
# the defaults again for the next sections
replace "${MCLOUD}/variables.env" "STF_AUTH_MOCK_USE_BASIC_AUTH=false" "STF_AUTH_MOCK_USE_BASIC_AUTH=true"
replace "${MCLOUD}/variables.env" "STF_NODES_API_URL=http://stf-api-2:3000" "STF_NODES_API_URL=http://stf-api:3000"
replace "${MCLOUD}/variables.env" "RETHINKDB_PORT_28015_TCP=tcp://db.example.com:28015" "RETHINKDB_PORT_28015_TCP=tcp://rethinkdb:28015"
replace "${MCLOUD}/variables.env" "STF_ADMIN_NAME=ops" "STF_ADMIN_NAME=admin"
replace "${MCLOUD}/variables.env" "STF_ROOT_GROUP_NAME='Mobile Lab'" "STF_ROOT_GROUP_NAME=MCloud"
sed -i.orig '/^COMPOSE_PROJECT_NAME=/d' "${MCLOUD}/.env"

section "access to the grid"
conf="${MCLOUD}/configuration/stf-proxy/nginx.conf"
check_contains "stf-proxy asks stf-api about the hub" "auth_request /_hub_auth/hub;" "$(cat "$conf")"
check_not_contains "no basic authentication of the grid" "auth_basic" "$(cat "$conf")"
reset_calls
output="$(zbr "" start)"
check "start does not reload an unchanged stf-proxy" "" "$(calls docker | grep '^exec|stf-proxy')"
check_not_contains "start does not refuse the configuration of stf-proxy" "nginx.conf is the one of an earlier MCloud" "$output"
# a changed GRID_AUTH_SECRET reaches the grid and stf-proxy at the next start
set_line "${MCLOUD}/variables.env" "GRID_AUTH_SECRET=${grid_secret//0/1}x"
reset_calls
zbr "" start > /dev/null
check "start gives the grid the changed secret" "GRID_AUTH_SECRET=${grid_secret//0/1}x" "$(grep '^GRID_AUTH_SECRET=' "${MCLOUD}/grid.env")"
check_contains "start gives stf-proxy the changed secret" "default \"${grid_secret//0/1}x\";" \
  "$(cat "${MCLOUD}/configuration/stf-proxy/grid-auth.conf")"
check "start reloads stf-proxy for the changed secret" "exec|stf-proxy|nginx|-s|reload" "$(calls docker | grep '^exec|stf-proxy')"
set_line "${MCLOUD}/variables.env" "GRID_AUTH_SECRET=${grid_secret}"
zbr "" start > /dev/null
# a variables.env of an earlier MCloud has no GRID_AUTH_SECRET: start makes it
sed -i.orig '/^GRID_AUTH_SECRET=/d' "${MCLOUD}/variables.env"
zbr "" start > /dev/null
new_secret="$(value variables.env GRID_AUTH_SECRET)"
check "start makes the missing secret of the grid" "48" "${#new_secret}"
check "start gives the grid the new secret" "GRID_AUTH_SECRET=${new_secret}" "$(grep '^GRID_AUTH_SECRET=' "${MCLOUD}/grid.env")"
set_line "${MCLOUD}/variables.env" "GRID_AUTH_SECRET=${grid_secret}"
# a variables.env of an earlier MCloud has no password of the admins of the mock sign-in: start makes and shows it once
sed -i.orig '/^STF_AUTH_MOCK_ADMIN_BASIC_AUTH_/d' "${MCLOUD}/variables.env"
output="$(zbr "" start)"
made_password="$(value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD)"
check "start makes the missing password of the admins" "24" "${#made_password}"
check "start makes the user of the admins" "mcloud-admin" "$(value variables.env STF_AUTH_MOCK_ADMIN_BASIC_AUTH_USERNAME)"
check_contains "start shows the new password of the admins" "'${made_password}'" "$output"
check_not_contains "start shows the password of the admins once" "SIGN-IN OF THE ADMINS" "$(zbr "" start)"
check "variables.env stays readable for its owner only" "-rw-------" "$(mode variables.env)"
set_line "${MCLOUD}/variables.env" "STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD=${admin_password}"
# the proxies in front of stf-proxy (README.md#a-proxy-in-front-of-stf-proxy): none by default
trusted="${MCLOUD}/configuration/stf-proxy/trusted-proxies.conf"
# shellcheck disable=SC2016 # the variables of nginx
check "stf-proxy trusts no proxy by default" 'geo $realip_remote_addr $trusted_proxy {
  default 0;
}' "$(grep -v '^#' "$trusted")"
check_contains "stf-proxy includes the trusted proxies" "include /etc/nginx/trusted-proxies.conf;" "$(cat "$conf")"
set_line "${MCLOUD}/.env" "TRUSTED_PROXY_ADDRESSES=10.0.0.5,172.18.0.0/16,fd00::/8,bad"
reset_calls
output="$(zbr "" start)"
# shellcheck disable=SC2016 # the variables of nginx
check "start writes the trusted proxies of .env" 'set_real_ip_from 10.0.0.5;
set_real_ip_from 172.18.0.0/16;
set_real_ip_from fd00::/8;
geo $realip_remote_addr $trusted_proxy {
  default 0;
  10.0.0.5 1;
  172.18.0.0/16 1;
  fd00::/8 1;
}' "$(grep -v '^#' "$trusted")"
check_contains "start reports an address that is not one" "'bad' of TRUSTED_PROXY_ADDRESSES of .env is not an address" "$output"
check "start reloads stf-proxy for the changed proxies" "exec|stf-proxy|nginx|-s|reload" "$(calls docker | grep '^exec|stf-proxy')"
set_line "${MCLOUD}/.env" "TRUSTED_PROXY_ADDRESSES="
zbr "" start > /dev/null
check_not_contains "start trusts no proxy without them" "set_real_ip_from" "$(cat "$trusted")"
# a generated configuration of an earlier MCloud passes the X-Forwarded-* headers of the clients on: start writes the new
# one; one changed by hand is reported
cp "$conf" "${WORK}/nginx.conf.trust"
grep -v 'include /etc/nginx/trusted-proxies.conf' "${WORK}/nginx.conf.trust" > "$conf"
sha256_of "$conf" > "${conf}.sha256"
reset_calls
zbr "" start > /dev/null
check "start writes the configuration with the trusted proxies again" "$(cat "${WORK}/nginx.conf.trust")" "$(cat "$conf")"
check "a running stf-proxy reads it again" "exec|stf-proxy|nginx|-s|reload" "$(calls docker | grep '^exec|stf-proxy')"
grep -v 'include /etc/nginx/trusted-proxies.conf' "${WORK}/nginx.conf.trust" > "$conf"
echo "# a change by hand" >> "$conf"
output="$(zbr "" start)"
check_contains "a configuration changed by hand without the trusted proxies is reported" \
  "passes the X-Forwarded-For and X-Forwarded-Proto of the clients on to STF" "$output"
check_contains "a configuration changed by hand is kept" "# a change by hand" "$(cat "$conf")"
cp "${WORK}/nginx.conf.trust" "$conf"
sha256_of "$conf" > "${conf}.sha256"
# a nginx.conf of an earlier MCloud does not send the users to the grid: nothing starts until the setup
cp "$conf" "${WORK}/nginx.conf.new"
grep -v '_hub_auth' "${WORK}/nginx.conf.new" > "$conf"
reset_calls
output="$(zbr "" start)"
check "start fails with the configuration of stf-proxy of an earlier MCloud" "1" "$?"
check_contains "start tells to run the setup" "nginx.conf is the one of an earlier MCloud" "$output"
check "start starts no service with it" "" "$(calls docker | grep '^compose')"
cp "${WORK}/nginx.conf.new" "$conf"
mkdir -p "${MCLOUD}/configuration/stf-proxy/htpasswd"
echo 'user:x' > "${MCLOUD}/configuration/stf-proxy/htpasswd/mcloud.htpasswd"
output="$(zbr "" start)"
check_contains "start warns about the htpasswd file of an earlier MCloud" "mcloud.htpasswd is not used any more" "$output"
check "the grid has the authentication with the new configuration" "GRID_AUTH_SECRET=${grid_secret}" "$(grep '^GRID_AUTH_SECRET=' "${MCLOUD}/grid.env")"
rm -rf "${MCLOUD}/configuration/stf-proxy/htpasswd"
replace "$conf" "frame-ancestors 'self'" "frame-ancestors 'self' https://reporting.example.com"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check_contains "a configuration changed by hand is reported" "the previous one is configuration/stf-proxy/nginx.conf.previous" "$output"
check_contains "a configuration changed by hand is kept aside" "https://reporting.example.com" "$(cat "${conf}.previous")"
check_not_contains "the new configuration is the original one" "https://reporting.example.com" "$(cat "$conf")"
rm -f "${conf}.previous"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check_not_contains "an unchanged configuration is not reported" "nginx.conf.previous" "$output"
check "an unchanged configuration is not kept aside" "no" "$([[ -e "${conf}.previous" ]] && echo yes || echo no)"
# an upgrade: a new nginx.conf.original is not a change by hand
cp "${MCLOUD}/configuration/stf-proxy/nginx.conf.original" "${WORK}/nginx.conf.original"
printf '# a comment of a new release\n' >> "${MCLOUD}/configuration/stf-proxy/nginx.conf.original"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check_not_contains "a new nginx.conf.original is not reported" "nginx.conf.previous" "$output"
check "a new nginx.conf.original keeps no nginx.conf.previous" "no" "$([[ -e "${conf}.previous" ]] && echo yes || echo no)"
check_contains "the configuration of the new nginx.conf.original is written" "# a comment of a new release" "$(cat "$conf")"
cp "${WORK}/nginx.conf.original" "${MCLOUD}/configuration/stf-proxy/nginx.conf.original"
zbr "$(answers "" "" "" "" "")" setup > /dev/null
# the first setup after the upgrade from a release without the checksum: the configuration the setup writes for http or
# https is not a change by hand, another one is (the one of an earlier nginx.conf.original too)
rm -f "${conf}.sha256"
sed -e 's/listen 80/listen 80 ssl/' -e 's/#    ssl_/    ssl_/' "${MCLOUD}/configuration/stf-proxy/nginx.conf.original" > "$conf"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check_not_contains "without the checksum the configuration of the other protocol is not reported" "nginx.conf.previous" "$output"
check "without the checksum the configuration of the other protocol is not kept aside" "no" \
  "$([[ -e "${conf}.previous" ]] && echo yes || echo no)"
check "the setup without the checksum stores it" "$(sha256_of "$conf")" "$(cat "${conf}.sha256")"
rm -f "${conf}.sha256"
grep -v 'frame-ancestors' "${MCLOUD}/configuration/stf-proxy/nginx.conf.original" > "$conf"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check_contains "without the checksum another configuration is reported" "the previous one is configuration/stf-proxy/nginx.conf.previous" \
  "$output"
check_not_contains "without the checksum another configuration is kept aside" "frame-ancestors" "$(cat "${conf}.previous")"
rm -f "${conf}.previous"

section "metrics"
metrics="${MCLOUD}/configuration/stf-proxy/metrics.conf"
# shellcheck disable=SC2016 # the variables of nginx
check "the metrics are off by default: the paths answer 404" 'map "" $metrics_enabled {
  default 0;
}
map "" $metrics_token {
  default "";
}
map "" $metrics_stf_authorization {
  default "";
}' "$(grep -v '^#' "$metrics")"
check "no metrics token without the metrics" "" "$(value variables.env METRICS_TOKEN)"
check "the configuration of the metrics is readable for its owner only" "-rw-------" "$(mode configuration/stf-proxy/metrics.conf)"
check_contains "stf-proxy includes the metrics" "include /etc/nginx/metrics.conf;" "$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf")"
set_line "${MCLOUD}/variables.env" "METRICS_ENABLED=true"
reset_calls
zbr "" start > /dev/null
metrics_token="$(value variables.env METRICS_TOKEN)"
check "start makes the metrics token" "48" "${#metrics_token}"
check "stf-proxy gets the metrics token and the access token of the admin for STF" "map \"\" \$metrics_enabled {
  default 1;
}
map \"\" \$metrics_token {
  default \"${metrics_token}\";
}
map \"\" \$metrics_stf_authorization {
  default \"Bearer $(value variables.env STF_TOKEN)\";
}" "$(grep -v '^#' "$metrics")"
check "the grid gets the metrics on" "METRICS_ENABLED=true" "$(grep '^METRICS_ENABLED=' "${MCLOUD}/grid.env")"
check "start reloads stf-proxy for the metrics" "exec|stf-proxy|nginx|-s|reload" "$(calls docker | grep '^exec|stf-proxy')"
reset_calls
zbr "" start > /dev/null
check "start keeps the metrics token" "$metrics_token" "$(value variables.env METRICS_TOKEN)"
check "start does not reload stf-proxy for unchanged metrics" "" "$(calls docker | grep '^exec|stf-proxy')"
# a token nginx would not read as one word (it would be a part of the configuration of stf-proxy) is refused
set_line "${MCLOUD}/variables.env" 'METRICS_TOKEN=0123456789abcdef0123456789abcdef"; }'
check_contains "a metrics token of other characters is refused" "METRICS_TOKEN of variables.env has 35 characters or others" \
  "$(zbr "" start)"
check_not_contains "it does not reach stf-proxy" '"; }' "$(cat "$metrics")"
set_line "${MCLOUD}/variables.env" "METRICS_TOKEN=${metrics_token}"
# a generated configuration of an earlier MCloud has no include of the metrics: start writes the new one
conf="${MCLOUD}/configuration/stf-proxy/nginx.conf"
cp "$conf" "${WORK}/nginx.conf.metrics"
grep -v 'include /etc/nginx/metrics.conf' "${WORK}/nginx.conf.metrics" > "$conf"
sha256_of "$conf" > "${conf}.sha256"
zbr "" start > /dev/null
check "start writes the configuration with the metrics again" "$(cat "${WORK}/nginx.conf.metrics")" "$(cat "$conf")"
grep -v 'include /etc/nginx/metrics.conf' "${WORK}/nginx.conf.metrics" > "$conf"
echo "# a change by hand" >> "$conf"
check_contains "a configuration changed by hand without the metrics is reported with the metrics on" \
  "has no include of metrics.conf: the metrics of the farm are not served" "$(zbr "" start)"
cp "${WORK}/nginx.conf.metrics" "$conf"
sha256_of "$conf" > "${conf}.sha256"
set_line "${MCLOUD}/variables.env" "METRICS_ENABLED=yes"
check_contains "an invalid METRICS_ENABLED is reported" "METRICS_ENABLED of variables.env is 'yes': true or false, the metrics stay off" \
  "$(zbr "" start)"
check_contains "an invalid METRICS_ENABLED keeps the metrics off" "default 0;" "$(sed -n '/metrics_enabled/,/}/p' "$metrics")"
set_line "${MCLOUD}/variables.env" "METRICS_ENABLED=false"
zbr "" start > /dev/null
check_not_contains "the metrics off: stf-proxy has no token" "$metrics_token" "$(cat "$metrics")"
check "the metrics off keep the metrics token for the next time" "$metrics_token" "$(value variables.env METRICS_TOKEN)"

section "setup without the secrets"
for name in RETHINKDB_ENV_AUTHKEY STF_ZMQ_CURVE_SERVER_SECRET_KEY STF_ZMQ_CURVE_SERVER_PUBLIC_KEY STF_ZMQ_CURVE_SECRET_KEY; do
  sed -i.orig "/^${name}=/d" "${MCLOUD}/variables.env"
done
output="$(zbr "$(answers "" "" "" "" "")" setup)"
authkey="$(value variables.env RETHINKDB_ENV_AUTHKEY)"
check "the missing password of RethinkDB is generated" "48" "${#authkey}"
check "the missing CURVE keys are made" "ok" "$(curve_keys)"

section "setup questions"
SSL="${MCLOUD}/configuration/stf-proxy/ssl"
output="$(zbr "\n\n\nn\nhttps\n\n\ny\n\n\ny\nmock\ny\nn\nn\n" setup)"
check "https without a certificate goes on" "0" "$?"
check_contains "the missing certificate is reported" \
  "missing: configuration/stf-proxy/ssl/ssl.crt and configuration/stf-proxy/ssl/ssl.key. The setup goes on, but stf-proxy does not start without it" \
  "$output"
check_contains "the certificate is asked for" "put the certificate (PEM) into configuration/stf-proxy/ssl/ssl.crt" "$output"
check "the settings are written without a certificate" "https://mcloud.example.com:8082" "$(value .env STF_URL)"
check_contains "https listens with ssl without a certificate too" "listen 80 ssl;" \
  "$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf")"
reset_calls
output="$(zbr "" start)"
check "start without the certificate of https fails" "1" "$?"
check_contains "start reports the missing certificate" \
  "The services are not started: stf-proxy serves https and needs its certificate, missing: configuration/stf-proxy/ssl/ssl.crt and configuration/stf-proxy/ssl/ssl.key." \
  "$output"
check "start without the certificate starts nothing" "" "$(calls docker | grep '^compose')"
certificate "$SSL" mcloud.example.com
rm -f "${SSL}/ssl.key"
check_contains "start names the missing key only" "missing: configuration/stf-proxy/ssl/ssl.key." "$(zbr "" start)"
certificate "$SSL" mcloud.example.com
cp "${SSL}/ssl.crt" "${WORK}/ssl.crt"
output="$(zbr "\n\n\nn\nhttps\n\n\ny\n\n\ny\nmock\ny\nn\nn\n" setup)"
check "a declined address is asked again" "https://mcloud.example.com:8082" "$(value .env STF_URL)"
check_not_contains "a certificate is not reported" "missing:" "$output"
# the STF units and the MDM trust the self-signed certificate (README.md#https, tests/trust_test.sh)
ca_file="$(value .env STF_URL_CA_FILE)"
check "the setup gives the containers the CA of a self-signed certificate" "yes" \
  "$([[ "$ca_file" =~ ^/etc/mcloud/ca/ca-[0-9a-f]{12}\.pem$ ]] && echo yes)"
check "the CA of a self-signed certificate is the certificate" "same" \
  "$(cmp -s "${SSL}/ssl.crt" "${MCLOUD}/configuration/ca/${ca_file##*/}" && echo same)"
check_contains "the setup reports the CA of a self-signed certificate" "The STF units and the MDM trust the self-signed certificate of STF_URL" "$output"
cp "${SSL}/ssl.key" "${WORK}/ssl.key"
certificate "${WORK}/renewed" mcloud.example.com
cp "${WORK}/renewed/ssl.crt" "${WORK}/renewed/ssl.key" "${SSL}/"
zbr "" start > /dev/null
check "start gives the containers the CA of a new certificate" "same" \
  "$(cmp -s "${SSL}/ssl.crt" "${MCLOUD}/configuration/ca/$(value .env STF_URL_CA_FILE | sed 's|.*/||')" && echo same)"
check "start removes the CA of the earlier certificate" "1" "$(find "${MCLOUD}/configuration/ca" -name 'ca-*.pem' | grep -c .)"
cp "${WORK}/ssl.crt" "${WORK}/ssl.key" "${SSL}/"
check "the key of the certificate is readable for its owner only" "-rw-------" "$(mode configuration/stf-proxy/ssl/ssl.key)"
check_contains "https listens with ssl" "listen 80 ssl;" "$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf")"
check_contains "the ssl settings are uncommented" $'\n    ssl_certificate /etc/nginx/ssl/ssl.crt;' \
  "$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf")"
check "the certificate of the user is kept" "same" "$(cmp -s "${SSL}/ssl.crt" "${WORK}/ssl.crt" && echo same)"
certificate "${WORK}/other" other.example.com
cp "${WORK}/other/ssl.key" "${SSL}/ssl.key"
reset_calls
output="$(zbr "" start)"
check "start with a key of another certificate fails" "1" "$?"
check_contains "start reports the key of another certificate" \
  "The services are not started: configuration/stf-proxy/ssl/ssl.key is not the key of configuration/stf-proxy/ssl/ssl.crt" "$output"
check "start with a key of another certificate starts nothing" "" "$(calls docker | grep '^compose')"
cp "${MCLOUD}/.env" "${WORK}/env.saved"
output="$(zbr "$(answers "" keep.example.com "" "" "")" setup)"
check "a key of another certificate fails" "1" "$?"
check_contains "a key of another certificate is reported" "is not the key of" "$output"
check_contains "the fix of the key is explained" "put the key of that certificate there, then run ./zebrunner.sh setup again" "$output"
check_contains "the kept answers are reported" "nothing but your answers is written" "$output"
check "nothing but the answers is written for a key of another certificate" "same" \
  "$(cmp -s "${MCLOUD}/.env" "${WORK}/env.saved" && echo same)"
check_contains "the answers are kept for the next setup" 'ZBR_HOSTNAME="keep.example.com"' \
  "$(cat "${MCLOUD}/backup/settings.env")"
check "the kept answers are readable for their owner only" "-rw-------" "$(mode backup/settings.env)"
cp "${REPO}/tests/fixtures/shared-ssl.crt" "${SSL}/ssl.crt"
output="$(zbr "$(answers "" mcloud.example.com "" "" "")" setup)"
check "the shared self-signed certificate fails" "1" "$?"
check_contains "the shared self-signed certificate is reported" "its private key is public" "$output"
rm -f "${SSL}/ssl.crt" "${SSL}/ssl.key"
zbr "$(answers http "" "" "" "")" setup > /dev/null
check "http needs no certificate" "http://mcloud.example.com:8082" "$(value .env STF_URL)"
check "http needs no CA" ":" "$(value .env STF_URL_CA_FILE):$(find "${MCLOUD}/configuration/ca" -name 'ca-*.pem')"
# invalid answers are asked again: a protocol, a host with a port and a host with the protocol, a port of letters and
# one too big; the end of the input with an invalid value fails
output="$(zbr "ftp\nhttp\nmcloud.example.com:80\nhttp://mcloud.example.com\nmcloud.example.com\nabc\n70000\n8080\ny\n\n\ny\nmock\ny\nn\nn\n" setup)"
check "invalid answers are asked again" "http://mcloud.example.com:8080" "$(value .env STF_URL)"
check_contains "an invalid protocol is explained" "Please answer http or https." "$output"
check_contains "an invalid host is explained" "A host name or an IP address only" "$output"
check_contains "an invalid port is explained" "A port number from 1 to 65535." "$output"
check "the port is written" "8080" "$(value .env STF_PORT)"
zbr "$(answers "" "" 8082 "" "")" setup > /dev/null
# an invalid host of the previous setup (or none, when ifconfig.me does not answer) and no more input
cp "${MCLOUD}/backup/settings.env" "${WORK}/settings.saved"
echo 'declare -x ZBR_HOSTNAME="bad host"' >> "${MCLOUD}/backup/settings.env"
output="$(zbr "\n" setup)"
check "the end of the input with an invalid value fails" "1" "$?"
check_contains "the invalid host is reported" "A host name or an IP address only" "$output"
# the first setup offers ZBR_HOSTNAME of the environment instead of the address of ifconfig.me (README.md#run)
rm -f "${MCLOUD}/backup/settings.env"
zbr_env=(ZBR_HOSTNAME=env.example.com)
zbr "$(answers "" "" "" "" "")" setup > /dev/null
zbr_env=()
check "the first setup offers ZBR_HOSTNAME of the environment" "https://env.example.com:443" "$(value .env STF_URL)"
mv "${WORK}/settings.saved" "${MCLOUD}/backup/settings.env"
zbr "$(answers "" "" 8082 "" "")" setup > /dev/null

section "the host of the nodes"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=10.0.0.5" "AGENTS_ADDRESS=10.0.0.6"
zbr "" start > /dev/null
check "start writes NODES_HOST of a new AGENTS_ADDRESS" "10.0.0.6" "$(value .env NODES_HOST)"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=10.0.0.6" "AGENTS_ADDRESS=0.0.0.0"
sed -i.orig '/^NODES_HOST=/d' "${MCLOUD}/.env"
output="$(zbr "" start)"
check "start adds a missing NODES_HOST" "mcloud.example.com" "$(value .env NODES_HOST)"
check_contains "start reports AGENTS_ADDRESS 0.0.0.0 with a hint for the nodes on the server" \
  "set AGENTS_ADDRESS to the LAN address of the server and run ./zebrunner.sh restart (README.md#devices-on-the-mcloud-server)" \
  "$output"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=0.0.0.0" "AGENTS_ADDRESS=10.0.0.5"
output="$(zbr "" start)"
check_not_contains "start does not report a LAN address in AGENTS_ADDRESS" "AGENTS_ADDRESS" "$output"
if docker compose version > /dev/null 2>&1; then
  check "stf-api gives the nodes the ZeroMQ endpoints at NODES_HOST" \
    "--nodes-connect-sub tcp://10.0.0.5:7250 --nodes-connect-push tcp://10.0.0.5:7270 --nodes-connect-app-dealer tcp://10.0.0.5:7160 --nodes-connect-dev-dealer tcp://10.0.0.5:7260" \
    "$(cd "$MCLOUD" && docker compose config --format json 2> /dev/null |
      python3 -c 'import json, sys; c = json.load(sys.stdin)["services"]["stf-api"]["command"]; print(" ".join(c[c.index("--nodes-connect-sub"):]))')"
  check "the triproxies, the storage and stf-api get STF_NODES_API_URL" "http://stf-api:3000 http://stf-api:3000 http://stf-api:3000 http://stf-api:3000" \
    "$(cd "$MCLOUD" && docker compose config --format json 2> /dev/null | python3 -c 'import json, sys
s = json.load(sys.stdin)["services"]
print(" ".join(s[n]["environment"]["STF_NODES_API_URL"] for n in ("stf-triproxy-app", "stf-triproxy-dev", "stf-storage-temp", "stf-api")))')"
fi
if docker compose version > /dev/null 2>&1; then
  check "stf-api gets no AGENT_HOSTS" "" "$(cd "$MCLOUD" && docker compose config 2> /dev/null | grep AGENT_HOSTS)"
fi

section "pull of the images"
# pulls: the images docker pull got, one line each
pulls() {
  calls docker | sed -n 's/^pull|-q|//p'
}
# sleep: at once, the calls logged (the stub body is expanded when the stub runs)
# shellcheck disable=SC2016
stub sleep '(IFS="|"; echo "sleep|$*") >> "${STUB_DIR}/calls.log"'
printf '%s\n' registry.example/a:1 registry.example/b:1 registry.example/c:1 registry.example/a:1 > "${WORK}/images"
echo registry.example/b:1 > "${WORK}/local"
printf 'x\nx\n' > "${WORK}/rate-limited"
reset_calls
output="$(zbr "" start)"
check "start pulls the missing images one at a time, a pull refused for the rate again" \
  "registry.example/a:1 registry.example/a:1 registry.example/a:1 registry.example/c:1" "$(pulls | paste -s -d ' ' -)"
check_contains "the rate of the registry is told" "The registry limits the rate of the pulls: registry.example/a:1 again in 15 s (1/4)" \
  "$(tr '\n' ' ' <<< "$output" | tr -s ' ')"
check "the pulls go before compose up" "up" "$(calls docker | grep -e '^pull|' -e '|up|' | tail -1 | grep -o up)"
printf 'x\nx\nx\nx\nx\n' > "${WORK}/rate-limited"
reset_calls
zbr "" start > /dev/null
check "a pull refused for the rate is tried 4 times, then compose up" "4 up" \
  "$(pulls | grep -c 'registry.example/a:1') $(calls docker | grep -o '|up|' | tr -d '|')"
# 3 refusals of a:1 before its last try, the fifth one for c:1
check "15 s between the pulls refused for the rate" "15 15 15 15" "$(calls sleep | paste -s -d ' ' -)"
rm -f "${WORK}/rate-limited"
echo registry.example/c:1 > "${WORK}/missing"
reset_calls
zbr "" start > /dev/null
check "another failure of a pull is not tried again" "1" "$(pulls | grep -c 'registry.example/c:1')"
rm -f "${WORK}/images" "${WORK}/local" "${WORK}/missing" "${WORK}/bin/sleep"

section "adb relay"
# relay_setting <name> <value>: a setting of the auto mode of adb-relay in .env
relay_setting() {
  sed -i.orig "s|^$1=.*|$1=$2|" "${MCLOUD}/.env"
}
check "the auto mode is off by default" "false:300:" \
  "$(sed -n 's/^ADB_RELAY=//p' "${REPO}/.env.original"):$(value .env ADB_RELAY_SYNC_SECONDS):$(value .env ADB_RELAY_PORTS)"
reset_calls
zbr "" start > /dev/null
check "start without ADB_RELAY starts no adb-relay" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
relay_setting ADB_RELAY true
check_contains "ADB_RELAY=true without ADB_RELAY_PORTS is reported" \
  "ADB_RELAY_PORTS of .env is empty: adb-relay relays no device of STF." "$(zbr "" start)"
relay_setting ADB_RELAY_PORTS 7400-7499
reset_calls
output="$(zbr "" start)"
check "ADB_RELAY=true starts adb-relay" "network|inspect|infra
compose|--profile|adb-relay|up|-d" "$(docker_calls)"
token_file="${MCLOUD}/configuration/adb-relay/stf-token"
check "the auto mode gets STF_TOKEN of variables.env only" "api-token" "$(cat "$token_file")"
check "the token file is readable for its owner only" "-rw-------" "$(mode configuration/adb-relay/stf-token)"
token_inode="$(inode configuration/adb-relay/stf-token)"
replace "${MCLOUD}/variables.env" "STF_TOKEN=api-token" "STF_TOKEN='new-token'"
chmod 644 "$token_file"
zbr "" start > /dev/null
check "start writes a new STF_TOKEN without the quotes" "new-token" "$(cat "$token_file")"
check "the token file is written in place" "$token_inode" "$(inode configuration/adb-relay/stf-token)"
check "start makes the token file readable for its owner only again" "-rw-------" "$(mode configuration/adb-relay/stf-token)"
replace "${MCLOUD}/variables.env" "STF_TOKEN='new-token'" "STF_TOKEN=api-token"
rm -f "$token_file"
zbr "" restart > /dev/null
check "restart writes a missing token file for its owner only" "api-token:-rw-------" \
  "$(cat "$token_file"):$(mode configuration/adb-relay/stf-token)"
check_not_contains "no warning of the auto mode with its settings" "adb-relay" "$output"
relay_setting ADB_RELAY_PORTS 7400-7799
relay_setting ADB_RELAY_SYNC_SECONDS 10
zbr "$(answers "" "" "" "" "")" setup > /dev/null
check "the setup keeps the settings of the auto mode" "true:7400-7799:10" \
  "$(value .env ADB_RELAY):$(value .env ADB_RELAY_PORTS):$(value .env ADB_RELAY_SYNC_SECONDS)"
for value in 7400 80-90 7799-7400 x; do
  relay_setting ADB_RELAY_PORTS "$value"
  check_contains "ADB_RELAY_PORTS '${value}' is reported" \
    "ADB_RELAY_PORTS of .env '${value}' is not <first>-<last> of the ports 1024-65535: adb-relay relays no device of STF." \
    "$(zbr "" start)"
done
relay_setting ADB_RELAY_PORTS ""
for value in 0.0.0.0 192.0.2.256 relay.example.com 192.0.2.10/24; do
  relay_setting ADB_RELAY_ADDRESSES "192.0.2.10,${value}"
  check_contains "ADB_RELAY_ADDRESSES '192.0.2.10,${value}' is reported" \
    "ADB_RELAY_ADDRESSES of .env '192.0.2.10,${value}' is not a list of IPv4 addresses of this server" "$(zbr "" start)"
done
relay_setting ADB_RELAY_ADDRESSES "192.0.2.10, 198.51.100.10"
check_not_contains "valid ADB_RELAY_ADDRESSES are not reported" "ADB_RELAY_ADDRESSES" "$(zbr "" start)"
relay_setting ADB_RELAY_ADDRESSES ""
relay_setting ADB_RELAY_SYNC_SECONDS 0
check_contains "an invalid ADB_RELAY_SYNC_SECONDS is reported" \
  "ADB_RELAY_SYNC_SECONDS of .env '0' is not a number of seconds: adb-relay reads the devices every 300 seconds." "$(zbr "" start)"
relay_setting ADB_RELAY_SYNC_SECONDS 30
relay_setting ADB_RELAY_PROXY_PROTOCOL false
check_contains "ADB_RELAY_PROXY_PROTOCOL=false is reported" \
  "ADB_RELAY_PROXY_PROTOCOL of .env is false: the nodes see adb-relay instead of the users" "$(zbr "" start)"
relay_setting ADB_RELAY_PROXY_PROTOCOL maybe
check_contains "an invalid ADB_RELAY_PROXY_PROTOCOL is reported" \
  "ADB_RELAY_PROXY_PROTOCOL of .env 'maybe' is not true or false: adb-relay sends the PROXY protocol header." "$(zbr "" start)"
relay_setting ADB_RELAY_PROXY_PROTOCOL true
check_not_contains "no warning with ADB_RELAY_PROXY_PROTOCOL=true" "ADB_RELAY_PROXY_PROTOCOL" "$(zbr "" start)"
relay_setting ADB_RELAY_CLIENT_CONNECTIONS 0
check_contains "no limit of the connections of a client is reported" \
  "ADB_RELAY_CLIENT_CONNECTIONS of .env is 0: one client address may take every connection of adb-relay" "$(zbr "" start)"
for value in -1 many 100000 010; do
  relay_setting ADB_RELAY_CLIENT_CONNECTIONS "$value"
  check_contains "ADB_RELAY_CLIENT_CONNECTIONS '${value}' is reported" \
    "ADB_RELAY_CLIENT_CONNECTIONS of .env '${value}' is not a number of connections (0-99999): adb-relay takes 64" "$(zbr "" start)"
done
relay_setting ADB_RELAY_CLIENT_CONNECTIONS 8
check_not_contains "no warning with a limit of the connections of a client" "ADB_RELAY_CLIENT_CONNECTIONS" "$(zbr "" start)"
zbr "$(answers "" "" "" "" "")" setup > /dev/null
check "the setup keeps the limit of the connections of a client" "8" "$(value .env ADB_RELAY_CLIENT_CONNECTIONS)"
replace "${MCLOUD}/variables.env" "STF_TOKEN=api-token" "STF_TOKEN="
output="$(zbr "" start)"
replace "${MCLOUD}/variables.env" "STF_TOKEN=" "STF_TOKEN=api-token"
check_contains "the auto mode without STF_TOKEN is reported" \
  "STF_TOKEN of variables.env is empty: adb-relay (ADB_RELAY=true) relays no device of STF." "$output"
relay_setting ADB_RELAY yes
reset_calls
output="$(zbr "" start)"
check_contains "an invalid ADB_RELAY is reported" "ADB_RELAY of .env is 'yes', not true or false: the auto mode of adb-relay is off." "$output"
check "an invalid ADB_RELAY starts no adb-relay" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
relay_setting ADB_RELAY false
reset_calls
zbr "" start > /dev/null
check "ADB_RELAY=false starts no adb-relay" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
check "ADB_RELAY=false empties the token file" "" "$(cat "$token_file")"
if docker compose version > /dev/null 2>&1; then
  relay_setting ADB_RELAY true
  relay_setting ADB_RELAY_PORTS 7400-7799
  relay_setting ADB_RELAY_ADDRESSES 192.0.2.10
  check "docker compose passes the settings of the auto mode to adb-relay" "ADB_RELAY: \"true\"
ADB_RELAY_ADDRESSES: 192.0.2.10
ADB_RELAY_CLIENT_CONNECTIONS: \"8\"
ADB_RELAY_PORTS: 7400-7799
ADB_RELAY_PROXY_PROTOCOL: \"true\"
ADB_RELAY_SYNC_SECONDS: \"30\"" \
    "$(cd "$MCLOUD" && docker compose --profile adb-relay config 2> /dev/null |
      sed -n '/^  adb-relay:/,/^  [a-z]/p' | grep -E '^      ADB_RELAY' | sed 's/^ *//')"
  relay_setting ADB_RELAY false
  relay_setting ADB_RELAY_PORTS ""
  relay_setting ADB_RELAY_ADDRESSES ""
else
  skip_check "docker compose passes the settings of the auto mode to adb-relay" "requires docker compose"
fi

section "sign-in"
# the answers: the sign-in, its settings with a secret, a scope, a domain of the users, no start; the secret is literal
# shellcheck disable=SC2016
output="$(zbr "$(printf '%s\n' "" "" "" y "" "" y oauth2 https://idp.example.com/authorize https://idp.example.com/token \
  https://idp.example.com/userinfo mcloud-client "it's" 'a$b&c d' "" example.com n n)" setup)"
check "the OAuth2 sign-in" "auth-oauth2:auth/oauth/" "$(value .env AUTH_SYSTEM):$(value .env AUTH_URL)"
check_contains "the callback URL is shown" "redirects to http://mcloud.example.com:8082/auth/oauth/callback" "$output"
check_contains "a quote is asked again" "Quotes and backslashes are not supported." "$output"
check "the authorization URL" "'https://idp.example.com/authorize'" "$(value variables.env OAUTH_AUTHORIZATION_URL)"
check "the client secret is kept as typed" "'a\$b&c d'" "$(value variables.env OAUTH_CLIENT_SECRET)"
# shellcheck disable=SC2016
check_not_contains "the client secret is not shown" 'a$b&c d' "$output"
check "the scope of OpenID Connect by default" "'openid email'" "$(value variables.env OAUTH_SCOPE)"
check "the domain of the users" "'example.com'" "$(value variables.env OAUTH_DOMAIN)"
check "the callback URL" "'http://mcloud.example.com:8082/auth/oauth/callback'" "$(value variables.env OAUTH_CALLBACK_URL)"
output="$(zbr "$(printf '%s\n' "" "" "" y "" "" y "" "" "" "" "" "" "" "" n n)" setup)"
check "the OAuth2 sign-in is the default of the next setup" "auth-oauth2" "$(value .env AUTH_SYSTEM)"
check "the client secret is kept by the next setup" "'a\$b&c d'" "$(value variables.env OAUTH_CLIENT_SECRET)"
check "the domain is kept by the next setup" "'example.com'" "$(value variables.env OAUTH_DOMAIN)"
check_not_contains "a domain of the users is no warning" "No email domain of the users" "$output"
check "a profile without email_verified is refused by default" "false" \
  "$(value variables.env OAUTH_ALLOW_MISSING_EMAIL_VERIFIED)"
sed -i.orig "s|^OAUTH_DOMAIN=.*|OAUTH_DOMAIN=''|" "${MCLOUD}/variables.env"
output="$(zbr "$(printf '%s\n' "" "" "" y "" "" y "" "" "" "" "" "" "" "" n n)" setup)"
check_contains "an empty domain of the users is a warning" \
  "No email domain of the users: every account of the provider with a verified email signs in" "$output"
sed -i.orig "s|^OAUTH_DOMAIN=.*|OAUTH_DOMAIN='example.com'|" "${MCLOUD}/variables.env"
if docker compose version > /dev/null 2>&1; then
  # shellcheck disable=SC2016
  check_contains "docker compose reads the quoted values" 'OAUTH_CLIENT_SECRET: a$$b&c d' \
    "$(cd "$MCLOUD" && docker compose config 2> /dev/null | grep OAUTH_CLIENT_SECRET | sed 's/^ *//')"
else
  skip_check "docker compose reads the quoted values" "requires docker compose"
fi
zbr "$(printf '%s\n' "" "" "" y "" "" y ldap ldap://ldap.example.com:389 "" "ou=people,dc=example,dc=com" "" n n)" \
  setup > /dev/null
check "the LDAP sign-in" "auth-ldap:auth/ldap/" "$(value .env AUTH_SYSTEM):$(value .env AUTH_URL)"
check "the LDAP URL" "'ldap://ldap.example.com:389'" "$(value variables.env LDAP_URL)"
check "the attribute of the user name by default" "'uid'" "$(value variables.env LDAP_SEARCH_FIELD)"
output="$(zbr "$(printf '%s\n' "" "" "" y "" "" y oracle mock y n n)" setup)"
check_contains "an unknown sign-in is asked again" "Please answer mock, oauth2 or ldap." "$output"
# the end of the input at a question without a valid answer ends the setup, it is not asked again forever
if [[ -n "$TIMEOUT" ]]; then
  cp "${MCLOUD}/variables.env" "${WORK}/variables.before"
  sed -i.orig "s|^OAUTH_AUTHORIZATION_URL=.*|OAUTH_AUTHORIZATION_URL=''|" "${MCLOUD}/variables.env"
  cp "${MCLOUD}/variables.env" "${WORK}/variables.saved"
  output="$(zbr_end "$(printf '%s\n' "" "" "" y "" "" y oauth2)" setup)"
  check_contains "the end of the input without a value fails" "exit 1" "$output"
  check_contains "the end of the input is explained" \
    "The input ended at the question 'Authorization URL': A value is needed." "$output"
  check "the question is not asked again" "1" "$(grep -c 'A value is needed' <<< "$output")"
  output="$(zbr_end "$(printf '%s\n' "" "" "" y "" "" y ldap ldap://ldap.example.com:389 "cn=admin")" setup)"
  check_contains "the end of the input without a secret fails" "exit 1" "$output"
  check_contains "the end of the input at a secret is explained" \
    "The input ended at the question 'Bind password': A value is needed." "$output"
  cp "${MCLOUD}/backup/settings.env" "${WORK}/settings.saved"
  echo 'declare -x ZBR_MCLOUD_SIGN_IN="zebrunner"' >> "${MCLOUD}/backup/settings.env"
  output="$(zbr_end "$(printf '%s\n' "" "" "" y "" "" y)" setup)"
  check_contains "the end of the input with an invalid sign-in fails" "exit 1" "$output"
  check_contains "the end of the input at the sign-in is explained" \
    "The input ended at the question 'Sign-in of STF': Please answer mock, oauth2 or ldap." "$output"
  mv "${WORK}/settings.saved" "${MCLOUD}/backup/settings.env"
  check "the setup that ended wrote no variables.env" "same" \
    "$(cmp -s "${MCLOUD}/variables.env" "${WORK}/variables.saved" && echo same)"
  mv "${WORK}/variables.before" "${MCLOUD}/variables.env"
else
  skip_check "the end of the input at a question without a valid answer" "requires timeout"
fi
check "the mock sign-in again" "auth-mock" "$(value .env AUTH_SYSTEM)"

section "a public address"
for file in .env variables.env backup/settings.env; do
  cp "${MCLOUD}/${file}" "${WORK}/public.${file##*/}"
done
output="$(zbr "" start)"
check_contains "start warns about the mock sign-in at a public address" \
  "The mock sign-in is on at a public address: whoever has the password of the users signs in as any user" "$output"
# a new setup at a public address: oauth2 is the default sign-in; no wireguard module (macOS): the tunnel is off by default
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
stub uname 'echo Darwin'
output="$(zbr "$(printf '%s\n' http mcloud.example.com 8082 y "" "" y "" https://idp.example.com/authorize \
  https://idp.example.com/token https://idp.example.com/userinfo mcloud-client secret "" example.com "" n)" setup)"
check "oauth2 is the default sign-in of a new setup at a public address" "auth-oauth2" "$(value .env AUTH_SYSTEM)"
check_contains "the WireGuard tunnel is asked at a public address" "The WireGuard tunnel of the nodes encrypts every flow" "$output"
check "the tunnel is off by default without the wireguard module" "false" "$(value .env NODES_WIREGUARD)"
# the mock sign-in at a public address is confirmed, a declined one asks the sign-in again
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
output="$(zbr "$(printf '%s\n' http mcloud.example.com 8082 y "" "" y mock n ldap ldap://ldap.example.com:389 "" \
  "ou=people,dc=example,dc=com" "" n n)" setup)"
check_contains "the mock sign-in at a public address is explained" \
  "The mock sign-in at the public address http://mcloud.example.com:8082: whoever has the shared password" "$output"
check "a declined mock sign-in asks the sign-in again" "auth-ldap" "$(value .env AUTH_SYSTEM)"
if [[ -n "$TIMEOUT" ]]; then
  output="$(zbr_end "$(printf '%s\n' http mcloud.example.com 8082 y "" "" y mock)" setup)"
  check_contains "the end of the input at the confirmation of the mock sign-in fails" "exit 1" "$output"
  check_contains "the end of the input at the confirmation of the mock sign-in is explained" \
    "The input ended at the question 'The mock sign-in at a public address anyway?'" "$output"
else
  skip_check "the end of the input at the confirmation of the mock sign-in" "requires timeout"
fi
# a private address: the mock sign-in by default without a question, no question of the tunnel, no warning of start
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
output="$(zbr "$(printf '%s\n' http localhost 8082 y "" "" y "" n)" setup)"
check "the mock sign-in by default at a private address" "auth-mock" "$(value .env AUTH_SYSTEM)"
check_not_contains "the mock sign-in at a private address is not confirmed" "The mock sign-in at the public address" "$output"
check_not_contains "no question of the tunnel at a private address" "The WireGuard tunnel of the nodes encrypts" "$output"
check_not_contains "start does not warn about the mock sign-in at a private address" "The mock sign-in is on at a public address" \
  "$(zbr "" start)"
# a new setup at a public address with the wireguard module: the tunnel is on by default, with its key
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
stub uname 'echo Linux'
stub modinfo 'exit 0'
zbr "$(printf '%s\n' http mcloud.example.com 8082 y "" "" y mock y "" n)" setup > /dev/null
check "the tunnel is on by default with the wireguard module" "true" "$(value .env NODES_WIREGUARD)"
wg_key="$(value variables.env NODES_WG_PRIVATE_KEY)"
check "the key of the tunnel is made" "44" "${#wg_key}"
# a change of the tunnel of an earlier setup: every node joins again
output="$(zbr "$(printf '%s\n' http mcloud.example.com 8082 y "" "" y mock y n n)" setup)"
check "the tunnel is turned off" "false" "$(value .env NODES_WIREGUARD)"
check_contains "turning the tunnel off asks for new invites" \
  "The WireGuard tunnel of the nodes is turned off: every node joins again with a new invite" "$output"
rm -f "${WORK}/bin/uname" "${WORK}/bin/modinfo"
for file in .env variables.env backup/settings.env; do
  mv "${WORK}/public.${file##*/}" "${MCLOUD}/${file}"
done

section "setup of Zebrunner CE"
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
zbr_env=(ZBR_INSTALLER=1 ZBR_PROTOCOL=https ZBR_HOSTNAME=ce.example.com ZBR_PORT=443)
output="$(zbr "" setup)"
check "https of Zebrunner CE without its certificate goes on" "0" "$?"
check_contains "the certificate of Zebrunner CE is asked for" \
  "../nginx/ssl/ssl.crt and ../nginx/ssl/ssl.key are missing. The setup goes on, but stf-proxy does not start without a certificate" \
  "$output"
check_not_contains "the missing certificate of Zebrunner CE is reported once" "missing: configuration/stf-proxy/ssl" "$output"
check "the setup of Zebrunner CE without its certificate writes the settings" "https://ce.example.com:443" "$(value .env STF_URL)"
certificate "${WORK}/nginx/ssl" ce.example.com
# a key of root only (e.g. of certbot): root reads any file, so the check runs for another user only
if [[ "$(id -u)" -ne 0 ]]; then
  chmod 000 "${WORK}/nginx/ssl/ssl.key"
  output="$(zbr "" setup)"
  check "https of Zebrunner CE with a key that is not readable fails" "1" "$?"
  chmod 600 "${WORK}/nginx/ssl/ssl.key"
  check_contains "the key that is not readable is reported" "The certificate of Zebrunner CE (../nginx/ssl/ssl.crt and ssl.key) cannot be copied" "$output"
else
  skip_check "https of Zebrunner CE with a key that is not readable" "root reads any file"
fi
output="$(zbr "" setup)"
check "the certificate of Zebrunner CE is used" "same" "$(cmp -s "${WORK}/nginx/ssl/ssl.crt" "${SSL}/ssl.crt" && echo same)"
check "the key of Zebrunner CE is used" "same" "$(cmp -s "${WORK}/nginx/ssl/ssl.key" "${SSL}/ssl.key" && echo same)"
check "the setup asks nothing" "" "$(grep 'Zebrunner MCloud STF URL' <<< "$output")"
check "STF_URL is the one of Zebrunner CE" "https://ce.example.com:443" "$(value .env STF_URL)"
check "STF_PORT is the internal one" "8082" "$(value .env STF_PORT)"
check "the Zebrunner sign-in" "auth-zebrunner" "$(value .env AUTH_SYSTEM)"
check "the Zebrunner sign-in URL" "auth/zebrunner/" "$(value .env AUTH_URL)"
check "ZEBRUNNER_LOGIN_URL" "https://ce.example.com:443/api/iam/v1/auth/login" "$(value variables.env ZEBRUNNER_LOGIN_URL)"
check "ZEBRUNNER_USERINFO_URL" "https://ce.example.com:443/api/iam/v1/users" "$(value variables.env ZEBRUNNER_USERINFO_URL)"
secret="$(value variables.env SECRET)"
check "a new SECRET is generated" "48" "${#secret}"
check_not_contains "Zebrunner CE starts the services itself" "need to be started after setup" "$output"
check "the CURVE keys of a new deployment of Zebrunner CE" "ok" "$(curve_keys)"
sed -i.orig -e "/^STF_ZMQ_CURVE_SERVER_SECRET_KEY=/d" -e "/^RETHINKDB_ENV_AUTHKEY=/d" "${MCLOUD}/variables.env"
zbr "" setup > /dev/null
check "Zebrunner CE makes the missing CURVE keys" "ok" "$(curve_keys)"
authkey="$(value variables.env RETHINKDB_ENV_AUTHKEY)"
check "Zebrunner CE generates the missing password of RethinkDB" "48" "${#authkey}"
# the certificate of Zebrunner CE is gone, the copy of an earlier setup stays
mv "${WORK}/nginx/ssl" "${WORK}/nginx/ssl.saved"
output="$(zbr "" setup)"
check "Zebrunner CE without its certificate keeps the earlier copy" "0" "$?"
check_contains "the earlier copy is reported" "stf-proxy keeps the earlier copy of configuration/stf-proxy/ssl, which may be old" "$output"
check_not_contains "the earlier copy is not reported as missing" "does not start without a certificate" "$output"
mv "${WORK}/nginx/ssl.saved" "${WORK}/nginx/ssl"
cp "${REPO}/tests/fixtures/shared-ssl.crt" "${WORK}/nginx/ssl/ssl.crt"
# the key of the shared certificate is not in the repository: openssl takes the pair as a match
stub openssl 'echo same'
output="$(zbr "" setup)"
rm -f "${WORK}/bin/openssl"
check "the shared certificate of Zebrunner CE is used" "0" "$?"
check_contains "the shared certificate of Zebrunner CE is reported" "the self-signed one of its repository" "$output"
zbr_env=()

section "setup of the MCloud of Zebrunner CE"
certificate "${WORK}/nginx/ssl" ce.example.com
# the answers: the admin with its confirmation, the default sign-in, no start of the services
zbr "$(printf '%s\n' "" "" y "" n)" setup > /dev/null
check "Zebrunner IAM is the default sign-in" "auth-zebrunner" "$(value .env AUTH_SYSTEM)"
# the answers: the admin with its confirmation, the sign-in ldap with its URL, no bind DN, the search DN, the default
# attribute, no start of the services
output="$(zbr "$(printf '%s\n' "" "" y ldap ldap://ldap.example.com:389 "" ou=people,dc=example,dc=com "" n)" setup)"
check "the setup of the MCloud of Zebrunner CE succeeds" "0" "$?"
check "no protocol, host or port is asked" "" "$(grep 'Zebrunner MCloud STF URL' <<< "$output")"
check_contains "the URL of Zebrunner CE is shown" "Zebrunner MCloud of Zebrunner CE: https://ce.example.com:443" "$output"
check "STF_URL stays the one of Zebrunner CE" "https://ce.example.com:443" "$(value .env STF_URL)"
check "STF_PORT stays the internal one" "8082" "$(value .env STF_PORT)"
check "the sign-in of the setup" "auth-ldap" "$(value .env AUTH_SYSTEM)"
check "the certificate of Zebrunner CE stays" "same" "$(cmp -s "${WORK}/nginx/ssl/ssl.crt" "${SSL}/ssl.crt" && echo same)"
check_contains "the start is offered" "need to be started after setup" "$output"
zbr_env=(ZBR_INSTALLER=1 ZBR_PROTOCOL=https ZBR_HOSTNAME=ce.example.com ZBR_PORT=443)
zbr "" setup > /dev/null
zbr_env=()
check "the setup of Zebrunner CE keeps the sign-in" "auth-ldap" "$(value .env AUTH_SYSTEM)"
check "the setup of Zebrunner CE keeps the LDAP settings" "'ldap://ldap.example.com:389'" "$(value variables.env LDAP_URL)"
check "the setup of Zebrunner CE keeps its port" "8082" "$(value .env STF_PORT)"

section "the CURVE keys without openssl"
check "patch/curve_keygen.py: the X25519 test vector of RFC 7748" \
  "public=8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a" \
  "$(echo 77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a | python3 "${REPO}/patch/curve_keygen.py" - | head -1)"
rm -f "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
# openssl without X25519 (the LibreSSL of macOS): patch/curve_keygen.py makes them
stub openssl 'exit 1'
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check "python3 makes the CURVE keys" "ok" "$(curve_keys)"
check_not_contains "a new setup without the volume of the database reports none" "has the database of STF" "$output"
rm -f "${MCLOUD}/variables.env"
cp "${MCLOUD}/.env" "${WORK}/env.saved"
stub python3 'exit 127'
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check "the setup fails without the CURVE keys" "1" "$?"
rm -f "${WORK}/bin/openssl" "${WORK}/bin/python3"
check_contains "the missing tools of the CURVE keys are reported" "openssl (X25519, OpenSSL 1.1.1+) or python3" "$output"
check_contains "the answers are kept without the CURVE keys" "nothing but your answers is written" "$output"
check "nothing is written without the CURVE keys" "same" "$(cmp -s "${MCLOUD}/.env" "${WORK}/env.saved" && echo same)"
check "no variables.env without the CURVE keys" "no" "$([[ -f "${MCLOUD}/variables.env" ]] && echo yes || echo no)"
# the database of an earlier MCloud in the volume of the folder: the new SECRET fails its access tokens
touch "${WORK}/db-volume"
reset_calls
output="$(zbr "$(answers "" "" "" "" "")" setup)"
rm -f "${WORK}/db-volume"
check "the keys are made by the next setup" "ok" "$(curve_keys)"
check_contains "the volume of the folder is asked" "volume|inspect|mcloud_stf-db-volume" "$(calls docker)"
check_contains "a new setup reports the database of an earlier MCloud" \
  "The docker volume mcloud_stf-db-volume has the database of STF of an earlier MCloud" "$output"
check_contains "the access tokens of the earlier database are explained" \
  "the access tokens of that database an earlier STF signed with its SECRET fail (the STF API answers 401 or 500 to them)" \
  "$output"
reset_calls
touch "${WORK}/db-volume"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
rm -f "${WORK}/db-volume"
check_not_contains "the setup again does not report its own database" "has the database of STF" "$output"

section "compose"
if docker compose version > /dev/null 2>&1; then
  run_check "docker compose config of the settings of the setup" \
    bash -c "cd '${MCLOUD}' && test -z \"\$(docker compose config --quiet 2>&1)\""
  run_check "docker compose config with adb-relay" \
    bash -c "cd '${MCLOUD}' && test -z \"\$(docker compose --profile adb-relay config --quiet 2>&1)\""
  check "adb-relay runs with its profile only" "adb-relay" \
    "$(cd "$MCLOUD" && comm -13 <(docker compose config --services | sort) \
      <(docker compose --profile adb-relay config --services | sort))"
  # the variables of the grid, sorted; none of the secrets of STF, the secret of stf-proxy for the grid only
  check "the grid gets none of the secrets of variables.env" \
    "CHECK_APPIUM_STATUS GRID_AUTH_SECRET GRID_NEW_SESSION_WAIT_TIMEOUT METRICS_ENABLED NODE_LEGACY_REGISTRATION PLAYWRIGHT_ENABLED STF_TOKEN STF_URL" \
    "$(cd "$MCLOUD" && docker compose config --format json | python3 -c 'import json, sys
print(" ".join(sorted(json.load(sys.stdin)["services"]["mcloud-grid"]["environment"])))')"
else
  skip_check "docker compose config of the settings of the setup" "requires docker compose"
fi

section "start"
reset_calls
zbr "$(answers "" "" "" "" "" | sed '$d')\ny\n" setup > /dev/null
check "the setup starts the services when confirmed" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
reset_calls
output="$(zbr "" start)"
check "start starts the services in the infra network" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
check_contains "start shows the URLs" "MCloud: https://203.0.113.10:443/stf, the Selenium/Appium hub: https://<user>:<token>@203.0.113.10:443/mcloud/wd/hub" "$output"
check_contains "start asks STF_TOKEN of the grid" "STF_TOKEN of variables.env is empty: the grid reserves no device" "$output"
replace "${MCLOUD}/variables.env" "STF_TOKEN=" "STF_TOKEN=token"
check_not_contains "start with STF_TOKEN does not ask it" "STF_TOKEN of variables.env is empty" "$(zbr "" start)"
check "start gives the grid the new STF_TOKEN" "STF_TOKEN=token" "$(grep '^STF_TOKEN=' "${MCLOUD}/grid.env")"
replace "${MCLOUD}/variables.env" "STF_TOKEN=token" "STF_TOKEN="

section "more settings"
# GRID_SETTINGS of zebrunner.sh and the names of the block of the grid of variables.env.original, commented or not
check "variables.env.original lists every setting of the grid" \
  "$(sed -n '/^GRID_SETTINGS=(/,/^)/p' "${MCLOUD}/zebrunner.sh" | sed '1d;$d' | tr -s ' \n' '\n' | grep . | sort | paste -sd ' ' -)" \
  "$(sed -n '/^# The settings of mcloud-grid/,/^$/p' "${MCLOUD}/variables.env.original" |
    sed -nE 's/^(# )?([A-Z_]+)=.*/\2/p' | sort | paste -sd ' ' -)"
cp "${MCLOUD}/variables.env" "${WORK}/variables.env.saved"
# a setting with a value, one set back to the default of the grid, one empty: the default of MCloud
printf '%s\n' "MCLOUD_LOG_LEVEL=FINE" "CHECK_APPIUM_STATUS=false" "GRID_TIMEOUT=''" "GRID_NEW_SESSION_WAIT_TIMEOUT=" \
  >> "${MCLOUD}/variables.env"
zbr "" start > /dev/null
check "start gives the grid its settings of variables.env with a value, the defaults of MCloud otherwise" \
  "GRID_NEW_SESSION_WAIT_TIMEOUT=600000
CHECK_APPIUM_STATUS=false
MCLOUD_LOG_LEVEL=FINE" "$(grep -v -E '^(#|STF_TOKEN=|PLAYWRIGHT_ENABLED=|METRICS_ENABLED=|GRID_AUTH_SECRET=)' "${MCLOUD}/grid.env")"
# a variables.env of an earlier MCloud: no setting of the grid, the defaults of MCloud
grep -v -E '^(GRID_NEW_SESSION_WAIT_TIMEOUT|CHECK_APPIUM_STATUS|MCLOUD_LOG_LEVEL|GRID_TIMEOUT)=' \
  "${WORK}/variables.env.saved" > "${MCLOUD}/variables.env"
zbr "" start > /dev/null
check "the grid of a variables.env of an earlier MCloud gets the defaults of MCloud" "GRID_NEW_SESSION_WAIT_TIMEOUT=600000
CHECK_APPIUM_STATUS=true" "$(grep -v -E '^(#|STF_TOKEN=|PLAYWRIGHT_ENABLED=|METRICS_ENABLED=|GRID_AUTH_SECRET=)' "${MCLOUD}/grid.env")"
# every setting of variables.env.original uncommented: the grid gets its ones only, the setup reads and keeps them all
cp "${WORK}/variables.env.saved" "${MCLOUD}/variables.env"
sed -nE 's/^# ([A-Z_]+=)/\1/p' "${MCLOUD}/variables.env.original" >> "${MCLOUD}/variables.env"
zbr "" start > /dev/null
check "the grid gets every setting of the grid uncommented and no other" \
  "$(sed -n '/^GRID_SETTINGS=(/,/^)/p' "${MCLOUD}/zebrunner.sh" | sed '1d;$d' | tr -s ' \n' '\n' | grep . | sort | paste -sd ' ' -)" \
  "$(grep -v -E '^(#|STF_TOKEN=|PLAYWRIGHT_ENABLED=|METRICS_ENABLED=|GRID_AUTH_SECRET=)' "${MCLOUD}/grid.env" | cut -d= -f1 | sort | paste -sd ' ' -)"
check "a value in single quotes goes to the grid as it is" "JAVA_HEAP_OPTS='-Xms1G -Xmx4G'" "$(grep '^JAVA_HEAP_OPTS=' "${MCLOUD}/grid.env")"
zbr "$(answers "" "" "" "" "")" setup > /dev/null
check "the setup keeps the uncommented settings" "'(memberOf=cn=mcloud,ou=groups,dc=example,dc=com)' 15" \
  "$(value variables.env LDAP_SEARCH_FILTER) $(value variables.env STF_PROCESSOR_LOW_BATTERY_THRESHOLD)"
if docker compose version > /dev/null 2>&1; then
  check "the STF units get the settings of STF, the grid its settings" "15 INFO" \
    "$(cd "$MCLOUD" && docker compose config --format json | python3 -c 'import json, sys
services = json.load(sys.stdin)["services"]
print(services["stf-processor001"]["environment"]["STF_PROCESSOR_LOW_BATTERY_THRESHOLD"],
  services["mcloud-grid"]["environment"]["MCLOUD_LOG_LEVEL"])')"
else
  skip_check "the STF units get the settings of STF, the grid its settings" "requires docker compose"
fi
cp "${WORK}/variables.env.saved" "${MCLOUD}/variables.env"
zbr "" start > /dev/null

zbr_env=(ZBR_INSTALLER=1)
check_not_contains "Zebrunner CE shows no next steps" "MCloud: " "$(zbr "" start)"
zbr_env=()
reset_calls
zbr_env=(NO_NETWORK=1)
zbr "" start > /dev/null
zbr_env=()
check "start creates a missing infra network" "network|inspect|infra
network|create|infra
compose|up|-d" "$(docker_calls)"
reset_calls
mv "${MCLOUD}/.env" "${MCLOUD}/.env.saved"
zbr "$(answers "" "" "" "" "")" start > /dev/null
check "the first start runs the setup and fails" "1" "$?"
check "the first start writes .env" "yes" "$([[ -f "${MCLOUD}/.env" ]] && echo yes)"
check "the first start does not start the services" "" "$(calls docker | grep compose)"
mv "${MCLOUD}/.env.saved" "${MCLOUD}/.env"

# the containers of the compose project of the folder: of another folder of the same name, of a removed one, its own
reset_calls
zbr "" start > /dev/null
check_contains "start asks the folder of the database container of the project" \
  "ps|-a|--filter|label=com.docker.compose.project=mcloud|--filter|label=com.docker.compose.service=rethinkdb" \
  "$(calls docker)"
mkdir -p "${WORK}/other-folder/mcloud"
echo "${WORK}/other-folder/mcloud" > "${WORK}/project-dir"
reset_calls
output="$(zbr "" start)"
check "start with the containers of another folder fails" "1" "$?"
check_contains "the containers of another folder are reported" \
  "./zebrunner.sh start did nothing: the docker compose project mcloud is the MCloud of ${WORK}/other-folder/mcloud" "$output"
check_contains "the removal of the other MCloud is suggested" "./zebrunner.sh down in ${WORK}/other-folder/mcloud" "$output"
check "start with the containers of another folder starts nothing" "" "$(calls docker | grep '^compose')"
# the other commands of the services do not act on the containers and the database of another folder either
zbr_env=(SHUTDOWN_CONFIRMED=1)
for command in stop down restart backup restore shutdown; do
  reset_calls
  cp "${MCLOUD}/variables.env" "${WORK}/variables.saved"
  output="$(zbr "" "$command")"
  check "${command} with the containers of another folder fails" "1" "$?"
  check_contains "${command} with the containers of another folder is explained" \
    "./zebrunner.sh ${command} did nothing: the docker compose project mcloud is the MCloud of ${WORK}/other-folder/mcloud" "$output"
  check "${command} with the containers of another folder calls docker ps only" "" "$(docker_calls)"
  check "${command} with the containers of another folder keeps the settings" "same" \
    "$(cmp -s "${MCLOUD}/variables.env" "${WORK}/variables.saved" && echo same)"
done
zbr_env=()
check "restart with the containers of another folder explains it once" "1" "$(grep -c 'did nothing' <<< "$(zbr "" restart)")"
echo "${WORK}/removed-folder/mcloud" > "${WORK}/project-dir"
check "start replaces the containers of a removed folder" "0" "$(
  zbr "" start > /dev/null
  echo "$?"
)"
echo "$MCLOUD" > "${WORK}/project-dir"
reset_calls
zbr "" start > /dev/null
check "start with its own containers" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
rm -f "${WORK}/project-dir"

# the files of an earlier start: the secrets get the mode of their owner only
chmod 664 "${MCLOUD}/variables.env" "${MCLOUD}/backup/settings.env"
zbr "" start > /dev/null
check "start makes variables.env readable for its owner only" "-rw-------" "$(mode variables.env)"
check "start makes backup/settings.env readable for its owner only" "-rw-------" "$(mode backup/settings.env)"
# sudo ./zebrunner.sh: root gives the files back to the owner of the folder (id and chown are stubs)
# shellcheck disable=SC2016 # the stub body is expanded when the stub runs
stub id '[[ "$1" == "-u" ]] && echo 0 && exit 0; /usr/bin/id "$@"'
record_stub chown
reset_calls
zbr "" start > /dev/null
rm -f "${WORK}/bin/id" "${WORK}/bin/chown"
owner="$(stat -c '%u:%g' "$MCLOUD" 2> /dev/null || stat -f '%u:%g' "$MCLOUD")"
check_contains "root gives variables.env back to the owner of the folder" "${owner}|variables.env" "$(calls chown)"
check_contains "root gives stf-token back to the owner of the folder" \
  "${owner}|configuration/adb-relay/stf-token" "$(calls chown)"
check_contains "root gives grid.env back to the owner of the folder" "${owner}|grid.env" "$(calls chown)"
check_contains "root gives the CA of the certificate back to the owner of the folder" "${owner}|configuration/ca/ca-" "$(calls chown)"
# the CA of the self-signed certificate cannot be written (a file in place of its folder): nothing is started
mv "${MCLOUD}/configuration/ca" "${WORK}/ca.saved"
touch "${MCLOUD}/configuration/ca"
reset_calls
output="$(zbr "" start)"
check "start without the folder of the CA fails" "1" "$?"
check_contains "the folder of the CA is reported" "is not writable for" "$output"
check "start without the folder of the CA starts nothing" "" "$(calls docker | grep '^compose|.*up')"
rm -f "${MCLOUD}/configuration/ca"
mv "${WORK}/ca.saved" "${MCLOUD}/configuration/ca"

section "STF_TOKEN of the admin"
token="$(printf 'a%.0s' $(seq 64))"
sed -i.bak 's/^STF_TOKEN=.*/STF_TOKEN=/' "${MCLOUD}/variables.env"
rm -f "${MCLOUD}/variables.env.bak" "${WORK}/new-token" "${WORK}/migrate-fails"
# an STF image without stf token-add: the token is asked as before
reset_calls
output="$(zbr "" start)"
check "an empty STF_TOKEN: the migration, then stf token-add" "compose|run|--rm|-T|stf-migrate
compose|run|--rm|-T|--no-deps|stf-migrate|stf|token-add|--title|mcloud" "$(token_calls)"
check_contains "an STF image without token-add is reported" "STF_TOKEN is not created (an STF image without stf token-add?): Unknown argument: token-add" "$output"
check_contains "without token-add the token is asked as before" "STF_TOKEN of variables.env is empty: the grid reserves no device" "$output"
check "without token-add STF_TOKEN stays empty" "" "$(value variables.env STF_TOKEN)"
check "without token-add the services start" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
# the token of stf token-add
echo "$token" > "${WORK}/new-token"
reset_calls
output="$(zbr "" start)"
check_contains "the new STF_TOKEN is reported" "STF_TOKEN of variables.env is a new access token of the admin of STF" "$output"
check_not_contains "a new STF_TOKEN is not asked" "the grid reserves no device" "$output"
check "STF_TOKEN of variables.env is the token of stf token-add" "$token" "$(value variables.env STF_TOKEN)"
check "the grid gets the new STF_TOKEN" "STF_TOKEN=${token}" "$(grep '^STF_TOKEN=' "${MCLOUD}/grid.env")"
check "the token is made before the services start" "run run up" \
  "$(calls docker | grep '^compose|' | grep -o -e 'run' -e 'up' | paste -s -d ' ' -)"
check "variables.env with the token is readable for its owner only" "-rw-------" "$(mode variables.env)"
reset_calls
zbr "" start > /dev/null
check "an STF_TOKEN that is set is kept" "" "$(token_calls)"
# a database that is not migrated: no token, the services start
sed -i.bak 's/^STF_TOKEN=.*/STF_TOKEN=/' "${MCLOUD}/variables.env"
rm -f "${MCLOUD}/variables.env.bak"
touch "${WORK}/migrate-fails"
reset_calls
output="$(zbr "" start)"
check_contains "a failed migration is reported" "The database of STF is not migrated, STF_TOKEN is not created: FTL/cli:migrate" "$output"
check "a failed migration: no stf token-add" "compose|run|--rm|-T|stf-migrate" "$(token_calls)"
check "a failed migration: STF_TOKEN stays empty" "" "$(value variables.env STF_TOKEN)"
check_contains "a failed migration: the services start" "compose|up|-d" "$(docker_calls)"
rm -f "${WORK}/new-token" "${WORK}/migrate-fails"

section "stop, down, restart"
# with the profiles of adb-relay, the MDM and wireguard: they stop and go also when they were turned off after their start
reset_calls
zbr "" stop > /dev/null
check "stop" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|stop" "$(docker_calls)"
reset_calls
zbr "" down > /dev/null
check "down" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down" "$(docker_calls)"
reset_calls
zbr "" restart > /dev/null
check "restart" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down
network|inspect|infra
compose|up|-d" "$(docker_calls)"
sed -i.orig "s/^ADB_RELAY=.*/ADB_RELAY=true/" "${MCLOUD}/.env"
reset_calls
zbr "" restart > /dev/null
check "restart with adb-relay" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down
network|inspect|infra
compose|--profile|adb-relay|up|-d" "$(docker_calls)"
sed -i.orig "s/^ADB_RELAY=.*/ADB_RELAY=false/" "${MCLOUD}/.env"

section "version"
# a folder without git: the STF tag, develop for develop-latest
stf_tag="$(sed -n 's/^TAG_STF=//p' "${REPO}/.env.original")"
check "without git the version is the STF tag" "mcloud: ${stf_tag%-latest}" "$(zbr "" version)"
replace "${MCLOUD}/.env" "TAG_STF=" "TAG_STF=9.9-"
check "without git the version is the STF tag of .env" "mcloud: 9.9-${stf_tag%-latest}" "$(zbr "" version)"
replace "${MCLOUD}/.env" "TAG_STF=9.9-${stf_tag}" "TAG_STF=develop-latest"
check "without git develop-latest is develop" "mcloud: develop" "$(zbr "" version)"
replace "${MCLOUD}/.env" "TAG_STF=develop-latest" "TAG_STF=3.2"
check "without git a release of STF is shown as it is" "mcloud: 3.2" "$(zbr "" version)"
replace "${MCLOUD}/.env" "TAG_STF=3.2" "TAG_STF=${stf_tag}"
mv "${MCLOUD}/.env" "${WORK}/env.saved"
check "without git the version before the setup is the one of .env.original" "mcloud: ${stf_tag%-latest}" "$(zbr "" version)"
mv "${WORK}/env.saved" "${MCLOUD}/.env"
# a checkout of git: its release, else develop-<sha> of the commit
git_mcloud() {
  git -C "$MCLOUD" -c user.name=test -c user.email=test@example.com "$@"
}
if ! command -v git > /dev/null 2>&1; then
  skip_check "the version of a checkout of git" "no git"
else
  git_mcloud init --quiet
  git_mcloud commit --quiet --allow-empty -m first
  sha="$(git_mcloud rev-parse --short=7 HEAD)"
  check "a commit of git is develop-<sha>" "mcloud: develop-${sha}" "$(zbr "" version)"
  git_mcloud tag 3.5
  check "a release of git is its tag" "mcloud: 3.5" "$(zbr "" version)"
  output="$(zbr "" --help)"
  check_contains "the banner shows the release" "3.5" "$(sed -n 2p <<< "$output")"
  git_mcloud tag 3.5.1
  git_mcloud tag -d 3.5 > /dev/null
  check "a patch release of git is its tag" "mcloud: 3.5.1" "$(zbr "" version)"
  git_mcloud tag -d 3.5.1 > /dev/null
  git_mcloud tag v3.6
  git_mcloud tag 3.6-rc1
  check "a tag that is not a release is develop-<sha>" "mcloud: develop-${sha}" "$(zbr "" version)"
  git_mcloud commit --quiet --allow-empty -m second
  git_mcloud tag 3.5
  git_mcloud commit --quiet --allow-empty -m third
  check "a commit after a release is develop-<sha>" "mcloud: develop-$(git_mcloud rev-parse --short=7 HEAD)" "$(zbr "" version)"
  rm -rf "${MCLOUD}/.git"
fi

section "backup and restore"
# the CA of a certificate of a private CA, put there by the user (README.md#https)
echo "the CA of the user" > "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt"
reset_calls
zbr "" backup > /dev/null
for file in variables.env .env backup/settings.env configuration/stf-proxy/nginx.conf configuration/stf-proxy/nginx.conf.sha256 \
  configuration/stf-proxy/ssl/ssl.crt configuration/stf-proxy/ssl/ca.crt; do
  check "backup copies ${file}" "same" "$(cmp -s "${MCLOUD}/${file}" "${MCLOUD}/${file}.bak" && echo same)"
done
check_contains "backup archives the database" "run|--rm|--volumes-from|rethinkdb" "$(calls docker)"
tag="$(sed -n 's/^TAG_RETHINKDB=//p' "${MCLOUD}/.env")"
check_contains "backup archives with the image of RethinkDB, for the user only" \
  "rethinkdb:${tag}|sh|-c|tar -czf /var/backup/rethinkdb.tar.gz /data && chown $(id -u):$(id -g) /var/backup/rethinkdb.tar.gz && chmod 600 /var/backup/rethinkdb.tar.gz" \
  "$(calls docker)"
for file in variables.env.bak backup/settings.env.bak configuration/stf-proxy/ssl/ssl.key.bak; do
  check "the backup ${file} is readable for its owner only" "-rw-------" "$(mode "$file")"
done
check_not_contains "backup stops nothing when nothing runs" "compose|stop" "$(calls docker)"
printf '%s\n' stf-proxy mcloud-grid rethinkdb stf-app stf-websocket > "${WORK}/running"
reset_calls
zbr "" backup > /dev/null
check "backup stops the database and the STF units for the copy, then starts them again" "compose|ps|--services|--status|running
compose|stop|rethinkdb|stf-app|stf-websocket
run|--rm|--volumes-from|rethinkdb|-v|${MCLOUD}/backup:/var/backup|rethinkdb:${tag}|sh|-c|tar -czf /var/backup/rethinkdb.tar.gz /data \
&& chown $(id -u):$(id -g) /var/backup/rethinkdb.tar.gz && chmod 600 /var/backup/rethinkdb.tar.gz
compose|start|rethinkdb|stf-app|stf-websocket" "$(docker_calls | grep -v '^volume|inspect|')"
rm -f "${WORK}/running"
# restore checks the backup first: without the archive of the database (the stub of docker writes none) nothing changes
echo "changed" > "${MCLOUD}/variables.env"
echo "changed" > "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt"
reset_calls
output="$(zbr "" restore)"
check "restore without the archive of the database fails" "1" "$?"
check_contains "the missing archive is reported" "backup/rethinkdb.tar.gz missing" "$output"
check "restore without the archive changes nothing" "changed:" "$(cat "${MCLOUD}/variables.env"):$(docker_calls)"
echo "not an archive" > "${MCLOUD}/backup/rethinkdb.tar.gz"
output="$(zbr "" restore)"
check "restore of an archive that cannot be read fails" "1" "$?"
check_contains "the unreadable archive is reported" "backup/rethinkdb.tar.gz is not an archive that can be read" "$output"
check "restore of an unreadable archive changes nothing" "changed:" "$(cat "${MCLOUD}/variables.env"):$(docker_calls)"
mkdir -p "${WORK}/data" && echo db > "${WORK}/data/table"
tar -czf "${MCLOUD}/backup/rethinkdb.tar.gz" -C "$WORK" data
reset_calls
zbr "" restore > /dev/null
check "restore brings variables.env back" "same" "$(cmp -s "${MCLOUD}/variables.env" "${MCLOUD}/variables.env.bak" && echo same)"
check "restore brings the CA of the user back" "the CA of the user" "$(cat "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt")"
check_contains "restore stops the services first" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|stop" "$(docker_calls | head -1)"
check_contains "restore extracts the database" "tar -xzvf /var/backup/rethinkdb.tar.gz" "$(calls docker)"
check_contains "restore extracts with the image of RethinkDB" "rethinkdb:${tag}|bash" "$(calls docker)"
check "restore removes the containers at the end" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down" "$(calls docker | tail -1)"
check "restore brings the checksum of nginx.conf back" "same" \
  "$(cmp -s "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256" "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256.bak" && echo same)"
# a backup without the checksum (of an earlier MCloud): restore removes the one of the later setup
rm -f "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256.bak"
zbr "" restore > /dev/null
check "restore of a backup without the checksum removes it" "no" \
  "$([[ -e "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256" ]] && echo yes || echo no)"
zbr "" backup > /dev/null
check "backup without the checksum has none" "no" \
  "$([[ -e "${MCLOUD}/configuration/stf-proxy/nginx.conf.sha256.bak" ]] && echo yes || echo no)"
rm -f "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt"
zbr "$(answers "" "" "" "" "")" setup > /dev/null
zbr "" backup > /dev/null
check "backup without the CA of the user removes its earlier copy" "no" \
  "$([[ -e "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt.bak" ]] && echo yes || echo no)"

section "encrypted backup"
ENCRYPTED="${MCLOUD}/backup/encrypted"
# age: the input after a line of its own, not encrypted; fails with ${WORK}/age-fails
# shellcheck disable=SC2016
stub age '(IFS="|"; echo "age|$*") >> "${STUB_DIR}/calls.log"
[[ -f "${STUB_DIR}/age-fails" ]] && { cat > /dev/null; echo "age: error: failed" >&2; exit 1; }
echo age-stub
cat'
check "the settings of the encrypted backup are in .env.original, empty by default" "BACKUP_AGE_RECIPIENTS= BACKUP_KEEP=7" \
  "$(grep -E '^BACKUP_(AGE_RECIPIENTS|KEEP)=' "${REPO}/.env.original" | tr '\n' ' ' | sed 's/ $//')"
check "the setup writes them" "BACKUP_AGE_RECIPIENTS= BACKUP_KEEP=7" \
  "$(grep -E '^BACKUP_(AGE_RECIPIENTS|KEEP)=' "${MCLOUD}/.env" | tr '\n' ' ' | sed 's/ $//')"
reset_calls
output="$(zbr "" backup)"
check "backup without BACKUP_AGE_RECIPIENTS succeeds" "0" "$?"
check "backup without BACKUP_AGE_RECIPIENTS makes no encrypted archive" "no" "$([[ -e "$ENCRYPTED" ]] && echo yes || echo no)"
check "backup without BACKUP_AGE_RECIPIENTS runs no age" "" "$(calls age)$(calls docker | grep 'exec age')"
check_not_contains "backup without BACKUP_AGE_RECIPIENTS says nothing of it" "encrypted" "$output"
check_contains "help backup explains the encrypted archive" "With BACKUP_AGE_RECIPIENTS of .env also all of them in one archive encrypted with age" \
  "$(zbr "" help backup | tr '\n' ' ' | tr -s ' ')"

AGE_KEY="age1$(printf 'q%.0s' $(seq 58))"
AGE_KEY2="age1$(printf 'z%.0s' $(seq 58))"
SSH_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI$(printf 'k%.0s' $(seq 43))"
# the comment of the ssh key is not passed to age
set_env BACKUP_AGE_RECIPIENTS "'${AGE_KEY}, ${SSH_KEY} admin@example.com'"
tar -czf "${MCLOUD}/backup/rethinkdb.tar.gz" -C "$WORK" data
echo "the CA of the user" > "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt"
reset_calls
output="$(zbr "" backup)"
check "backup with BACKUP_AGE_RECIPIENTS succeeds" "0" "$?"
name="$(files_of "$ENCRYPTED")"
name="${name%% *}"
check "backup makes one encrypted archive and its sha256" "${name} ${name}.sha256" "$(files_of "$ENCRYPTED")"
host="$(hostname -s | LC_ALL=C tr -cd 'A-Za-z0-9-')"
check "the archive is named by the host and the UTC time" "ok" \
  "$([[ "$name" =~ ^mcloud-${host}-[0-9]{8}T[0-9]{6}Z\.tar\.age$ ]] && echo ok)"
# shellcheck disable=SC2012 # one known folder, ls is the same on Linux and macOS
check "the folder of the archives is for its owner only" "drwx------" "$(ls -ld "$ENCRYPTED" | cut -c1-10)"
check "the archive is readable for its owner only" "-rw-------" "$(mode "backup/encrypted/${name}")"
check "its sha256 is readable for its owner only" "-rw-------" "$(mode "backup/encrypted/${name}.sha256")"
check "the sha256 of the archive, for sha256sum -c" "$(sha256_of "${ENCRYPTED}/${name}")  ${name}" "$(cat "${ENCRYPTED}/${name}.sha256")"
check "age encrypts for every recipient, the ssh key without its comment" "-r|${AGE_KEY}|-r|${SSH_KEY}" "$(calls age)"
check_contains "backup names the encrypted archive" "The encrypted backup: backup/encrypted/${name} and its .sha256, the newest 7 are kept" "$output"
expected=""
for file in .env.bak backup/rethinkdb.tar.gz backup/settings.env.bak configuration/stf-proxy/nginx.conf.bak \
  configuration/stf-proxy/nginx.conf.sha256.bak configuration/stf-proxy/ssl/ca.crt.bak configuration/stf-proxy/ssl/ssl.crt.bak \
  configuration/stf-proxy/ssl/ssl.key.bak variables.env.bak; do
  if [[ -f "${MCLOUD}/${file}" ]]; then
    expected="${expected} ${file}"
  fi
done
check "the archive has the files of the backup with their paths in the folder" "${expected# }" \
  "$(tail -c +10 "${ENCRYPTED}/${name}" | tar -tf - | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
check_contains "the archive has the copy of the CA of the user" "configuration/stf-proxy/ssl/ca.crt.bak" \
  "$(tail -c +10 "${ENCRYPTED}/${name}" | tar -tf -)"
rm -f "${MCLOUD}/configuration/stf-proxy/ssl/ca.crt"
check "no tar and no part of an archive stays on the disk" "" \
  "$(cd "$MCLOUD" && find . \( -name '*.tar' -o -name '*.tmp' \) -print)"
# the archive extracted into another folder, then restore of that folder
RESTORED="${WORK}/restored"
copy_repo "$RESTORED"
tail -c +10 "${ENCRYPTED}/${name}" | tar -xf - -C "$RESTORED"
check "the extracted backup is the one of the folder" "same" \
  "$(cmp -s "${MCLOUD}/variables.env.bak" "${RESTORED}/variables.env.bak" && cmp -s "${MCLOUD}/backup/rethinkdb.tar.gz" "${RESTORED}/backup/rethinkdb.tar.gz" && echo same)"
saved="$MCLOUD"
MCLOUD="$RESTORED"
zbr "" restore > /dev/null
check "restore of the extracted backup succeeds" "0" "$?"
check "restore of the extracted backup brings its settings" "same" \
  "$(cmp -s "${saved}/variables.env.bak" "${RESTORED}/variables.env" && cmp -s "${saved}/.env.bak" "${RESTORED}/.env" && echo same)"
MCLOUD="$saved"

# without age on the server: the age of alpine in a container
mv "${WORK}/bin/age" "${WORK}/age.stub"
if [[ -x /usr/bin/age || -x /bin/age || -x /usr/sbin/age || -x /sbin/age ]]; then
  skip_check "without age on the server, the one of alpine in a container" "the server has age"
else
  rm -rf "$ENCRYPTED"
  reset_calls
  zbr "" backup > /dev/null
  check "backup with the age of a container succeeds" "0" "$?"
  check_contains "without age on the server, the one of alpine in a container: stdin and stdout of age, apk prints to stderr" \
    "run|--rm|-i|alpine:$(value .env TAG_ALPINE)|sh|-c|apk add --no-cache --quiet age >&2 || exit 1; exec age \"\$@\"|age|-r|${AGE_KEY}|-r|${SSH_KEY}" \
    "$(calls docker)"
  name="$(files_of "$ENCRYPTED")"
  name="${name%% *}"
  check "the archive of the container" "age-container" "$(head -n 1 "${ENCRYPTED}/${name}")"
fi
mv "${WORK}/age.stub" "${WORK}/bin/age"

touch "${WORK}/age-fails"
before="$(files_of "$ENCRYPTED")"
output="$(zbr "" backup)"
check "backup with a failed age fails" "1" "$?"
check_contains "the failed age is reported" "is not made: tar or age failed" "$output"
check "a failed age keeps the earlier archives and leaves no part" "$before" "$(files_of "$ENCRYPTED")"
rm -f "${WORK}/age-fails"

# BACKUP_KEEP: the newest archives by the time of their names, other files stay
rm -rf "$ENCRYPTED"
mkdir -p "$ENCRYPTED"
for day in 01 02 03; do
  touch "${ENCRYPTED}/mcloud-old-202001${day}T000000Z.tar.age" "${ENCRYPTED}/mcloud-old-202001${day}T000000Z.tar.age.sha256"
done
touch "${ENCRYPTED}/notes.txt"
set_env BACKUP_KEEP 2
zbr "" backup > /dev/null
check "backup with BACKUP_KEEP succeeds" "0" "$?"
check "BACKUP_KEEP: the newest archives and their sha256 are kept, other files stay" \
  "mcloud-old-20200103T000000Z.tar.age mcloud-old-20200103T000000Z.tar.age.sha256 notes.txt" \
  "$(files_of "$ENCRYPTED" | tr ' ' '\n' | grep -v "^mcloud-${host}-" | tr '\n' ' ' | sed 's/ $//')"
check "BACKUP_KEEP: the new archive is kept" "2" "$(files_of "$ENCRYPTED" | tr ' ' '\n' | grep -c "^mcloud-${host}-")"

# invalid settings: no encrypted archive, the backup itself is made
set_env BACKUP_KEEP 7
before="$(files_of "$ENCRYPTED")"
for item in "age1notakey:BACKUP_AGE_RECIPIENTS of .env has 'age1notakey', not an age recipient" \
  "'${AGE_KEY} ${AGE_KEY2}':has 'age1qqqqqqqqqqqqqqqqqqqq...', not an age recipient (age1pq1..., age1..., ssh-ed25519 AAAA... or ssh-rsa AAAA..., separated by commas)" \
  "'ssh-ed25519 AAAAB3NzaC1yc2Ekkkk':has 'ssh-ed25519 AAAAB3NzaC1y...', not a public key of ssh-ed25519" \
  "'ssh-ed25519 AAAAnotakey':has 'ssh-ed25519 AAAAnotakey', not a public key of ssh-ed25519" \
  "ssh-rsa:has 'ssh-rsa' without its key" \
  "AGE-SECRET-KEY-1$(printf 'Q%.0s' $(seq 58)):has a private key of age (AGE-SECRET-KEY-...): remove it from the server" \
  "'${AGE_KEY} AGE-SECRET-KEY-1$(printf 'Q%.0s' $(seq 58))':has a private key of age (AGE-SECRET-KEY-...): remove it from the server"; do
  set_env BACKUP_AGE_RECIPIENTS "${item%%:*}"
  echo "SETTING=${item%%:*}" >> "${MCLOUD}/variables.env"
  reset_calls
  output="$(zbr "" backup)"
  check "backup with BACKUP_AGE_RECIPIENTS=${item%%:*} fails" "1" "$?"
  check_contains "backup with BACKUP_AGE_RECIPIENTS=${item%%:*} says why it made no encrypted archive" \
    "The encrypted archive is not made: BACKUP_AGE_RECIPIENTS of .env" "$output"
  check_contains "the invalid BACKUP_AGE_RECIPIENTS ${item%%:*} is reported" "${item#*:}" "$output"
  check "the backup itself is made with BACKUP_AGE_RECIPIENTS=${item%%:*}" "same" \
    "$(cmp -s "${MCLOUD}/variables.env" "${MCLOUD}/variables.env.bak" && echo same)"
  check "no encrypted archive and no age with BACKUP_AGE_RECIPIENTS=${item%%:*}" "${before}:" "$(files_of "$ENCRYPTED"):$(calls age)"
done
check_not_contains "a private key of age is not shown" "QQQQ" "$output"

# the items of BACKUP_AGE_RECIPIENTS: separated by commas, with or without spaces, trimmed, the empty ones ignored
for item in "${AGE_KEY},${AGE_KEY2}" "${AGE_KEY}, ${AGE_KEY2}" " , ${AGE_KEY} ,,"$'\t'"${AGE_KEY2}"$'\t'", "; do
  set_env BACKUP_AGE_RECIPIENTS "'${item}'"
  reset_calls
  sleep 1
  output="$(zbr "" backup)"
  check "backup with BACKUP_AGE_RECIPIENTS='${item}' succeeds" "0" "$?"
  check "age encrypts for both recipients of '${item}'" "-r|${AGE_KEY}|-r|${AGE_KEY2}" "$(calls age)"
done

# the post-quantum recipients of age 1.3+ (age1pq1 and 1952 characters, the default of age-keygen of age 1.4+), not
# mixed with the classic ones: age refuses the mix
PQ_KEY="age1pq1$(printf 'p%.0s' $(seq 1952))"
PQ_KEY2="age1pq1$(printf 'z%.0s' $(seq 1952))"
for item in "a post-quantum recipient:${PQ_KEY}:-r|${PQ_KEY}" \
  "two post-quantum recipients:${PQ_KEY}, ${PQ_KEY2}:-r|${PQ_KEY}|-r|${PQ_KEY2}"; do
  label="${item%%:*}"
  item="${item#*:}"
  set_env BACKUP_AGE_RECIPIENTS "'${item%%:*}'"
  reset_calls
  sleep 1
  output="$(zbr "" backup)"
  check "backup with ${label} succeeds" "0" "$?"
  check "age encrypts for ${label}" "${item#*:}" "$(calls age)"
  check_contains "backup with ${label} names its archive" "The encrypted backup: backup/encrypted/mcloud-${host}-" "$output"
done
before="$(files_of "$ENCRYPTED")"
for item in "a post-quantum and a classic age recipient:${PQ_KEY}, ${AGE_KEY}" \
  "a post-quantum and an ssh recipient:${SSH_KEY},${PQ_KEY}"; do
  label="${item%%:*}"
  set_env BACKUP_AGE_RECIPIENTS "'${item#*:}'"
  echo "SETTING=${label}" >> "${MCLOUD}/variables.env"
  reset_calls
  output="$(zbr "" backup)"
  check "backup with ${label} fails" "1" "$?"
  check_contains "the mix of ${label} is reported" "The encrypted archive is not made: BACKUP_AGE_RECIPIENTS of .env mixes post-quantum recipients (age1pq1...) with classic ones (age1..., ssh-ed25519, ssh-rsa), which age refuses: use keys of one kind only" "$output"
  check "the backup itself is made with ${label}" "same" \
    "$(cmp -s "${MCLOUD}/variables.env" "${MCLOUD}/variables.env.bak" && echo same)"
  check "no encrypted archive and no age with ${label}" "${before}:" "$(files_of "$ENCRYPTED"):$(calls age)"
done
set_env BACKUP_AGE_RECIPIENTS "${PQ_KEY%p}"
output="$(zbr "" backup)"
check "backup with a post-quantum recipient of another length fails" "1" "$?"
check_contains "the post-quantum recipient of another length is reported" \
  "BACKUP_AGE_RECIPIENTS of .env has 'age1pq1ppppppppppppppppp...', not an age recipient (age1pq1..., age1..." "$output"
before="$(files_of "$ENCRYPTED")"
set_env BACKUP_AGE_RECIPIENTS "$AGE_KEY"
for keep in 0 -1 abc; do
  set_env BACKUP_KEEP "$keep"
  output="$(zbr "" backup)"
  check "backup with BACKUP_KEEP=${keep} fails" "1" "$?"
  check_contains "the invalid BACKUP_KEEP ${keep} is reported" "BACKUP_KEEP of .env is '${keep}', not a positive number" "$output"
done
check "no encrypted archive with an invalid BACKUP_KEEP" "$before" "$(files_of "$ENCRYPTED")"
set_env BACKUP_KEEP ""
zbr "" backup > /dev/null
check "an empty BACKUP_KEEP is the default" "0" "$?"
set_env BACKUP_KEEP 7
set_env BACKUP_AGE_RECIPIENTS ""
sed -i.tmp '/^SETTING=/d' "${MCLOUD}/variables.env" && rm -f "${MCLOUD}/variables.env.tmp"
rm -rf "$ENCRYPTED" "${WORK}/bin/age"
zbr "" backup > /dev/null

section "nodes"
# a deployment of https on a copy of its own; curl answers the STF API with ${WORK}/answer and ${WORK}/status
ZBR_REPO="$MCLOUD"
MCLOUD="${WORK}/nodes"
copy_repo "$MCLOUD"
certificate "${MCLOUD}/configuration/stf-proxy/ssl" mcloud.example.com
zbr "$(answers https mcloud.example.com 443 "" "")" setup > /dev/null
pin="$(openssl x509 -in "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt" -noout -pubkey | openssl pkey -pubin -outform DER |
  openssl dgst -sha256 -binary | openssl base64 -A)"
pin_url="$(printf '%s' "$pin" | sed -e 's/+/%2B/g' -e 's|/|%2F|g' -e 's/=/%3D/g')"
invite="mci1.$(printf 'A%.0s' {1..42})_"
admin_token="admin-token-0123456789"
# api <status> [<body>]: the next answers of the STF API
api() {
  printf '%s' "$1" > "${WORK}/status"
  printf '%s' "${2:-}" > "${WORK}/answer"
}
# no_curl <description> <zebrunner.sh arguments...>: the command fails without a request to the STF API
no_curl() {
  local description="$1"
  shift
  reset_calls
  output="$(zbr "" "$@")"
  check "${description}: fails" "1" "$?"
  check "${description}: no request" "" "$(calls curl)"
}
output="$(zbr "" node-invite lab-1 10.0.0.5)"
check "an invite needs STF_TOKEN" "1" "$?"
check_contains "the empty STF_TOKEN is reported" "STF_TOKEN of variables.env is empty" "$output"
replace "${MCLOUD}/variables.env" "STF_TOKEN=" "STF_TOKEN=${admin_token}"
reset_calls
output="$(zbr "" node-invite lab-1 10.0.0.5 --help)"
check "node-invite --help succeeds" "0:" "$?:$(calls curl)"
check_contains "node-invite --help shows its usage, no invite" "> ./zebrunner.sh node-invite <label> <address> [<minutes>]" "$output"
check_not_contains "node-invite --help prints no join string" "mcloud-join://" "$output"
no_curl "the usage of node-invite" node-invite lab-1
check_contains "the usage of node-invite is shown" "Usage: ./zebrunner.sh node-invite <label> <address> [<minutes>]" "$output"
for label in Lab-1 -lab lab_1 "" "$(printf 'a%.0s' {1..41})"; do
  no_curl "the label '${label}'" node-invite "$label" 10.0.0.5
  check_contains "the label '${label}' is reported" "is not a label of a node" "$output"
done
for label in enroll invites relay verify; do
  no_curl "the reserved label '${label}'" node-invite "$label" 10.0.0.5
  check_contains "the reserved label '${label}' is reported" \
    "The label '${label}' is reserved by STF (enroll, invites, relay, verify): choose another one." "$output"
done
no_curl "an invite of the loopback address" node-invite lab-1 127.0.0.1
check_contains "a node on the server is invited with the LAN address" \
  "A node on the MCloud server itself is invited with the LAN address of the server (README.md#devices-on-the-mcloud-server)" "$output"
for address in 127.0.0.1 0.0.0.0 169.254.169.254 224.0.0.1 255.255.255.255 localhost a.localhost http://10.0.0.5 10.0.0.5:7000 \
  10.0.0.256 "a b" 10.0.0.5/x; do
  no_curl "the address '${address}'" node-invite lab-1 "$address"
  check_contains "the address '${address}' is reported" "is not the address of a node" "$output"
done
for minutes in 0 1441 abc 10000 -5; do
  no_curl "the validity '${minutes}'" node-invite lab-1 10.0.0.5 "$minutes"
  check_contains "the validity '${minutes}' is reported" "is not a number of minutes from 1 to 1440" "$output"
done
api 201 "{\"invite\":\"${invite}\",\"label\":\"lab-1\",\"address\":\"10.0.0.5\",\"expiresAt\":\"2026-11-09T18:30:00.000Z\"}"
reset_calls
output="$(zbr "" node-invite lab-1 10.0.0.5 30)"
check "an invite" "0" "$?"
check "the invite is asked from the STF API through stf-proxy on the loopback address" \
  "-sS|-k|--max-time|30|-X|POST|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|-H|Content-Type: application/json|--data-binary|\
{\"label\":\"lab-1\",\"address\":\"10.0.0.5\",\"ttlMinutes\":30}|https://127.0.0.1:443/api/v1/nodes/invites" "$(calls curl)"
check "STF_TOKEN goes in the configuration of curl on its stdin" "header = \"Authorization: Bearer ${admin_token}\"" \
  "$(cat "${WORK}/curl.stdin")"
check_not_contains "STF_TOKEN is not an argument of curl" "$admin_token" "$(calls curl)"
check_not_contains "STF_TOKEN is not shown" "$admin_token" "$output"
check_contains "the join string: the host of STF_URL, STF_PORT, the label, the grid, the pin and the invite" \
  $'\n'"mcloud-join://mcloud.example.com:443?label=lab-1&grid=mcloud.example.com:4446&pin=${pin_url}&token=${invite}"$'\n' "$output"
check "the invite is shown once" "1" "$(grep -c "$invite" <<< "$output")"
check "the pin is base64 of SHA-256" "yes" "$([[ "$pin" =~ ^[A-Za-z0-9+/]{43}=$ ]] && echo yes)"
check "the pin is URL-safe in the join string" "" "$(grep -o 'pin=[^&]*' <<< "$output" | tr -d 'A-Za-z0-9%=' | sed 's/^pin//')"
check_contains "the pin is shown" "(SHA-256 of its public key): ${pin}" "$output"
check_contains "the invite is a secret for the join of the node" \
  "It is a secret, shown once: paste it into ./zebrunner.sh join of mcloud-agent on the node lab-1" "$output"
check_contains "the validity is shown" "valid 30 minutes (until 2026-11-09T18:30:00.000Z)" "$output"
check "the join string is alone on stdout, the other lines go to stderr" \
  "mcloud-join://mcloud.example.com:443?label=lab-1&grid=mcloud.example.com:4446&pin=${pin_url}&token=${invite}" \
  "$(env -i HOME="${WORK}" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb STUB_DIR="$WORK" \
    /bin/bash "${MCLOUD}/zebrunner.sh" node-invite lab-1 10.0.0.5 30 2> /dev/null)"
reset_calls
output="$(zbr "" node-invite lab-2 NODE-2.Example.COM)"
check "the default validity is the one of STF, the address in lower case" \
  "{\"label\":\"lab-2\",\"address\":\"node-2.example.com\"}" "$(calls curl | awk -F '|' '{print $(NF - 1)}')"
check_contains "the default validity is shown" "valid 60 minutes" "$output"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=0.0.0.0" "AGENTS_ADDRESS=10.0.0.2"
check_contains "the host of the join string is AGENTS_ADDRESS when set" \
  "mcloud-join://10.0.0.2:443?label=lab-1&grid=10.0.0.2:4446&pin=" "$(zbr "" node-invite lab-1 10.0.0.5)"
replace "${MCLOUD}/.env" "AGENTS_ADDRESS=10.0.0.2" "AGENTS_ADDRESS=0.0.0.0"
# openssl without x509 (or none): patch/spki_pin.py makes the pin
stub openssl 'exit 1'
output="$(zbr "" node-invite lab-1 10.0.0.5)"
rm -f "${WORK}/bin/openssl"
check_contains "python3 makes the same pin without openssl" "&pin=${pin_url}&token=" "$output"
check "patch/spki_pin.py of an EC certificate is the pin of openssl" \
  "$(openssl x509 -in "${REPO}/tests/fixtures/shared-ssl.crt" -noout -pubkey | openssl pkey -pubin -outform DER |
    openssl dgst -sha256 -binary | openssl base64 -A)" "$(python3 "${REPO}/patch/spki_pin.py" "${REPO}/tests/fixtures/shared-ssl.crt")"
api 201 '{"label":"lab-1"}'
output="$(zbr "" node-invite lab-1 10.0.0.5)"
check "an answer without an invite fails" "1" "$?"
check_contains "an answer without an invite is reported" "answered the invite without one" "$output"
for answer in "000:stf-proxy does not answer on 127.0.0.1:443: the services do not run or still start" \
  "401:STF_TOKEN of variables.env is not a valid access token of STF (unknown to its database): sign in to STF as an admin, generate an access token" \
  "403:refused: STF_TOKEN is not of an admin of STF" "400:refused: an unknown node" "404:not found: an unknown node" \
  "500:the STF API answered 500 to STF_TOKEN of variables.env itself: the token was made with another SECRET" \
  "502:stf-proxy answered 502, stf-api does not answer it" "418:the STF API answered 418, see docker logs stf-api"; do
  api "${answer%%:*}" '{"success":false}'
  output="$(zbr "" node-invite lab-1 10.0.0.5)"
  check "the answer ${answer%%:*} fails" "1" "$?"
  check_contains "the answer ${answer%%:*} is explained" "The invite of the node lab-1 failed: ${answer#*:}" "$output"
  check_not_contains "the answer ${answer%%:*} shows no STF_TOKEN" "$admin_token" "$output"
done
api 500 '{"success":false}'
reset_calls
output="$(zbr "" node-invite lab-1 10.0.0.5)"
check "a 500 is asked again of /api/v1/user" "https://127.0.0.1:443/api/v1/user" "$(calls curl | tail -1 | awk -F '|' '{print $NF}')"
check_contains "a token of another SECRET: the volume of the database shared by the folders of the same name" \
  "e.g. of another folder named nodes such as mcloud of Zebrunner CE: they share the docker volume nodes_stf-db-volume" "$output"
printf 200 > "${WORK}/status.user"
output="$(zbr "" node-invite lab-1 10.0.0.5)"
rm -f "${WORK}/status.user"
check_contains "a 500 of the operation with a valid token" \
  "The invite of the node lab-1 failed: the STF API answered 500, see docker logs stf-api." "$output"
check_not_contains "a 500 of the operation does not blame the token" "another SECRET" "$output"
replace "${MCLOUD}/.env" "STF_URL=https://" "STF_URL=http://"
no_curl "an invite of http" node-invite lab-1 10.0.0.5
check_contains "an invite needs https" "The enrollment needs https of stf-proxy" "$output"
replace "${MCLOUD}/.env" "STF_URL=http://" "STF_URL=https://"
mv "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt" "${WORK}/nodes.crt"
no_curl "an invite without the certificate" node-invite lab-1 10.0.0.5
check_contains "an invite without the certificate names it" \
  "The enrollment needs the certificate of stf-proxy, configuration/stf-proxy/ssl/ssl.crt is missing" "$output"
mv "${WORK}/nodes.crt" "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt"

key="$(printf 'ab%.0s' {1..32})"
api 200 "{\"nodes\":[{\"label\":\"lab-1\",\"address\":\"10.0.0.5\",\"publicKey\":\"${key}\",\"status\":\"active\",
  \"createdAt\":\"2026-11-09T17:00:00.000Z\",\"revokedAt\":null,\"lastSeenAt\":\"2026-11-09T17:30:00.123Z\"},
  {\"label\":\"lab-2\",\"address\":\"node-2.lan\",\"publicKey\":\"${key//a/c}\",\"status\":\"revoked\",
  \"createdAt\":\"2026-11-08T10:00:00.000Z\",\"revokedAt\":\"2026-11-09T09:00:00.000Z\",\"lastSeenAt\":null}]}"
reset_calls
output="$(zbr "" nodes)"
check "the list of the nodes" "0" "$?"
check "the list of the nodes is read from the STF API" \
  "-sS|-k|--max-time|30|-X|GET|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|https://127.0.0.1:443/api/v1/nodes" \
  "$(calls curl)"
check "a line per node" "LABEL ADDRESS STATUS LAST SEEN ENROLLED KEY
lab-1 10.0.0.5 active 2026-11-09T17:30:00 2026-11-09T17:00:00 abababababababab...
lab-2 node-2.lan revoked - 2026-11-08T10:00:00 cbcbcbcbcbcbcbcb..." "$(tr -s ' ' <<< "$output")"
check "nodes list is the list" "$output" "$(zbr "" nodes list)"
api 200 '{"nodes":[]}'
check_contains "no node" "No node is enrolled" "$(zbr "" nodes list)"
check "a list of nodes with an unknown subcommand" "1" "$(
  zbr "" nodes other > /dev/null
  echo "$?"
)"

api 200 '{"success":true}'
reset_calls
output="$(zbr "" nodes revoke lab-1)"
check "a revocation" "0" "$?"
check "the revocation is posted to the STF API" \
  "-sS|-k|--max-time|30|-X|POST|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|-H|Content-Type: application/json|\
--data-binary|{}|https://127.0.0.1:443/api/v1/nodes/lab-1/revoke" "$(calls curl)"
check "the revocation restarts no triproxy: STF ends the open ZeroMQ sessions of the key" "" "$(calls docker)"
check_contains "the revocation is reported" "The node lab-1 is revoked" "$output"
check_contains "the end of the open sessions is reported" "the triproxies end its open ZeroMQ sessions within 5 seconds" "$output"
api 404 '{"success":false}'
reset_calls
output="$(zbr "" nodes revoke lab-9)"
check "the revocation of an unknown node fails" "1" "$?"
no_curl "the revocation without a label" nodes revoke
no_curl "the revocation of an invalid label" nodes revoke ../x
api 204 ""
reset_calls
output="$(zbr "" nodes delete lab-2)"
check "a removal" "0" "$?"
check "the removal is a DELETE of the STF API" \
  "-sS|-k|--max-time|30|-X|DELETE|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|https://127.0.0.1:443/api/v1/nodes/lab-2" \
  "$(calls curl)"
check "the removal restarts nothing" "" "$(calls docker)"
api 400 '{"success":false}'
output="$(zbr "" nodes delete lab-1)"
check "the removal of an active node fails" "1" "$?"
check_contains "the removal needs a revocation" "a revoked one only: ./zebrunner.sh nodes revoke lab-1" "$output"

# the diagnostics of a node: lab-1 at 10.0.0.5 with a reachable Android device, an iOS device stf-proxy does not reach
# (its port in ${WORK}/unreachable), an absent device; the devices of another node and an unbound one are not shown
api 200 "{\"nodes\":[{\"label\":\"lab-1\",\"address\":\"10.0.0.5\",\"publicKey\":\"${key}\",\"status\":\"active\",
  \"createdAt\":\"2026-11-09T17:00:00.000Z\",\"revokedAt\":null,\"lastSeenAt\":\"2026-11-09T17:30:00.123Z\"},
  {\"label\":\"lab-2\",\"address\":\"node-2.lan\",\"publicKey\":\"${key//a/c}\",\"status\":\"revoked\",
  \"createdAt\":\"2026-11-08T10:00:00.000Z\",\"revokedAt\":\"2026-11-09T09:00:00.000Z\",\"lastSeenAt\":null},
  {\"label\":\"lab-3\",\"address\":\"10.0.0.8\",\"publicKey\":\"${key}\",\"status\":\"active\",
  \"createdAt\":\"2026-11-08T10:00:00.000Z\",\"revokedAt\":null,\"lastSeenAt\":null}]}"
devices_answer='{"success":true,"description":"Devices Information","devices":[
  {"serial":"emulator-5554","platform":"Android","present":true,"node":"lab-1","screenPort":7405,"connectPort":7406},
  {"serial":"00008110-001","platform":"iOS","present":true,"node":"lab-1","screenPort":7600,"connectPort":null},
  {"serial":"R58M","platform":"Android","present":false,"node":"lab-1","screenPort":7410,"connectPort":7411},
  {"serial":"other","platform":"Android","present":true,"node":"lab-2","screenPort":7420,"connectPort":7421},
  {"serial":"unbound","platform":"Android","present":true,"node":null,"screenPort":7430,"connectPort":7431}]}'
printf '%s' "$devices_answer" > "${WORK}/answer.devices"
echo 7600 > "${WORK}/unreachable"
reset_calls
output="$(zbr "" nodes check lab-1)"
check "a node with an unreachable device fails the check" "1" "$?"
check "the check reads the node and the devices from the STF API" \
  "-sS|-k|--max-time|30|-X|GET|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|https://127.0.0.1:443/api/v1/nodes
-sS|-k|--max-time|30|-X|GET|-H|Accept: application/json|-w|\\n%{http_code}|-K|-|\
https://127.0.0.1:443/api/v1/devices?fields=serial,platform,present,node,screenPort,connectPort" "$(calls curl)"
check_not_contains "STF_TOKEN is not an argument of the check" "$admin_token" "$(calls curl)"
# shellcheck disable=SC2016 # the script of the inner bash
check "stf-proxy connects to the screens of the present devices of the node" \
  'inspect|--format|{{.State.Running}}|stf-proxy
exec|stf-proxy|timeout|5|bash|-c|echo > "/dev/tcp/$0/$1"|10.0.0.5|7405
exec|stf-proxy|timeout|5|bash|-c|echo > "/dev/tcp/$0/$1"|10.0.0.5|7600' "$(calls docker)"
check_contains "the record of the node" \
  "Node lab-1: active, address 10.0.0.5, enrolled 2026-11-09T17:00:00, last seen by the grid 2026-11-09T17:30:00" "$output"
check "the devices of the node with the result" "SERIAL PLATFORM PRESENT SCREEN REMOTE DEBUG SCREEN FROM stf-proxy
emulator-5554 Android yes 7405 7406 reachable
00008110-001 iOS yes 7600 - NOT REACHABLE
R58M Android no 7410 7411 not checked: absent" "$(grep -E '^(SERIAL|emulator|00008110|R58M|other|unbound)' <<< "$output" | tr -s ' ')"
check_contains "an unreachable screen fails" "   FAIL stf-proxy does not reach the screen of a device at 10.0.0.5" "$output"
check_contains "an unreachable screen is explained" "The address of the invite must be the one the server reaches the node at" "$output"
check_contains "the hint names the NAT hairpin" "NAT hairpin" "$output"
check_contains "the record of an active node passes" "   ok   Node lab-1: active" "$output"
check_contains "the devices bound to the node are counted" "   ok   Devices of STF bound to the node lab-1: 3" "$output"
check "the summary of the checks" "2 ok, 0 warn, 1 fail" "$(tail -1 <<< "$output" | sed 's/^ *//')"
: > "${WORK}/unreachable"
output="$(zbr "" nodes check lab-1)"
check "a node with its screens reachable passes the check" "0" "$?"
check_not_contains "no hint when the screens are reachable" "does not reach" "$output"
check_contains "the reachable screens pass" "   ok   stf-proxy reaches the screens of the present devices: 2" "$output"
check "the summary of a node that passes" "3 ok, 0 warn, 0 fail" "$(tail -1 <<< "$output" | sed 's/^ *//')"
touch "${WORK}/proxy-down"
reset_calls
output="$(zbr "" nodes check lab-1)"
check "the check without stf-proxy fails" "1" "$?"
rm -f "${WORK}/proxy-down"
check_contains "stf-proxy that is not running is reported" "stf-proxy is not running (./zebrunner.sh start)" "$output"
check "no connection without stf-proxy" "" "$(calls docker | grep '^exec')"
output="$(zbr "" nodes check lab-2)"
check "a revoked node fails the check" "1" "$?"
check_contains "a revoked node is explained" "The node lab-2 is revoked" "$output"
check_contains "a revoked node is invited again" "fix a new invite enrolls it again: ./zebrunner.sh node-invite lab-2 node-2.lan" "$output"
output="$(zbr "" nodes check lab-9)"
check "an unknown node fails the check" "1" "$?"
check_contains "an unknown node is explained" "   FAIL There is no node lab-9 in the registry of STF" "$output"
check_contains "the fix of an unknown node" "fix ./zebrunner.sh node-invite lab-9 <address>" "$output"
output="$(zbr "" nodes check lab-3)"
check "a node without devices fails the check" "1" "$?"
check_contains "a node the grid has not seen is explained" "The grid has not seen the node yet" "$output"
check_contains "a node without devices is explained" "No device of STF is bound to the node lab-3" "$output"
no_curl "the check without a label" nodes check
no_curl "the check of an invalid label" nodes check ../x
rm -f "${WORK}/answer.devices"

section "the WireGuard tunnel of the nodes"
# the nodes copy of https with STF_TOKEN; wg_setting <name> <value>: a setting of the tunnel in .env
wg_setting() {
  sed -i.orig "s|^$1=.*|$1=$2|" "${MCLOUD}/.env"
}
# wg_public: the public key of NODES_WG_PRIVATE_KEY of variables.env by patch/curve_keygen.py, base64
wg_public() {
  python3 -c 'import base64, subprocess, sys
key = base64.b64decode(sys.argv[1]).hex()
public = subprocess.run([sys.executable, sys.argv[2], "-"], input=key, capture_output=True, text=True).stdout.split()[0]
print(base64.b64encode(bytes.fromhex(public.split("=")[1])).decode())' "$(value variables.env NODES_WG_PRIVATE_KEY)" "${REPO}/patch/curve_keygen.py"
}
# compose_json <python expression of the services s>: the expression of `docker compose config` of the copy
compose_json() {
  (cd "$MCLOUD" && docker compose "${@:2}" config --format json 2> /dev/null) | python3 -c "import json, sys
s = json.load(sys.stdin)['services']
print($1)"
}
wg_files="configuration/wireguard/private-key configuration/wireguard/stf-token"
reset_calls
zbr "" start > /dev/null
check "the tunnel is off by default" "false:51820:10.234.0.0/24:5" \
  "$(value .env NODES_WIREGUARD):$(value .env NODES_WG_PORT):$(value .env NODES_WG_NETWORK):$(value .env NODES_WG_SYNC_SECONDS)"
check "no derived value without the tunnel" "::::" \
  "$(value .env NODES_ADDRESS):$(value .env NODES_GRID_PORT):$(value .env NODES_WG_ENDPOINT):$(value .env NODES_WG_PUBLIC_KEY):$(value .env NODES_WG_SERVER_ADDRESS)"
check "no private key of the tunnel without it" "" "$(value variables.env NODES_WG_PRIVATE_KEY)"
check "start without the tunnel starts no wireguard" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
for file in $wg_files; do
  check "${file} is empty without the tunnel" "" "$(cat "${MCLOUD}/${file}")"
  check "${file} is readable for its owner only" "-rw-------" "$(mode "$file")"
done
check "stf-api gets no option of the tunnel without it" "" "$(grep -v '^#' "${MCLOUD}/configuration/wireguard/stf-api.env")"
if docker compose version > /dev/null 2>&1; then
  check "without the tunnel the ports of the nodes are on AGENTS_ADDRESS" "0.0.0.0:4446:4446 0.0.0.0:7250:7250 0.0.0.0:7270:7270" \
    "$(compose_json '" ".join(p.get("host_ip", "") + ":" + str(p["published"]) + ":" + str(p["target"]) for n in ("stf-proxy", "stf-triproxy-dev") for p in s[n]["ports"] if str(p["published"]) in ("4446", "7250", "7270"))')"
  check "without the tunnel stf-api gets no STF_API_NODES_WG_*" "[]" \
    "$(compose_json '[k for k in s["stf-api"]["environment"] if k.startswith("STF_API_NODES_WG")]')"
  check "wireguard runs with its profile only" "wireguard" \
    "$(cd "$MCLOUD" && comm -13 <(docker compose config --services | sort) <(docker compose --profile wireguard config --services | sort))"
fi

# the listener of the relay of the tunnel (4447) is in a new configuration of stf-proxy; one of an earlier MCloud without
# it is written again with the tunnel only
conf="${MCLOUD}/configuration/stf-proxy/nginx.conf"
check_contains "stf-proxy takes the PROXY protocol of the relay of the tunnel on 4447" "listen 4447 proxy_protocol;" "$(cat "$conf")"
cp "$conf" "${WORK}/nginx.conf.relay"
grep -v 'listen 4447 proxy_protocol;' "${WORK}/nginx.conf.relay" > "$conf"
sha256_of "$conf" > "${conf}.sha256"
zbr "" start > /dev/null
check "without the tunnel start keeps a configuration without the listener of the relay" "" \
  "$(grep 'listen 4447' "$conf")"
# the grid of the nodes on STF_PORT (README.md#grid-of-the-nodes): the nodes without the tunnel register there
nodes_grid="${MCLOUD}/configuration/stf-proxy/nodes-grid.conf"
# shellcheck disable=SC2016 # the variables of nginx
check "without the tunnel the nodes register on STF_PORT" 'map "" $nodes_grid_tls {
  default 1;
}' "$(grep -v '^#' "$nodes_grid")"
check_contains "stf-proxy includes the grid of the nodes on STF_PORT" "include /etc/nginx/nodes-grid.conf;" \
  "$(cat "${WORK}/nginx.conf.relay")"

wg_setting NODES_WIREGUARD true
reset_calls
output="$(zbr "" start)"
check "with the tunnel start writes the configuration with the listener of the relay again" \
  "$(cat "${WORK}/nginx.conf.relay")" "$(cat "$conf")"
check "start with the tunnel" "0" "$?"
wg_key="$(value variables.env NODES_WG_PRIVATE_KEY)"
check "start makes the private key of the tunnel" "yes" "$([[ "$wg_key" =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$ ]] && echo yes)"
check_contains "the new key is reported" "NODES_WG_PRIVATE_KEY of variables.env is a new private key of the WireGuard tunnel" "$output"
check_not_contains "the private key is not shown" "$wg_key" "$output"
check_not_contains "the private key is no argument of a command" "$wg_key" "$(cat "${WORK}/calls.log")"
check "start starts the profile wireguard (stf-proxy reads its new configuration)" "network|inspect|infra
compose|--profile|wireguard|up|-d
exec|stf-proxy|nginx|-s|reload" "$(docker_calls)"
check "the ports of the nodes on the loopback address, the relay of wireguard on the WireGuard address" "127.0.0.1" "$(value .env NODES_ADDRESS)"
check "the grid of the nodes leads to the listener of the PROXY protocol of the relay" "4447" "$(value .env NODES_GRID_PORT)"
grep -v 'listen 4447 proxy_protocol;' "${WORK}/nginx.conf.relay" > "$conf"
echo "# a change by hand" >> "$conf"
check_contains "a configuration changed by hand without the listener of the relay is reported" \
  "has no listener of the relay of the WireGuard tunnel: the nodes do not reach the grid" "$(zbr "" start)"
check_contains "a configuration changed by hand is kept with the tunnel" "# a change by hand" "$(cat "$conf")"
# shellcheck disable=SC2016 # the variables of nginx
check "with the tunnel STF_PORT has no grid of the nodes" 'map "" $nodes_grid_tls {
  default 0;
}' "$(grep -v '^#' "$nodes_grid")"
# a generated configuration of an earlier MCloud keeps the grid of the nodes open on STF_PORT: start writes the new one;
# one changed by hand is reported with the tunnel
grep -v 'include /etc/nginx/nodes-grid.conf' "${WORK}/nginx.conf.relay" > "$conf"
sha256_of "$conf" > "${conf}.sha256"
zbr "" start > /dev/null
check "start writes the configuration with the grid of the nodes on STF_PORT again" "$(cat "${WORK}/nginx.conf.relay")" "$(cat "$conf")"
grep -v 'include /etc/nginx/nodes-grid.conf' "${WORK}/nginx.conf.relay" > "$conf"
echo "# a change by hand" >> "$conf"
check_contains "a configuration changed by hand without the grid of the nodes on STF_PORT is reported with the tunnel" \
  "has no include of nodes-grid.conf: /grid/register and /grid/api/proxy stay open on STF_PORT" "$(zbr "" start)"
cp "${WORK}/nginx.conf.relay" "$conf"
sha256_of "$conf" > "${conf}.sha256"
check "the ZeroMQ endpoints of the nodes at the WireGuard address of the server" "10.234.0.1" "$(value .env NODES_HOST)"
check "the WireGuard address of the server" "10.234.0.1" "$(value .env NODES_WG_SERVER_ADDRESS)"
check "the UDP endpoint of the server: the host of STF_URL" "mcloud.example.com:51820" "$(value .env NODES_WG_ENDPOINT)"
check "the public key of the server" "$(wg_public)" "$(value .env NODES_WG_PUBLIC_KEY)"
check "the service wireguard gets the private key" "$wg_key" "$(cat "${MCLOUD}/configuration/wireguard/private-key")"
check "the service wireguard gets STF_TOKEN" "$admin_token" "$(cat "${MCLOUD}/configuration/wireguard/stf-token")"
for file in $wg_files; do
  check "${file} is readable for its owner only with the tunnel" "-rw-------" "$(mode "$file")"
done
check "stf-api gets the options of the tunnel" "STF_API_NODES_WG_ENDPOINT=mcloud.example.com:51820
STF_API_NODES_WG_PUBLIC_KEY=$(wg_public)
STF_API_NODES_WG_SERVER_ADDRESS=10.234.0.1
STF_API_NODES_WG_NETWORK=10.234.0.0/24" "$(grep -v '^#' "${MCLOUD}/configuration/wireguard/stf-api.env")"
check_contains "start shows the endpoint of the tunnel" \
  "WireGuard tunnel of the nodes: the nodes dial mcloud.example.com:51820 (UDP), the ports of the nodes listen on 10.234.0.1 only" "$output"
check_not_contains "no warning about AGENTS_ADDRESS 0.0.0.0 with the tunnel" "AGENTS_ADDRESS of .env is 0.0.0.0" "$output"
replace "${MCLOUD}/variables.env" "STF_TOKEN=${admin_token}" "STF_TOKEN="
output="$(zbr "" start)"
replace "${MCLOUD}/variables.env" "STF_TOKEN=" "STF_TOKEN=${admin_token}"
check_contains "the tunnel without STF_TOKEN is reported" \
  "STF_TOKEN of variables.env is empty: the WireGuard tunnel (NODES_WIREGUARD=true) lets no node in." "$output"
check "the tunnel without STF_TOKEN: an empty token file" "" "$(cat "${MCLOUD}/configuration/wireguard/stf-token")"
zbr "" start > /dev/null
key_inode="$(inode configuration/wireguard/private-key)"
zbr "" start > /dev/null
check "start keeps the private key" "$wg_key" "$(value variables.env NODES_WG_PRIVATE_KEY)"
check "the key file is written in place" "$key_inode" "$(inode configuration/wireguard/private-key)"
# the question of the tunnel: the previous value is the default
output="$(zbr "$(printf '%s\n' https mcloud.example.com 443 y "" "" y mock y "" n)" setup)"
check "the setup keeps the tunnel on" "true:10.234.0.0/24" "$(value .env NODES_WIREGUARD):$(value .env NODES_WG_NETWORK)"
check "the setup keeps the private key" "$wg_key" "$(value variables.env NODES_WG_PRIVATE_KEY)"
check "the setup writes the derived values" "127.0.0.1:10.234.0.1:$(wg_public)" \
  "$(value .env NODES_ADDRESS):$(value .env NODES_HOST):$(value .env NODES_WG_PUBLIC_KEY)"
check "the derived values are in .env once" "1" "$(grep -c '^NODES_WG_PUBLIC_KEY=' "${MCLOUD}/.env")"
check_contains "the setup explains the invites of the tunnel" \
  "./zebrunner.sh node-invite <label> prints the join string for ./zebrunner.sh join of mcloud-agent on the node, its WireGuard address is the next free one of NODES_WG_NETWORK" "$output"
check_contains "the setup reminds of the UDP port" "The nodes dial the UDP port 51820 of this server: open it in the firewall." "$output"
if docker compose version > /dev/null 2>&1; then
  check "the ports of the nodes are published on the loopback address, which exists at the boot already" \
    "127.0.0.1:4446:4447 127.0.0.1:7250:7250 127.0.0.1:7270:7270" \
    "$(compose_json '" ".join(p.get("host_ip", "") + ":" + str(p["published"]) + ":" + str(p["target"]) for n in ("stf-proxy", "stf-triproxy-dev") for p in s[n]["ports"] if str(p["published"]) in ("4446", "7250", "7270"))')"
  check "stf-proxy and stf-triproxy-dev do not wait for wireguard" "[] []" \
    "$(compose_json '" ".join(str([d for d in s[n].get("depends_on", {}) if d == "wireguard"]) for n in ("stf-proxy", "stf-triproxy-dev"))' --profile wireguard)"
  check "the healthcheck of wireguard: the interface and the relay" "CMD bash /opt/wireguard/wireguard.sh healthy" \
    "$(compose_json '" ".join(s["wireguard"]["healthcheck"]["test"])' --profile wireguard)"
  check_contains "wireguard has the stream module of nginx for the relay" "apk add --no-cache --quiet bash curl iproute2 nginx nginx-mod-stream wireguard-tools-wg" \
    "$(compose_json '" ".join(s["wireguard"]["entrypoint"])' --profile wireguard)"
  check "stf-proxy is published on every address as before" "" \
    "$(compose_json '" ".join(p.get("host_ip", "") for p in s["stf-proxy"]["ports"] if p["target"] == 80)')"
  check "stf-api gets the --nodes-wg-* options" "mcloud.example.com:51820 10.234.0.1 10.234.0.0/24 yes" \
    "$(compose_json '" ".join(s["stf-api"]["environment"][k] for k in ("STF_API_NODES_WG_ENDPOINT", "STF_API_NODES_WG_SERVER_ADDRESS", "STF_API_NODES_WG_NETWORK")) + " " + ("yes" if s["stf-api"]["environment"]["STF_API_NODES_WG_PUBLIC_KEY"] else "no")')"
  check "stf-api gives the nodes the ZeroMQ endpoints at the WireGuard address" "tcp://10.234.0.1:7250 tcp://10.234.0.1:7270" \
    "$(compose_json '" ".join(s["stf-api"]["command"][s["stf-api"]["command"].index(o) + 1] for o in ("--nodes-connect-sub", "--nodes-connect-push"))')"
  check "no STF unit gets the private key of the tunnel" "" \
    "$(compose_json '" ".join(n for n, v in s.items() if (v.get("environment") or {}).get("NODES_WG_PRIVATE_KEY"))' --profile wireguard)"
  check "the service wireguard: the network of the host, NET_ADMIN and the settings of the tunnel" \
    "host ['NET_ADMIN'] true 51820 10.234.0.0/24 5" \
    "$(compose_json 'w["network_mode"] + " " + str(w["cap_add"]) + " " + " ".join(w["environment"][k] for k in ("NODES_WIREGUARD", "NODES_WG_PORT", "NODES_WG_NETWORK", "NODES_WG_SYNC_SECONDS")) if (w := s["wireguard"]) else ""' --profile wireguard)"
  check "the private key is no setting of the service wireguard" "no" \
    "$(compose_json '"yes" if any("PRIVATE" in k for k in s["wireguard"]["environment"]) else "no"' --profile wireguard)"
fi

# the invites: lab-1 at 10.234.0.2 with a WireGuard key, lab-2 revoked at 10.234.0.3, legacy of an earlier invite
wg_nodes="{\"nodes\":[{\"label\":\"lab-1\",\"address\":\"10.234.0.2\",\"publicKey\":\"${key}\",\"status\":\"active\",
  \"wgPublicKey\":\"$(printf 'A%.0s' {1..43})=\",\"wireguard\":true,\"createdAt\":\"2026-11-09T17:00:00.000Z\",\"lastSeenAt\":null},
  {\"label\":\"lab-2\",\"address\":\"10.234.0.3\",\"publicKey\":\"${key}\",\"status\":\"revoked\",\"wgPublicKey\":null,
  \"wireguard\":false,\"createdAt\":\"2026-11-08T10:00:00.000Z\",\"lastSeenAt\":null},
  {\"label\":\"legacy\",\"address\":\"192.168.1.5\",\"publicKey\":\"${key}\",\"status\":\"active\",\"wireguard\":false,
  \"createdAt\":\"2026-11-07T10:00:00.000Z\",\"lastSeenAt\":null}]}"
printf '%s' "$wg_nodes" > "${WORK}/answer.nodes"
echo 200 > "${WORK}/status.nodes"
api 201 "{\"invite\":\"${invite}\",\"expiresAt\":\"2026-11-09T18:30:00.000Z\"}"
reset_calls
output="$(zbr "" node-invite lab-9)"
check "an invite with the tunnel needs no address" "0" "$?"
check "the next free address of the network" "GET|https://127.0.0.1:443/api/v1/nodes
POST|{\"label\":\"lab-9\",\"address\":\"10.234.0.4\"}" \
  "$(calls curl | awk -F '|' '{ print $6 "|" ($(NF - 1) ~ /^\{/ ? $(NF - 1) : $NF) }')"
check_contains "the join string: the host of STF_URL, the grid on the WireGuard address of the server" \
  $'\n'"mcloud-join://mcloud.example.com:443?label=lab-9&grid=10.234.0.1:4446&pin=${pin_url}&token=${invite}"$'\n' "$output"
check_contains "the WireGuard address of the node is shown" "The invite of the node lab-9 at 10.234.0.4 (its WireGuard address)" "$output"
reset_calls
zbr "" node-invite lab-1 > /dev/null
check "a node keeps its address" "{\"label\":\"lab-1\",\"address\":\"10.234.0.2\"}" "$(calls curl | tail -1 | awk -F '|' '{print $(NF - 1)}')"
reset_calls
zbr "" node-invite lab-9 30 > /dev/null
check "the validity without an address" "{\"label\":\"lab-9\",\"address\":\"10.234.0.4\",\"ttlMinutes\":30}" \
  "$(calls curl | tail -1 | awk -F '|' '{print $(NF - 1)}')"
reset_calls
zbr "" node-invite lab-9 10.234.0.20 15 > /dev/null
check "an address of the network and the validity" "1:{\"label\":\"lab-9\",\"address\":\"10.234.0.20\",\"ttlMinutes\":15}" \
  "$(calls curl | wc -l | tr -d ' '):$(calls curl | tail -1 | awk -F '|' '{print $(NF - 1)}')"
reset_calls
zbr "" node-invite lab-9 10.234.0.21 > /dev/null
check "an address of the network without the validity" "{\"label\":\"lab-9\",\"address\":\"10.234.0.21\"}" \
  "$(calls curl | tail -1 | awk -F '|' '{print $(NF - 1)}')"
for address in 10.0.0.5 10.234.0.1 10.234.0.0 10.234.0.255 node.lan; do
  no_curl "the address ${address} out of the tunnel" node-invite lab-9 "$address"
  check_contains "the address ${address} out of the tunnel is reported" "is not an address of a node in NODES_WG_NETWORK 10.234.0.0/24" "$output"
done
no_curl "the validity 0 with the tunnel" node-invite lab-9 0
check_contains "the validity 0 with the tunnel is reported" "is not a number of minutes from 1 to 1440" "$output"
no_curl "the usage of node-invite with the tunnel" node-invite
check_contains "the usage with the tunnel" "Usage: ./zebrunner.sh node-invite <label> [<address>] [<minutes>]" "$output"
wg_setting NODES_WG_NETWORK 10.234.0.0/30
output="$(zbr "" node-invite lab-9)"
check "a full network fails" "1" "$?"
check_contains "a full network is reported" "NODES_WG_NETWORK 10.234.0.0/30 has no free address for the node lab-9" "$output"
wg_setting NODES_WG_NETWORK 10.234.0.0/24
echo 401 > "${WORK}/status.nodes"
output="$(zbr "" node-invite lab-9)"
check "a failed list of the nodes fails the invite" "1" "$?"
echo 200 > "${WORK}/status.nodes"
check_contains "a failed list of the nodes is explained" "The list of the nodes for the WireGuard address of the node lab-9 failed" "$output"
output="$(zbr "" nodes)"
check "the nodes with their tunnel" "LABEL ADDRESS STATUS LAST SEEN ENROLLED KEY WIREGUARD
lab-1 10.234.0.2 active - 2026-11-09T17:00:00 abababababababab... yes
lab-2 10.234.0.3 revoked - 2026-11-08T10:00:00 abababababababab... no
legacy 192.168.1.5 active - 2026-11-07T10:00:00 abababababababab... no" "$(tr -s ' ' <<< "$output")"

# the settings the service cannot take: nothing starts
for setting in "NODES_WG_NETWORK 10.233.0.0/24" "NODES_WG_NETWORK 10.234.0.1/24" "NODES_WG_NETWORK 8.8.8.0/24" \
  "NODES_WG_PORT 70000" "NODES_WG_PORT x"; do
  current="$(value .env "${setting% *}")"
  wg_setting "${setting% *}" "${setting#* }"
  reset_calls
  output="$(zbr "" start)"
  check "${setting} fails start" "1" "$?"
  check_contains "${setting} is explained" "The services are not started: ${setting% *} of .env '${setting#* }'" "$output"
  check "${setting} starts nothing" "" "$(calls docker | grep '^compose|')"
  wg_setting "${setting% *}" "$current"
done
wg_setting NODES_WG_SYNC_SECONDS 0
check_contains "an invalid NODES_WG_SYNC_SECONDS is reported" \
  "NODES_WG_SYNC_SECONDS of .env '0' is not a number of seconds: the tunnel reads the nodes every 5 seconds." "$(zbr "" start)"
wg_setting NODES_WG_SYNC_SECONDS 5
replace "${MCLOUD}/variables.env" "NODES_WG_PRIVATE_KEY=${wg_key}" "NODES_WG_PRIVATE_KEY=secret"
reset_calls
output="$(zbr "" start)"
check "a private key that is not a key fails start" "1" "$?"
check_contains "a private key that is not a key is explained" "NODES_WG_PRIVATE_KEY of variables.env is not a WireGuard key" "$output"
replace "${MCLOUD}/variables.env" "NODES_WG_PRIVATE_KEY=secret" "NODES_WG_PRIVATE_KEY="
stub openssl 'exit 1'
zbr "" start > /dev/null
rm -f "${WORK}/bin/openssl"
check "python3 makes the key without openssl" "$(wg_public)" "$(value .env NODES_WG_PUBLIC_KEY)"
wg_key="$(value variables.env NODES_WG_PRIVATE_KEY)"
wg_setting NODES_WIREGUARD yes
reset_calls
output="$(zbr "" start)"
check_contains "an invalid NODES_WIREGUARD is reported" "NODES_WIREGUARD of .env is 'yes', not true or false: the WireGuard tunnel of the nodes is off." "$output"
# stf-proxy reads the grid of the nodes on STF_PORT again: the tunnel is off
check "an invalid NODES_WIREGUARD starts no wireguard" "network|inspect|infra
compose|up|-d
exec|stf-proxy|nginx|-s|reload" "$(docker_calls)"

# off again: as before the tunnel, the key is kept for the next time
wg_setting NODES_WIREGUARD false
reset_calls
output="$(zbr "" start)"
check "the tunnel off again starts no wireguard" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
check "the tunnel off again: no derived value" "mcloud.example.com::::" \
  "$(value .env NODES_HOST):$(value .env NODES_ADDRESS):$(value .env NODES_WG_ENDPOINT):$(value .env NODES_WG_PUBLIC_KEY):$(value .env NODES_WG_SERVER_ADDRESS)"
check "the tunnel off again keeps the private key in variables.env" "$wg_key" "$(value variables.env NODES_WG_PRIVATE_KEY)"
for file in $wg_files; do
  check "${file} is empty again without the tunnel" "" "$(cat "${MCLOUD}/${file}")"
done
check "stf-api gets no option of the tunnel again" "" "$(grep -v '^#' "${MCLOUD}/configuration/wireguard/stf-api.env")"
check_contains "the join string without the tunnel is the one before it" \
  $'\n'"mcloud-join://mcloud.example.com:443?label=lab-9&grid=mcloud.example.com:4446&pin=${pin_url}&token=${invite}"$'\n' \
  "$(zbr "" node-invite lab-9 10.0.0.9)"
no_curl "an invite without the tunnel needs the address" node-invite lab-9
check "the nodes without the tunnel as before" "LABEL ADDRESS STATUS LAST SEEN ENROLLED KEY" "$(zbr "" nodes | head -1 | tr -s ' ' | sed 's/ $//')"
rm -f "${WORK}/answer.nodes" "${WORK}/status.nodes"
sed -i.orig '/^NODES_WG_PRIVATE_KEY=/d' "${MCLOUD}/variables.env"
wg_setting NODES_WIREGUARD true
zbr "" start > /dev/null
check "start adds the private key to a variables.env of an earlier MCloud" "yes" \
  "$([[ "$(value variables.env NODES_WG_PRIVATE_KEY)" =~ ^[A-Za-z0-9+/]{43}=$ ]] && echo yes)"
wg_setting NODES_WIREGUARD false
zbr "" start > /dev/null

section "ACME"
# the certificate of the copy of this section (MCLOUD of the section nodes)
ACME_SSL="${MCLOUD}/configuration/stf-proxy/ssl"
# acme_set <name> <value>: a setting of ACME in .env
acme_set() {
  sed -i.orig "s|^$1=.*|$1=$2|" "${MCLOUD}/.env"
}
check "ACME is off by default" "false:30" "$(value .env ACME_ENABLED):$(value .env ACME_RENEW_DAYS)"
reset_calls
zbr "" start > /dev/null
check "start without ACME starts no acme" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
if docker compose version > /dev/null 2>&1; then
  check "acme runs with its profile only" "acme" \
    "$(cd "$MCLOUD" && comm -13 <(docker compose config --services | sort) <(docker compose --profile acme config --services | sort))"
  check "stf-proxy and mcloud-mdm-mqtt reload a new certificate with ACME only" "false false" \
    "$(compose_json 's["stf-proxy"]["environment"]["ACME_ENABLED"] + " " + s["mcloud-mdm-mqtt"]["environment"]["ACME_ENABLED"]' --profile mdm)"
  check "acme writes the folder of the certificate only on the host" "${MCLOUD}/configuration/stf-proxy/ssl" \
    "$(compose_json '" ".join(v["source"] for v in s["acme"]["volumes"] if v["type"] == "bind" and not v.get("read_only"))' --profile acme)"
fi

acme_set ACME_ENABLED true
reset_calls
output="$(zbr "" start)"
check "ACME without its settings fails start" "1" "$?"
check_contains "an empty ACME_EMAIL is reported" "the settings of ACME of .env are not valid: ACME_EMAIL '' is not an email address" "$output"
check_contains "an empty ACME_DNS_PROVIDER is reported" "ACME_DNS_PROVIDER '' is not the code of a DNS provider of lego" "$output"
check "ACME without its settings starts nothing" "" "$(docker_calls | grep '^compose')"
acme_set ACME_EMAIL admin@example.com
acme_set ACME_DNS_PROVIDER route53
reset_calls
output="$(zbr "" start)"
check "start with ACME and a valid certificate" "0" "$?"
check "the certificate is renewed in the background: start starts the profile acme" "network|inspect|infra
compose|--profile|acme|up|-d" "$(docker_calls)"
check_contains "a missing acme.env is reported" "acme.env is missing: the DNS provider route53 of the service acme gets no credentials" "$output"
printf 'AWS_ACCESS_KEY_ID=aws-key-id\nAWS_SECRET_ACCESS_KEY=aws-secret-value\n' > "${MCLOUD}/acme.env"
chmod 644 "${MCLOUD}/acme.env"
output="$(zbr "" start)"
check_not_contains "acme.env is there" "acme.env is missing" "$output"
check "start makes acme.env readable for its owner only" "-rw-------" "$(mode acme.env)"
check_not_contains "the credentials of the DNS provider are no argument of a command" "aws-secret-value" "$(cat "${WORK}/calls.log")"
acme_set ACME_DOMAINS 203.0.113.10
output="$(zbr "" start)"
check "an address as a name of the certificate fails start" "1" "$?"
check_contains "an address as a name is reported" "'203.0.113.10' is not a DNS name a public CA certifies" "$output"
acme_set ACME_DOMAINS "*.example.com,mcloud.example.com"
check "a wildcard is a name of the certificate" "0" "$(
  zbr "" start > /dev/null
  echo "$?"
)"
acme_set ACME_DOMAINS ""
acme_set ACME_RENEW_DAYS soon
check_contains "an invalid ACME_RENEW_DAYS is reported" "ACME_RENEW_DAYS 'soon' is not a number of days" "$(zbr "" start)"
acme_set ACME_RENEW_DAYS 30

# the first certificate: start waits for the one of acme, it starts nothing without it
mv "${ACME_SSL}/ssl.crt" "${WORK}/acme.crt"
mv "${ACME_SSL}/ssl.key" "${WORK}/acme.key"
reset_calls
zbr_env=(ACME_WAIT_SECONDS=2)
output="$(zbr "" start)"
status=$?
zbr_env=()
check "start without the certificate of acme fails" "1" "$status"
check "start gets the first certificate from acme, then starts nothing without it" "network|inspect|infra
compose|--profile|acme|up|-d|--force-recreate|acme" "$(docker_calls | grep -v -e '^inspect|' -e '^logs|')"
check_contains "start tells where the certificate comes from" \
  "the service acme gets the one of mcloud.example.com from https://acme-v02.api.letsencrypt.org/directory with the DNS-01 challenge of route53" "$output"
check_contains "the missing certificate of acme is explained" "the service acme got no certificate (its log is above, docker logs acme)" "$output"
mkdir -p "${WORK}/acme-ssl"
cp "${WORK}/acme.crt" "${WORK}/acme-ssl/ssl.crt"
cp "${WORK}/acme.key" "${WORK}/acme-ssl/ssl.key"
reset_calls
output="$(zbr "" start)"
check "start with the first certificate of acme" "0" "$?"
check "start waits for the certificate of acme, then starts the services" "network|inspect|infra
compose|--profile|acme|up|-d|--force-recreate|acme
compose|--profile|acme|up|-d" "$(docker_calls | grep -v -e '^inspect|' -e '^logs|')"
check_contains "the certificate of acme is reported" "The certificate of mcloud.example.com from ACME" "$output"
rm -rf "${WORK}/acme-ssl"
# the self-signed pair of the repositories (its key is public) is no certificate for start: acme replaces it first
cp "${ACME_SSL}/ssl.crt" "${WORK}/acme.crt"
cp "${REPO}/tests/fixtures/shared-ssl.crt" "${ACME_SSL}/ssl.crt"
reset_calls
zbr_env=(ACME_WAIT_SECONDS=1)
zbr "" start > /dev/null
zbr_env=()
check_contains "the shared self-signed certificate: acme gets a new one first" "compose|--profile|acme|up|-d|--force-recreate|acme" \
  "$(docker_calls)"
cp "${WORK}/acme.crt" "${ACME_SSL}/ssl.crt"

# ACME gives no certificate with http, in Zebrunner CE and with an invalid ACME_ENABLED: acme does not run
acme_set STF_URL http://mcloud.example.com:443
reset_calls
output="$(zbr "" start)"
check_contains "ACME with http is reported" "ACME_ENABLED=true of .env needs an https STF_URL, the service acme does not run" "$output"
check_not_contains "ACME with http starts no acme" "acme" "$(docker_calls)"
acme_set STF_URL https://mcloud.example.com:443
zbr_env=(ZBR_INSTALLER=1)
reset_calls
output="$(zbr "" start)"
zbr_env=()
check_contains "ACME in Zebrunner CE is reported" "ACME_ENABLED=true of .env is not used in the MCloud of Zebrunner CE" "$output"
check_not_contains "ACME in Zebrunner CE starts no acme" "acme" "$(docker_calls)"
acme_set ACME_ENABLED yes
reset_calls
output="$(zbr "" start)"
check_contains "an invalid ACME_ENABLED is reported" "ACME_ENABLED of .env is 'yes', not true or false: the certificate is not renewed" "$output"
check_not_contains "an invalid ACME_ENABLED starts no acme" "acme" "$(docker_calls)"
acme_set ACME_ENABLED true

# the setup keeps the settings of ACME and goes on without a certificate: acme gets it at the start
mv "${ACME_SSL}/ssl.crt" "${ACME_SSL}/ssl.key" "$WORK/"
output="$(zbr "$(answers "" "" "" "" "")" setup)"
check "setup with ACME without a certificate" "0" "$?"
check_not_contains "setup with ACME does not ask for a certificate" "https needs the certificate" "$output"
check_contains "setup with ACME tells that acme gets the certificate" \
  "ACME_ENABLED=true of .env: the service acme gets the certificate of configuration/stf-proxy/ssl at ./zebrunner.sh start" "$output"
check "setup keeps the settings of ACME" "true:admin@example.com:route53" \
  "$(value .env ACME_ENABLED):$(value .env ACME_EMAIL):$(value .env ACME_DNS_PROVIDER)"
mv "${WORK}/ssl.crt" "${WORK}/ssl.key" "$ACME_SSL/"
zbr "" backup > /dev/null
check "backup copies acme.env" "same" "$(cmp -s "${MCLOUD}/acme.env" "${MCLOUD}/acme.env.bak" && echo same)"
check "the backup acme.env.bak is readable for its owner only" "-rw-------" "$(mode acme.env.bak)"
acme_set ACME_ENABLED false
reset_calls
zbr "" start > /dev/null
check "ACME off again starts no acme" "network|inspect|infra
compose|up|-d" "$(docker_calls)"
# the container acme of an earlier start (docker ps of the stub prints ${STUB_DIR}/project-dir) is removed without ACME:
# its settings would still replace the certificate of the user
echo acme > "${WORK}/project-dir"
reset_calls
output="$(zbr "" start)"
rm -f "${WORK}/project-dir"
check "ACME off removes the container acme of an earlier start" "network|inspect|infra
compose|--profile|acme|rm|-sf|acme
compose|up|-d" "$(docker_calls)"
check_contains "the removal of acme is reported" "ACME is off: the service acme of an earlier start is removed" "$output"

section "stf-proxy"
conf="$(cat "${MCLOUD}/configuration/stf-proxy/nginx.conf")"
# block <start>: the lines of a block of the nginx configuration from its first line to its end
block() {
  awk -v start="$1" 'index($0, start) { found = 1 } found { print } found && /^    }$/ { exit }' \
    "${MCLOUD}/configuration/stf-proxy/nginx.conf"
}
screen="$(block 'location ~ "^/d/')"
for location in 'location = /mcloud/metrics/grid' 'location = /mcloud/metrics/stf'; do
  check_contains "${location}: 404 without the metrics" "if (\$metrics_enabled = 0) {" "$(block "$location")"
  # shellcheck disable=SC2016 # the variables of nginx
  check_contains "${location}: the metrics token" 'if ($http_authorization != "Bearer $metrics_token") {' "$(block "$location")"
  check_contains "${location}: no header of the client" "proxy_pass_request_headers off;" "$(block "$location")"
done
screen_auth="$(block "location = /_screen_auth")"
check_not_contains "no list of the device hosts" "agent-hosts" "$conf"
self="$(block "location ~* ^/api/v1/nodes/self")"
check_contains "the record of a node for itself goes to stf-api" "set \$upstream_node_self stf-api:3000;" "$self"
check_contains "the record of a node for itself is limited per address" \
  "limit_req_zone \$binary_remote_addr zone=node_self:1m rate=30r/m;" "$conf"
check_contains "too many requests of the record of a node are 429" "limit_req_status 429;" "$self"
check_contains "the screens are allowed by stf-api" "auth_request /_screen_auth;" "$screen"
check_contains "the node gets the headers of the WebSocket only" "proxy_pass_request_headers off;" "$screen"
check_contains "the node gets no session cookie" 'proxy_set_header Cookie "";' "$screen"
check_contains "the node gets no access token" 'proxy_set_header Authorization "";' "$screen"
check_contains "the node gets no internal token" 'proxy_set_header X-Stf-Internal-Token "";' "$screen"
check_contains "the node gets the screen ticket of stf-api" \
  "auth_request_set \$screen_ticket \$upstream_http_x_mcloud_screen_ticket;" "$screen"
check_contains "the screen ticket goes to the node" "proxy_set_header X-MCloud-Screen-Ticket \$screen_ticket;" "$screen"
check_contains "the internal routes of the registry, the decisions about the grid and the screens are refused" \
  "return 403;" "$(block "location ~* ^/api/v1/zebrunner/(nodes|hub-auth|screen-auth) {")"
check "the node gets no X-Stf-* header" "" "$(grep -i 'proxy_set_header *X-Stf' <<< "$screen" | grep -v ' "";$')"
hub="$(block 'location  ~ ^/mcloud/wd/(.*)$ {')"
check_contains "the hub is for the users of an access token" "auth_request /_hub_auth/hub;" "$hub"
check_contains "the grid gets the secret of stf-proxy" "proxy_set_header        X-MCloud-Auth \$grid_auth_secret;" "$hub"
check_contains "the grid gets no Authorization of the client" 'proxy_set_header        Authorization "";' "$hub"
check_contains "the grid gets no Cookie of the client" 'proxy_set_header        Cookie "";' "$hub"
for location in 'location ~ ^/mcloud/playwright/' 'location ~ ^/mcloud/grid/admin/TerminateSessionServlet' \
  'location ~ ^/mcloud/grid/console' 'location ~ ^/mcloud/grid/admin/(?<grid_servlet>' 'location ~ ^/mcloud/grid/admin/MetricsServlet'; do
  check_contains "${location} is for the users of STF" "auth_request /_hub_auth/" "$(block "$location")"
  check_contains "${location}: the grid gets no Authorization of the client" 'Authorization "";' "$(block "$location")"
done
check_contains "the metrics are for an admin" "auth_request /_hub_auth/admin;" "$(block 'location ~ ^/mcloud/grid/admin/MetricsServlet')"
check_contains "the other paths of the grid are not for the users" "return 404;" "$(block 'location /mcloud {')"
check_contains "stf-api decides with the token and the cookie only" "proxy_pass_request_headers off;" "$(block 'location ~ ^/_hub_auth/')"
check_contains "the decision of stf-api" "proxy_pass http://\$upstream_screen_auth/api/v1/zebrunner/screen-auth;" "$screen_auth"
check_contains "stf-api gets the original URI" "proxy_set_header X-Original-URI \$request_uri;" "$screen_auth"
check_contains "stf-api gets the session cookie" "proxy_set_header Cookie \$http_cookie;" "$screen_auth"
check_contains "stf-api gets the access token" "proxy_set_header Authorization \$http_authorization;" "$screen_auth"
check_contains "stf-api gets no other header of the user" "proxy_pass_request_headers off;" "$screen_auth"
check_contains "the enrollment is limited per address" "limit_req_zone \$binary_remote_addr zone=node_enroll:1m rate=6r/m;" "$conf"
enroll="$(block "location ~* ^/api/v1/nodes/enroll")"
check_contains "the enrollment goes to stf-api" "set \$upstream_enroll stf-api:3000;" "$enroll"
check_contains "the burst of the enrollment" "limit_req zone=node_enroll burst=3 nodelay;" "$enroll"
check_contains "too many enrollments are 429" "limit_req_status 429;" "$enroll"
check "STF never gets the X-Forwarded-For or X-Real-IP of a client" "" \
  "$(grep -E 'proxy_add_x_forwarded_for|http_x_real_ip|http_x_forwarded_for' <<< "$conf")"
# the variables of nginx
# shellcheck disable=SC2016
check_contains "the scheme of STF is the one of a trusted proxy or of stf-proxy" 'map "$trusted_proxy:$http_x_forwarded_proto" $forwarded_proto {
    ~*^1:https$ https;
    ~*^1:http$ http;
    default $scheme;
  }' "$conf"
for location in 'location ~* ^/api/v1/nodes/self' 'location ~* ^/api/v1/nodes/enroll' 'location /auth/' 'location /api/' \
  'location /s/image/' 'location /s/apk/' 'location /s/ {' 'location /socket.io/' '    location / {'; do
  # the variables of nginx
  # shellcheck disable=SC2016
  check "${location}: X-Forwarded-Proto, X-Forwarded-For and X-Real-IP of stf-proxy" "3" \
    "$(block "$location" | grep -cE 'proxy_set_header +(X-Forwarded-Proto \$forwarded_proto|X-Forwarded-For \$remote_addr|X-Real-IP \$remote_addr);')"
done
for location in 'location  ~ ^/mcloud/wd/' 'location ~ ^/mcloud/playwright/' 'location ~ ^/mcloud/grid/admin/TerminateSessionServlet' \
  'location ~ ^/mcloud/grid/console' 'location ~ ^/mcloud/grid/admin/(?<grid_servlet>' 'location ~ ^/mcloud/grid/admin/MetricsServlet'; do
  # the variables of nginx
  # shellcheck disable=SC2016
  check "${location}: the grid gets the X-Forwarded-For and X-Real-IP of stf-proxy" "2" \
    "$(block "$location" | grep -cE 'proxy_set_header +(X-Forwarded-For \$remote_addr|X-Real-IP \$remote_addr);')"
done
MCLOUD="$ZBR_REPO"

section "disabled"
touch "${MCLOUD}/.disabled"
reset_calls
for command in start stop down backup restore version node-invite nodes; do
  check "${command} does nothing when disabled" "0:" "$(
    zbr "" "$command" > /dev/null
    echo "$?:$(calls docker)"
  )"
done
zbr "" shutdown > /dev/null
check "shutdown of a disabled copy removes .disabled only" "no:yes" \
  "$([[ -f "${MCLOUD}/.disabled" ]] && echo yes || echo no):$([[ -f "${MCLOUD}/.env" ]] && echo yes)"

section "shutdown"
# the backup of the settings (of the section backup and restore) and an archive of the database
for file in variables.env .env backup/settings.env configuration/stf-proxy/nginx.conf; do
  check "the backup ${file}.bak is there before the shutdown" "yes" "$([[ -f "${MCLOUD}/${file}.bak" ]] && echo yes)"
done
touch "${MCLOUD}/backup/rethinkdb.tar.gz"
mkdir -p "${MCLOUD}/backup/encrypted"
touch "${MCLOUD}/backup/encrypted/mcloud-host-20261201T000000Z.tar.age"
echo "AWS_ACCESS_KEY_ID=aws-key-id" > "${MCLOUD}/acme.env"
cp "${MCLOUD}/acme.env" "${MCLOUD}/acme.env.bak"
reset_calls
zbr_env=(SHUTDOWN_CONFIRMED=1)
output="$(zbr "" shutdown --help)"
check "shutdown --help succeeds" "0" "$?"
zbr "" shutdown -h > /dev/null
zbr_env=()
check "shutdown --help removes nothing, even confirmed" "yes:yes:" \
  "$([[ -f "${MCLOUD}/.env" ]] && echo yes):$([[ -f "${MCLOUD}/variables.env" ]] && echo yes):$(docker_calls)"
check_contains "shutdown --help explains the shutdown" "> ./zebrunner.sh shutdown" "$output"
zbr "n\n" shutdown > /dev/null
check "a declined shutdown keeps the settings" "yes:" "$([[ -f "${MCLOUD}/.env" ]] && echo yes):$(docker_calls)"
printf '%s\n' mcloud_stf-db-volume mcloud_stf-temp-volume > "${WORK}/volumes"
touch "${MCLOUD}/configuration/ca/ca-000000000000.pem" "${SSL}/ca.crt"
reset_calls
zbr_env=(SHUTDOWN_CONFIRMED=1)
zbr "" shutdown > /dev/null
zbr_env=()
rm -f "${WORK}/volumes"
check "shutdown removes the services and the volumes of the project" "compose|--profile|adb-relay|--profile|mdm|--profile|wireguard|--profile|acme|down
volume|rm|mcloud_stf-db-volume
volume|rm|mcloud_stf-temp-volume" "$(docker_calls | grep -v -e '^volume|inspect|' -e '^volume|ls|')"
for file in .env variables.env grid.env backup/settings.env configuration/stf-proxy/nginx.conf configuration/adb-relay/stf-token \
  configuration/stf-proxy/grid-auth.conf configuration/stf-proxy/nginx.conf.sha256 configuration/stf-proxy/trusted-proxies.conf \
  configuration/stf-proxy/nodes-grid.conf configuration/stf-proxy/metrics.conf; do
  check "shutdown removes ${file}" "no" "$([[ -e "${MCLOUD}/${file}" ]] && echo yes || echo no)"
done

for file in variables.env.bak .env.bak backup/settings.env.bak configuration/stf-proxy/nginx.conf.bak \
  configuration/stf-proxy/nginx.conf.sha256.bak; do
  check "shutdown removes the backup ${file}" "no" "$([[ -e "${MCLOUD}/${file}" ]] && echo yes || echo no)"
done
check "shutdown keeps the certificate of the user" "yes" "$([[ -f "${SSL}/ssl.crt" && -f "${SSL}/ssl.key" ]] && echo yes)"
check "shutdown removes the copy of the CA of the certificate" "" "$(find "${MCLOUD}/configuration/ca" -name 'ca-*.pem')"
check "shutdown keeps the CA of the user" "yes" "$([[ -f "${SSL}/ca.crt" ]] && echo yes)"
check "shutdown keeps the copies of the certificate of the user" "yes" \
  "$([[ -f "${SSL}/ssl.crt.bak" && -f "${SSL}/ssl.key.bak" ]] && echo yes)"
check "shutdown keeps the archive of the database" "yes" "$([[ -f "${MCLOUD}/backup/rethinkdb.tar.gz" ]] && echo yes)"
check "shutdown keeps the encrypted archives" "yes" \
  "$([[ -f "${MCLOUD}/backup/encrypted/mcloud-host-20261201T000000Z.tar.age" ]] && echo yes)"
check "shutdown keeps acme.env of the user and its copy" "yes" \
  "$([[ -f "${MCLOUD}/acme.env" && -f "${MCLOUD}/acme.env.bak" ]] && echo yes)"
check_contains "shutdown without settings" "Unable to erase as nothing is configured!" "$(zbr "" shutdown)"

finish

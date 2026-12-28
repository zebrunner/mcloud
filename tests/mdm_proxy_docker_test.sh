#!/bin/bash
# Tests of the MDM in nginx (README.md#mdm): the locations patch/mdm.sh writes for stf-proxy in the configuration
# ./zebrunner.sh setup writes, and the MQTT proxy, with stand-ins of stf-api, mcloud-mdm, NanoHUB and Headwind MDM (nginx
# too): the paths of the devices and of the nodes, the node token checked by stf-api and the enrollment token sent to
# mcloud-mdm, the paths of Headwind MDM, the admin UI, the addresses of the sites and a node on the server (stf-proxy in
# the network infra, as in docker-compose.yml). The containers have fixed names and use the ports 18093 and 18443 of the
# host.
source "$(dirname "$0")/lib.sh"

require_cmd docker
require_cmd openssl
docker info > /dev/null 2>&1 || skip "requires a running docker"
if [[ -n "$(docker ps -aq --filter name='^/mdm-proxy-test')" ]]; then
  skip "the containers of the test exist on this machine"
fi

MCLOUD="${WORK}/mcloud"
FAKE="${WORK}/fake"
URL="http://127.0.0.1:18093"
NGINX="nginx:$(sed -n 's/^TAG_NGINX=//p' "${REPO}/.env.original")"
copy_repo "$MCLOUD"
mkdir -p "$FAKE"
network_created=""
docker network inspect infra > /dev/null 2>&1 || network_created=1

# cleanup: removes the containers and the networks of the test
# the EXIT trap of tests/lib.sh runs it
# shellcheck disable=SC2329
cleanup() {
  docker rm -f mdm-proxy-test mdm-proxy-test-mqtt mdm-proxy-test-fake mdm-proxy-test-hmdm > /dev/null 2>&1
  docker network rm mdm-proxy-test > /dev/null 2>&1
  if [[ -n "$network_created" ]]; then
    docker network rm infra > /dev/null 2>&1
  fi
}

# http_code <path> [curl arguments...]: the HTTP status of a request to stf-proxy
http_code() {
  local path="$1"
  shift
  curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@" "${URL}${path}"
}

# body <path> [curl arguments...]: the answer of a request to stf-proxy
body() {
  local path="$1"
  shift
  curl -s --max-time 10 "$@" "${URL}${path}"
}

# server_call <curl arguments...>: curl of this server itself (a container in the network of the host) to stf-proxy:
# docker gives stf-proxy such a connection from the gateway of its network infra, as the calls of a node on the server
server_call() {
  docker run --rm --network host "$NGINX" curl -s --max-time 10 "$@"
}

# mqtt: what the MQTT proxy relays over TLS from the stand-in of Headwind MDM
mqtt() {
  openssl s_client -connect 127.0.0.1:18443 -quiet < /dev/null 2> /dev/null | head -n 1
}

# wait_for <seconds> <command...>: runs the command every second until it succeeds, fails after the timeout
# run_check runs it
# shellcheck disable=SC2329
wait_for() {
  local timeout="$1"
  local start="$SECONDS"
  shift
  until "$@" > /dev/null 2>&1; do
    if [[ $((SECONDS - start)) -ge "$timeout" ]]; then
      return 1
    fi
    sleep 1
  done
}

# write_mdm_of <addresses> <admin public> [<server node>]: the files of the MDM in the copy for these settings, by
# patch/mdm.sh
write_mdm_of() {
  (
    cd "$MCLOUD" || exit 1
    # shellcheck source=../patch/utility.sh
    source patch/utility.sh
    # shellcheck source=../patch/ui.sh
    source patch/ui.sh
    # shellcheck source=../patch/mdm.sh
    source patch/mdm.sh
    set_line .env "STF_URL=https://mcloud.example.com:443"
    set_line .env "MDM_ENABLED=true"
    set_line .env "MDM_SITE_ADDRESSES=$1"
    set_line .env "MDM_ADMIN_PUBLIC=$2"
    set_line .env "MDM_SERVER_NODE=${3:-false}"
    write_mdm > /dev/null
  )
}

section "the configuration"
if ! docker image inspect "$NGINX" > /dev/null 2>&1; then
  run_check "pull ${NGINX}" docker pull --quiet "$NGINX"
fi
# the answers: protocol, host, port, the admin, the sign-in, no start
printf 'http\nlocalhost\n18093\ny\n\n\ny\n\nn\n' | /bin/bash "${MCLOUD}/zebrunner.sh" setup > /dev/null 2>&1
write_mdm_of "0.0.0.0/0,::/0" false
TOKEN="$(sed -n 's/^MDM_ENROLL_TOKEN=//p' "${MCLOUD}/mdm.env")"
ADMIN_TOKEN="$(sed -n 's/^MDM_ADMIN_TOKEN=//p' "${MCLOUD}/mdm.env")"
check "the enrollment token is generated" "48" "${#TOKEN}"
mkdir -p "${MCLOUD}/configuration/stf-proxy/ssl"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=localhost" -keyout "${MCLOUD}/configuration/stf-proxy/ssl/ssl.key" \
  -out "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt" > /dev/null 2>&1
proxy_volumes=(-v "${MCLOUD}/configuration/stf-proxy/nginx.conf:/etc/nginx/nginx.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/grid-auth.conf:/etc/nginx/grid-auth.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/trusted-proxies.conf:/etc/nginx/trusted-proxies.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/nodes-grid.conf:/etc/nginx/nodes-grid.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/metrics.conf:/etc/nginx/metrics.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/mdm:/etc/nginx/mdm:ro")
mqtt_volumes=(-v "${MCLOUD}/configuration/mdm/mqtt.conf:/etc/nginx/nginx.conf:ro"
  -v "${MCLOUD}/configuration/stf-proxy/ssl:/etc/nginx/ssl:ro")

section "the stand-ins"
# stf-api: a node with the token good-node (the label node-a in X-MCloud-Node), a node of an stf without that header
# (old-stf-node), an admin of STF with the token admin-token; mcloud-mdm, NanoHUB: what they get
# shellcheck disable=SC2016 # the variables of nginx
printf '%s\n' 'events {}' 'http {' \
  '  map $http_authorization $node_label { "Bearer good-node" node-a; default ""; }' \
  '  map $http_x_mcloud_node $echo_node { "" ""; default " node=[$http_x_mcloud_node]"; }' \
  '  server {' '    listen 3000;' \
  '    location = /api/v1/nodes/self {' \
  '      if ($http_authorization !~ "^Bearer (good-node|old-stf-node)$") { return 401; }' \
  '      add_header X-MCloud-Node $node_label always;' \
  '      return 200 "{}";' \
  '    }' \
  '    location = /api/v1/zebrunner/hub-auth {' \
  '      if ($http_authorization != "Bearer admin-token") { return 401; }' \
  '      if ($arg_scope != "admin") { return 403; }' \
  '      return 204;' \
  '    }' \
  '    location / { default_type text/plain; return 200 "stf $request_uri\n"; }' \
  '  }' \
  '  server { listen 8080; location / { default_type text/plain;' \
  '    if ($arg_echo = forwarded) { return 200 "mdm xfp=[$http_x_forwarded_proto] xff=[$http_x_forwarded_for] xri=[$http_x_real_ip]\n"; }' \
  '    return 200 "mdm $request_method $request_uri authorization=[$http_authorization]$echo_node\n"; } }' \
  '  server { listen 8081; location / { default_type text/plain; return 200 "admin $request_uri host=[$http_host] authorization=[$http_authorization]\n"; } }' \
  '  server { listen 9004; location / { default_type text/plain;' \
  '    if ($arg_echo = forwarded) { return 200 "nanohub xfp=[$http_x_forwarded_proto] xff=[$http_x_forwarded_for] xri=[$http_x_real_ip]\n"; }' \
  '    return 200 "nanohub $request_method $request_uri\n"; } }' \
  '}' 'stream { server { listen 1883; return "mqtt of mcloud-mdm\n"; } }' > "${FAKE}/nginx.conf"
# Headwind MDM: its HTTP and its MQTT
# shellcheck disable=SC2016
printf '%s\n' 'events {}' \
  'http { server { listen 8080; location / { default_type text/plain; return 200 "hmdm $request_method $request_uri\n"; } } }' \
  'stream { server { listen 31000; return "mqtt of hmdm\n"; } }' > "${FAKE}/hmdm.conf"
docker network create mdm-proxy-test > /dev/null
run_check "the stand-ins of stf-api, mcloud-mdm and NanoHUB" docker run -d --name mdm-proxy-test-fake --network mdm-proxy-test \
  --network-alias stf-api --network-alias stf-app --network-alias mcloud-mdm --network-alias mcloud-mdm-nanohub \
  -v "${FAKE}/nginx.conf:/etc/nginx/nginx.conf:ro" "$NGINX"
run_check "the stand-in of Headwind MDM" docker run -d --name mdm-proxy-test-hmdm --network mdm-proxy-test \
  --network-alias mcloud-mdm-hmdm -v "${FAKE}/hmdm.conf:/etc/nginx/nginx.conf:ro" "$NGINX"
run_check "nginx -t of stf-proxy with the MDM" docker run --rm --network mdm-proxy-test "${proxy_volumes[@]}" "$NGINX" nginx -t
# in infra first, as in docker-compose.yml: the network of its published port
docker network inspect infra > /dev/null 2>&1 || docker network create infra > /dev/null
run_check "stf-proxy" docker create --name mdm-proxy-test --network infra -p 127.0.0.1:18093:80 "${proxy_volumes[@]}" "$NGINX"
run_check "stf-proxy in the network of the stand-ins" docker network connect mdm-proxy-test mdm-proxy-test
run_check "stf-proxy starts" docker start mdm-proxy-test
run_check "the MQTT proxy" docker run -d --name mdm-proxy-test-mqtt --network mdm-proxy-test -p 127.0.0.1:18443:31443 \
  "${mqtt_volumes[@]}" "$NGINX"
run_check "stf-proxy answers" wait_for 30 curl -sf --max-time 2 "${URL}/scep"

section "the devices"
check "/mdm is NanoHUB" "nanohub PUT /mdm" "$(body /mdm -X PUT)"
check "/checkin is NanoHUB" "nanohub PUT /checkin" "$(body /checkin -X PUT)"
check "/mdm/ is not NanoHUB" "no" "$(body /mdm/x | grep -q nanohub && echo yes || echo no)"
check "/scep is mcloud-mdm, without a token" "mdm GET /scep?operation=GetCACert authorization=[]" \
  "$(body '/scep?operation=GetCACert' -H 'Authorization: Bearer good-node')"
check "the agent APK is mcloud-mdm" "mdm GET /android/agent.apk authorization=[]" "$(body /android/agent.apk)"

section "the nodes"
check "no node token: 401" "401" "$(http_code '/mdm/enroll?udid=u1')"
check "a wrong node token: 401" "401" "$(http_code '/mdm/enroll?udid=u1' -H 'Authorization: Bearer bad')"
check "a node: mcloud-mdm gets the enrollment token, not the node token" \
  "mdm GET /mdm/enroll?udid=u1 authorization=[Bearer ${TOKEN}] node=[node-a]" "$(body '/mdm/enroll?udid=u1' -H 'Authorization: Bearer good-node')"
for path in '/mdm/status?udid=u1' '/android/enroll?serial=s1' '/android/status?serial=s1' '/android/release?serial=s1'; do
  check "${path%%\?*} for a node" "mdm GET ${path} authorization=[Bearer ${TOKEN}] node=[node-a]" \
    "$(body "$path" -H 'Authorization: Bearer good-node')"
  check "${path%%\?*} without a node token: 401" "401" "$(http_code "$path")"
done
check "the release of an iOS device for a node" "mdm POST /mdm/release?udid=u1 authorization=[Bearer ${TOKEN}] node=[node-a]" \
  "$(body '/mdm/release?udid=u1' -X POST -H 'Authorization: Bearer good-node')"
check "the node is the one of stf-api, never the one of the client" \
  "mdm GET /mdm/status?udid=u1 authorization=[Bearer ${TOKEN}] node=[node-a]" \
  "$(body '/mdm/status?udid=u1' -H 'Authorization: Bearer good-node' -H 'X-MCloud-Node: node-b')"
check "an stf without X-MCloud-Node: no node, the one of the client dropped (mcloud-mdm refuses then)" \
  "mdm GET /mdm/status?udid=u1 authorization=[Bearer ${TOKEN}]" \
  "$(body '/mdm/status?udid=u1' -H 'Authorization: Bearer old-stf-node' -H 'X-MCloud-Node: node-b')"

section "the forwarding headers"
forged=(-H 'X-Forwarded-For: 203.0.113.77' -H 'X-Real-IP: 203.0.113.78' -H 'X-Forwarded-Proto: https')
for path in '/mdm/status?udid=u1&echo=forwarded' '/scep?echo=forwarded' '/mdm?echo=forwarded'; do
  answer="$(body "$path" -H 'Authorization: Bearer good-node' "${forged[@]}")"
  check_contains "${path%%\?*}: the scheme of stf-proxy, not the one of the client" "xfp=[http]" "$answer"
  check_not_contains "${path%%\?*}: the addresses of the client are ignored" "203.0.113.7" "$answer"
  client="$(sed -n 's/.* xff=\[\([^]]*\)\].*/\1/p' <<< "$answer")"
  check "${path%%\?*}: X-Real-IP is the address of the connection, as X-Forwarded-For" "yes" \
    "$([[ -n "$client" && "$answer" == *"xri=[${client}]"* ]] && echo yes)"
done
# a trusted proxy in front (every address here, so the one of the host): its X-Forwarded-For and X-Forwarded-Proto
# shellcheck disable=SC2016 # the variables of nginx
printf '%s\n' 'set_real_ip_from 0.0.0.0/0;' 'set_real_ip_from ::/0;' \
  'geo $realip_remote_addr $trusted_proxy { default 0; 0.0.0.0/0 1; ::/0 1; }' \
  > "${MCLOUD}/configuration/stf-proxy/trusted-proxies.conf"
run_check "stf-proxy reads the trusted proxies" docker exec mdm-proxy-test nginx -s reload
sleep 1
check "a trusted proxy in front gives the scheme and its X-Forwarded-For the address of the client" \
  "mdm xfp=[https] xff=[203.0.113.77] xri=[203.0.113.77]" \
  "$(body '/mdm/status?udid=u1&echo=forwarded' -H 'Authorization: Bearer good-node' "${forged[@]}")"
# shellcheck disable=SC2016
printf '%s\n' 'geo $realip_remote_addr $trusted_proxy { default 0; }' > "${MCLOUD}/configuration/stf-proxy/trusted-proxies.conf"
run_check "stf-proxy without trusted proxies again" docker exec mdm-proxy-test nginx -s reload
sleep 1

section "Headwind MDM"
# the gateway of mcloud-mdm gets the URI as the agent sent and signed it (the prefix too)
check "the configuration of an agent goes to the gateway of mcloud-mdm" "mdm POST /hmdm/rest/public/sync/configuration/s1 authorization=[]" \
  "$(body /hmdm/rest/public/sync/configuration/s1 -X POST)"
check "the device info" "mdm POST /hmdm/rest/public/sync/info authorization=[]" "$(body /hmdm/rest/public/sync/info -X POST)"
check "the log of an agent" "mdm POST /hmdm/rest/plugins/devicelog/log/list/s1 authorization=[]" \
  "$(body /hmdm/rest/plugins/devicelog/log/list/s1 -X POST)"
check "a file of a configuration, the URI as sent" "mdm GET /hmdm/files/agent%20x.apk?v=1 authorization=[]" \
  "$(body '/hmdm/files/agent%20x.apk?v=1')"
for path in /hmdm/ /hmdm/rest/public/jwt/login /hmdm/rest/private/devices/search /hmdm/files/a/b /hmdm/rest/public/sync/x/y; do
  check "${path} is not published" "404" "$(http_code "$path")"
done

section "the admin UI"
check "not published by default" "404" "$(http_code /mcloud/mdm/)"
write_mdm_of "0.0.0.0/0,::/0" true
run_check "stf-proxy reads the new locations" docker exec mdm-proxy-test nginx -s reload
sleep 1
check "MDM_ADMIN_PUBLIC=true: a user without a sign-in goes to the sign-in of STF" "302" "$(http_code /mcloud/mdm/)"
check "an admin of STF gets the UI, with the host of the browser" "admin /api/state host=[127.0.0.1:18093] authorization=[Bearer ${ADMIN_TOKEN}]" \
  "$(body /mcloud/mdm/api/state -H 'Authorization: Bearer admin-token')"
check "/mcloud/mdm goes to /mcloud/mdm/" "302" "$(http_code /mcloud/mdm)"

section "MQTT over TLS"
check "MQTT over TLS goes to the MQTT proxy of mcloud-mdm, not to the broker of Headwind MDM" "mqtt of mcloud-mdm" "$(mqtt)"

section "the addresses of the sites"
write_mdm_of "203.0.113.10" false
run_check "stf-proxy reads the new locations" docker exec mdm-proxy-test nginx -s reload
run_check "the MQTT proxy reads its new configuration" docker exec mdm-proxy-test-mqtt nginx -s reload
sleep 1
for path in /mdm /checkin /scep /android/agent.apk '/mdm/enroll?udid=u1' /hmdm/rest/public/sync/info; do
  check "${path%%\?*} is refused to another address" "403" "$(http_code "$path" -H 'Authorization: Bearer good-node')"
done
check "MQTT is refused to another address" "" "$(mqtt)"
check "STF is not changed" "stf /" "$(body /)"

section "a node on the server"
check "MDM_SERVER_NODE=false: a call of this server is refused" "403" \
  "$(server_call -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer good-node' "${URL}/mdm/status?udid=u1")"
write_mdm_of "203.0.113.10" false true
gateway="$(docker network inspect infra --format '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | cut -d ' ' -f 1)"
# the variable of nginx in a sed program
# shellcheck disable=SC2016
check_contains "the paths of the nodes take the gateway of infra" "  ${gateway} 1;" \
  "$(sed -n '/^geo \$mdm_node_site {/,/^}/p' "${MCLOUD}/configuration/stf-proxy/mdm/http-mdm.conf")"
run_check "stf-proxy reads the new locations" docker exec mdm-proxy-test nginx -s reload
sleep 1
for path in '/mdm/status?udid=u1' '/android/enroll?serial=s1' '/android/release?serial=s1'; do
  check "${path%%\?*} for the node on the server" "mdm GET ${path} authorization=[Bearer ${TOKEN}] node=[node-a]" \
    "$(server_call -H 'Authorization: Bearer good-node' "${URL}${path}")"
done
check "the node on the server gets the agent APK" "mdm GET /android/agent.apk authorization=[]" "$(server_call "${URL}/android/agent.apk")"
check "the node token is still checked" "401" "$(server_call -o /dev/null -w '%{http_code}' "${URL}/mdm/status?udid=u1")"
for path in /mdm /checkin /scep /hmdm/rest/public/sync/info; do
  check "${path}, a path of the devices, is refused to the server" "403" \
    "$(server_call -o /dev/null -w '%{http_code}' -X POST "${URL}${path}")"
done
check "another address is refused to the paths of the nodes" "403" \
  "$(docker run --rm --network mdm-proxy-test "$NGINX" curl -s -o /dev/null -w '%{http_code}' --max-time 10 \
    -H 'Authorization: Bearer good-node' 'http://mdm-proxy-test/mdm/status?udid=u1')"

finish

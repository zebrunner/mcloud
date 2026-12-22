#!/bin/bash
# Tests of adb-relay in docker: the auto mode (ADB_RELAY=true) with a fake STF API (the devices of the enrolled nodes) on
# the port of stf-proxy of the host and a stand-in node in a docker network; the sessions through the relay, the
# reload when the devices change (an open session goes on), the limit of the connections of one client address and the
# functions of adb-relay.sh with the bash and the mawk of the nginx image. The containers have fixed names and use the ports 17400-17499 and 18082 of the host.
source "$(dirname "$0")/lib.sh"

require_cmd docker
docker info > /dev/null 2>&1 || skip "requires a running docker"
docker compose version > /dev/null 2>&1 || skip "requires docker compose"
if [[ -n "$(docker ps -aq --filter name='^/(adb-relay|adb-relay-test-api|adb-relay-test-host|adb-relay-test-other)$')" ]]; then
  skip "the containers of adb-relay exist on this machine"
fi

MCLOUD="${WORK}/mcloud"
API="${WORK}/api"
TAG_NGINX="$(sed -n 's/^TAG_NGINX=//p' "${REPO}/.env.original")"
NGINX="nginx:${TAG_NGINX}"
copy_repo "$MCLOUD"
mkdir -p "$API"
network_created=""
docker network inspect infra > /dev/null 2>&1 || network_created=1

# cleanup: removes the containers and the networks of the test
# the EXIT trap of tests/lib.sh runs it
# shellcheck disable=SC2329
cleanup() {
  docker rm -f adb-relay-test-api adb-relay-test-host adb-relay-test-client adb-relay-test-other > /dev/null 2>&1
  if [[ -f "${MCLOUD}/.env" ]]; then
    (cd "$MCLOUD" && docker compose --profile adb-relay down > /dev/null 2>&1)
  fi
  docker network rm adb-relay-test > /dev/null 2>&1
  if [[ -n "$network_created" ]]; then
    docker network rm infra > /dev/null 2>&1
  fi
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

# relay_log_has <text>: the log of adb-relay has the text
# shellcheck disable=SC2329 # called through wait_for
relay_log_has() {
  docker logs adb-relay 2>&1 | grep -qF "$1"
}

# talk <port> <text>: sends a line to a port of the host through the relay, prints the answer of the node
talk() {
  docker run --rm --network host "$NGINX" bash -c \
    "exec 3<> /dev/tcp/127.0.0.1/$1 && echo '$2' >&3 && timeout 5 head -1 <&3" 2>&1
}

# devices <device...>: the answer of the fake STF API (GET /api/v1/nodes/relay), a device is
# <serial>:<address of its node>:<connect port>, of the node lab-1
devices() {
  local device serial address connect sep=""
  {
    printf '{"success":true,"devices":['
    for device in "$@"; do
      IFS=':' read -r serial address connect <<< "$device"
      printf '%s{"serial":"%s","label":"lab-1","address":"%s","connectPort":%s}' "$sep" "$serial" "$address" "$connect"
      sep=","
    done
    printf ']}\n'
  } > "${API}/devices.json.new"
  # in place: the bind mount of the fake API keeps the file
  cat "${API}/devices.json.new" > "${API}/devices.json"
}

section "the stand-ins"
if ! docker image inspect "$NGINX" > /dev/null 2>&1; then
  run_check "pull ${NGINX}" docker pull --quiet "$NGINX"
fi
docker network create adb-relay-test > /dev/null
# the node: every port answers the lines it gets with the port in front
# shellcheck disable=SC2016 # a perl program
run_check "a node" docker run -d --name adb-relay-test-host --network adb-relay-test "$NGINX" perl -MIO::Socket::INET -e '
  for my $port (17401, 17411, 17421) {
    next if fork;
    my $server = IO::Socket::INET->new(LocalPort => $port, Listen => 5, ReuseAddr => 1) or die $!;
    while (my $client = $server->accept) {
      next if fork;
      $client->autoflush(1);
      while (<$client>) {
        # the PROXY protocol header of the relay goes to the log of the node
        if (/^PROXY /) { print STDERR "$port $_"; next }
        print $client "$port $_";
      }
      exit;
    }
  }
  sleep;'
host="$(docker inspect --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' adb-relay-test-host)"
check_contains "the node has an address" "." "$host"
# the fake STF API on the port of stf-proxy (STF_PORT), with the access token test-token only
cat > "${API}/nginx.conf" << 'EOF'
events {}
http {
  server {
    listen 18082;
    location = /api/v1/nodes/relay {
      if ($http_authorization != "Bearer test-token") {
        return 401 '{"success":false,"description":"Bad Credentials"}';
      }
      default_type application/json;
      alias /data/devices.json;
    }
  }
}
EOF
# absent: a device of STF that is not connected, its node refuses the port
devices "old:${host}:17401" "new:${host}:17411" "absent:${host}:17431" "loop:127.0.0.1:17440" \
  "out:${host}:17600"
# published like stf-proxy: adb-relay reads it on 127.0.0.1 of the network of the host
run_check "the fake STF API" docker run -d --name adb-relay-test-api --network adb-relay-test -p 18082:18082 -v "${API}:/data:ro" \
  -v "${API}/nginx.conf:/etc/nginx/nginx.conf:ro" "$NGINX"

section "the auto mode"
cp "${REPO}/.env.original" "${MCLOUD}/.env"
cp "${REPO}/variables.env.original" "${MCLOUD}/variables.env"
sed -i.orig -e "s|^STF_PORT=.*|STF_PORT=18082|" -e "s|^STF_URL=.*|STF_URL=http://localhost:18082|" \
  -e "s|^ADB_RELAY=.*|ADB_RELAY=true|" \
  -e "s|^ADB_RELAY_PORTS=.*|ADB_RELAY_PORTS=17400-17499|" -e "s|^ADB_RELAY_SYNC_SECONDS=.*|ADB_RELAY_SYNC_SECONDS=2|" \
  "${MCLOUD}/.env"
# the token file of ./zebrunner.sh start, STF_TOKEN of variables.env
(umask 077 && echo test-token > "${MCLOUD}/configuration/adb-relay/stf-token")
run_check "adb-relay starts" bash -c "cd '${MCLOUD}' && docker compose --profile adb-relay up -d adb-relay"
run_check "adb-relay reads the devices of the nodes" wait_for 60 relay_log_has "Android devices of the nodes relayed: 3."
log="$(docker logs adb-relay 2>&1)"
check_contains "a device: connectPort at the address of its node" \
  "Relays the remote debug port 17401 of the device old of the node lab-1 to ${host}:17401." "$log"
check_contains "another device" "Relays the remote debug port 17411 of the device new of the node lab-1 to ${host}:17411." "$log"
check_contains "a loopback address of a node is skipped" "the address 127.0.0.1 of its node is not one to relay to" "$log"
check_contains "a port out of ADB_RELAY_PORTS is skipped" "Skips the remote debug port 17600 of the device out" "$log"
check "the remote debug port of a device" "17401 hi" "$(talk 17401 hi)"
check_contains "the node gets the address of the client in a PROXY protocol header" "17401 PROXY TCP4 127.0.0.1 " \
  "$(docker logs adb-relay-test-host 2>&1)"
check "the remote debug port of another device" "17411 hi" "$(talk 17411 hi)"
check_contains "an absent device is relayed too" "Relays the remote debug port 17431 of the device absent of the node lab-1 to ${host}:17431." "$log"
check_not_contains "the port of the absent device reaches no device" "17431 hi" "$(talk 17431 hi)"
check_contains "the node refuses the port of the absent device (502 of the relay)" "17431 -> ${host}:17431 502" \
  "$(docker logs adb-relay 2>&1)"
run_check "adb-relay is healthy" wait_for 60 \
  bash -c "test \"\$(docker inspect --format '{{.State.Health.Status}}' adb-relay)\" == healthy"

section "a change of the devices"
# an adb session: a line, a pause over the reload, another line
docker run -d --name adb-relay-test-client --network host "$NGINX" bash -c \
  'exec 3<> /dev/tcp/127.0.0.1/17401 && echo one >&3 && timeout 5 head -1 <&3 && sleep 8 && echo two >&3 && timeout 5 head -1 <&3' \
  > /dev/null
sleep 2
devices "old:${host}:17401" "added:${host}:17421"
run_check "adb-relay reloads with the devices of the nodes" wait_for 30 relay_log_has \
  "Relays the remote debug port 17421 of the device added of the node lab-1 to ${host}:17421."
check "the added device" "17421 hi" "$(talk 17421 hi)"
check_contains "a device removed from STF is not relayed" "Connection refused" "$(talk 17411 hi)"
docker wait adb-relay-test-client > /dev/null
check "an open session goes on over the reload" "17401 one
17401 two" "$(docker logs adb-relay-test-client 2>&1)"

section "errors of the STF API"
# in place, as ./zebrunner.sh start writes it
echo wrong > "${MCLOUD}/configuration/adb-relay/stf-token"
run_check "a refused token is logged" wait_for 30 relay_log_has "The STF API http://127.0.0.1:18082 failed, the relay keeps its devices"
check "the relay keeps its devices" "17421 hi" "$(talk 17421 hi)"
echo test-token > "${MCLOUD}/configuration/adb-relay/stf-token"
run_check "a new token is read on the next sync" wait_for 30 relay_log_has "The STF API http://127.0.0.1:18082 answers with the devices again."
check "the relay has no other secret of MCloud" "" \
  "$(docker inspect --format '{{range .Mounts}}{{.Source}} {{end}}' adb-relay | tr ' ' '\n' | grep variables.env)"

section "the connections of one client address"
# another address of the server: its connections are another client of the relay
other_address="$(docker run --rm --network host "$NGINX" hostname -I 2> /dev/null | tr ' ' '\n' |
  grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | grep -v '^127\.' | head -1)"
sed -i.orig -e "s|^ADB_RELAY_CLIENT_CONNECTIONS=.*|ADB_RELAY_CLIENT_CONNECTIONS=2|" "${MCLOUD}/.env"
run_check "adb-relay with 2 connections of one client address" \
  bash -c "cd '${MCLOUD}' && docker compose --profile adb-relay up -d adb-relay"
run_check "adb-relay relays the devices again" wait_for 60 relay_log_has "Android devices of the nodes relayed: 2."
check_contains "the log names the limit" "the connections of one client address at a time: 2." "$(docker logs adb-relay 2>&1)"
# two sessions of 127.0.0.1 stay open (two ports, one limit), a third one of 127.0.0.1 is closed by the relay before the
# node, another address gets its own sessions, a session of 127.0.0.1 again once one of its sessions ended
# shellcheck disable=SC2016 # a script of bash in the container
answers="$(docker run --rm --network host -e OTHER="$other_address" "$NGINX" bash -c '
  # a write to the closed connection
  trap "" PIPE
  exec 3<> /dev/tcp/127.0.0.1/17401 && echo one >&3 && timeout 5 head -1 <&3
  exec 4<> /dev/tcp/127.0.0.1/17421 && echo two >&4 && timeout 5 head -1 <&4
  exec 5<> /dev/tcp/127.0.0.1/17401 && { echo three >&5; } 2> /dev/null; echo "third=[$(timeout 5 head -1 <&5 2> /dev/null)]"
  exec 5>&-
  if [[ -n "$OTHER" ]]; then
    exec 6<> "/dev/tcp/${OTHER}/17401" && echo other >&6 && timeout 5 head -1 <&6
    exec 7<> "/dev/tcp/${OTHER}/17421" && echo other >&7 && timeout 5 head -1 <&7
  fi
  exec 3>&-
  sleep 1
  exec 8<> /dev/tcp/127.0.0.1/17401 && echo again >&8 && timeout 5 head -1 <&8' 2>&1)"
check "the first two connections of a client address go to the node" "17401 one
17421 two" "$(sed -n '1,2p' <<< "$answers")"
check "the next connection of that address is closed by the relay" "third=[]" "$(sed -n '3p' <<< "$answers")"
check_contains "the relay logs the refused connection (503)" "127.0.0.1 [" "$(docker logs adb-relay 2>&1 | grep ' 503 ')"
check_contains "the relay logs the limit" 'limiting connections by zone "adb_relay_clients"' "$(docker logs adb-relay 2>&1)"
check "a connection of that address once one of its sessions ended" "17401 again" "$(tail -n 1 <<< "$answers")"
if [[ -z "$other_address" ]]; then
  skip_check "another client address is not limited by the first one" "the network of the host has no IPv4 address but the loopback"
else
  check "another client address is not limited by the first one" "17401 other
17421 other" "$(sed -n '4,5p' <<< "$answers")"
  check_contains "the limit is per the address the relay sees, the one it gives the node" "17401 PROXY TCP4 ${other_address} " \
    "$(docker logs adb-relay-test-host 2>&1)"
fi
sed -i.orig -e "s|^ADB_RELAY_CLIENT_CONNECTIONS=.*|ADB_RELAY_CLIENT_CONNECTIONS=64|" "${MCLOUD}/.env"

section "without the auto mode"
# ./zebrunner.sh starts adb-relay with ADB_RELAY=true only; a container started otherwise relays nothing
sed -i.orig "s|^ADB_RELAY=.*|ADB_RELAY=false|" "${MCLOUD}/.env"
run_check "adb-relay starts again without the auto mode" \
  bash -c "cd '${MCLOUD}' && docker compose --profile adb-relay up -d adb-relay"
run_check "adb-relay is healthy without the auto mode" wait_for 60 \
  bash -c "test \"\$(docker inspect --format '{{.State.Health.Status}}' adb-relay)\" == healthy"
check_contains "no device of STF without the auto mode" "Connection refused" "$(talk 17401 hi)"
check_contains "the log says so" "ADB_RELAY is 'false', not true: no device is relayed." "$(docker logs adb-relay 2>&1)"
check_not_contains "no sync without the auto mode" "Android devices of the nodes" "$(docker logs adb-relay 2>&1)"

section "the addresses of ADB_RELAY_ADDRESSES"
# another program of the server on the port of a device at another address of the server, like the published port of a
# device of a node on the server itself (README.md#devices-on-the-mcloud-server)
if [[ -z "$other_address" ]]; then
  skip_check "the relay on its addresses only" "the network of the host has no IPv4 address but the loopback"
else
  # shellcheck disable=SC2016 # a perl program
  run_check "another program on ${other_address}:17401" docker run -d --name adb-relay-test-other --network host "$NGINX" \
    perl -MIO::Socket::INET -e '
      my $server = IO::Socket::INET->new(LocalAddr => $ARGV[0], LocalPort => 17401, Listen => 5, ReuseAddr => 1) or die $!;
      while (my $client = $server->accept) { print $client "other\n"; close $client }' "$other_address"
  devices "old:${host}:17401"
  sed -i.orig -e "s|^ADB_RELAY=.*|ADB_RELAY=true|" "${MCLOUD}/.env"
  run_check "adb-relay on every address" bash -c "cd '${MCLOUD}' && docker compose --profile adb-relay up -d adb-relay"
  run_check "adb-relay reads the devices on every address" wait_for 60 relay_log_has "Android devices of the nodes relayed: 0."
  check_contains "on every address the port of the other program is skipped" \
    "Skips the remote debug port 17401 of the device old of the node lab-1 (${host}): the port is in use by another program of this server." \
    "$(docker logs adb-relay 2>&1)"
  sed -i.orig -e "s|^ADB_RELAY_ADDRESSES=.*|ADB_RELAY_ADDRESSES=127.0.0.1|" "${MCLOUD}/.env"
  run_check "adb-relay on 127.0.0.1 only" bash -c "cd '${MCLOUD}' && docker compose --profile adb-relay up -d adb-relay"
  run_check "adb-relay relays the port on its address" wait_for 60 relay_log_has \
    "Relays the remote debug port 17401 of the device old of the node lab-1 to ${host}:17401."
  check_contains "the log names the addresses" "on 127.0.0.1, read every 2 seconds" "$(docker logs adb-relay 2>&1)"
  check "the relay on its address" "17401 hi" "$(talk 17401 hi)"
  check "the other program keeps its address" "other" "$(docker run --rm --network host "$NGINX" bash -c \
    "exec 3<> /dev/tcp/${other_address}/17401 && timeout 5 head -1 <&3" 2>&1)"
  docker rm -f adb-relay-test-other > /dev/null 2>&1
  sed -i.orig -e "s|^ADB_RELAY_ADDRESSES=.*|ADB_RELAY_ADDRESSES=|" "${MCLOUD}/.env"
fi

section "adb-relay.sh in the image"
run_check "the tests of adb-relay.sh with the bash and the mawk of the image" \
  docker run --rm -v "${REPO}:/repo:ro" "$NGINX" bash /repo/tests/adb_relay_test.sh

section "the end"
(cd "$MCLOUD" && docker compose --profile adb-relay down > /dev/null 2>&1)
check "adb-relay is removed" "" "$(docker ps -aq --filter name='^/adb-relay$')"

finish

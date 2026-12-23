#!/bin/bash
# Tests of configuration/adb-relay/adb-relay.sh, the entrypoint of adb-relay: the devices of answers of the STF API
# (GET /api/v1/nodes/relay, the devices of the enrolled nodes), what the relay does with them, its servers of nginx and
# the sync; curl and nginx are stubs (the container itself is checked by tests/adb_relay_docker_test.sh).
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1
# shellcheck source=../configuration/adb-relay/adb-relay.sh
source configuration/adb-relay/adb-relay.sh

# an answer of the STF API, pretty-printed, with the escapes of JSON and a field more
PRETTY='{
  "success": true,
  "devices": [
    {
      "serial": "emulator-5554",
      "label": "lab-1",
      "address": "192.168.77.2",
      "connectPort": 7405,
      "present": true
    },
    {
      "serial": "R58M\"x",
      "label": "lab\/2",
      "address": "agent1.lan",
      "connectPort": 7461
    }
  ]
}'
# an answer on one line, a device without connectPort
COMPACT="$(printf '%s' '{"success":true,"devices":[{"serial":"a","label":"lab-1","address":"192.168.77.2",' \
  '"connectPort":7420},{"serial":"b","label":"lab-3","address":"192.168.77.3","connectPort":null}]}')"

# device <serial> <label> <address> <connectPort>: a line of devices_of_json
device() {
  echo "$1|$2|$3|$4"
}

section "devices of the STF API"
check "a pretty-printed answer: the device lines, the escapes of JSON" "emulator-5554|lab-1|192.168.77.2|7405
R58M_x|lab_2|agent1.lan|7461" "$(devices_of_json <<< "$PRETTY")"
check "an answer on one line" "a|lab-1|192.168.77.2|7420
b|lab-3|192.168.77.3|null" "$(devices_of_json <<< "$COMPACT")"
check "no device" "0:" "$(
  devices="$(devices_of_json <<< '{"success":true,"devices":[]}')"
  echo "$?:${devices}"
)"
check "an answer without devices fails" "1:" "$(
  devices="$(devices_of_json <<< '{"success":false}')"
  echo "$?:${devices}"
)"
check "an answer that is not JSON fails" "1" "$(
  devices_of_json <<< '<html>502 Bad Gateway</html>' > /dev/null
  echo "$?"
)"
check "a cut answer fails" "1" "$(
  devices_of_json <<< '{"devices":[{"serial":"a' > /dev/null
  echo "$?"
)"
check "the devices of another key are not the devices" "" \
  "$(devices_of_json <<< '{"other":{"devices":[{"serial":"x","address":"10.0.0.1"}]},"devices":[]}')"
check "a separator in the address is escaped" "x|n|10.0.0.1%7C7400|7401" \
  "$(devices_of_json <<< '{"devices":[{"serial":"x","label":"n","address":"10.0.0.1|7400","connectPort":7401}]}')"

section "what the relay does"
check "the registered address of the node and connectPort" "relay|7405|192.168.77.2|emulator-5554|lab-1
relay|7461|agent1.lan|R58M_x|lab_2" "$(devices_of_json <<< "$PRETTY" | relay_devices 1024 65535 "")"
check "a device without connectPort is skipped" "relay|7420|192.168.77.2|a|lab-1
skip||192.168.77.3|b|lab-3|no remote debug port in STF" "$(devices_of_json <<< "$COMPACT" | relay_devices 1024 65535 "")"
for address in 127.0.0.1 0.0.0.0 169.254.169.254 224.0.0.1 255.255.255.255 localhost a.localhost 10.0.0.256 1.2.3 \
  "a b" -x.lan 10.0.0.1%7C7400; do
  check "the address '${address}' is not relayed to" \
    "skip|7401|${address}|x|n|the address ${address} of its node is not one to relay to" \
    "$(device x n "$address" 7401 | relay_devices 1024 65535 "")"
done
check "a host name of the node" "relay|7401|node-1.lan|x|n" "$(device x n node-1.lan 7401 | relay_devices 1024 65535 "")"
check "the ports of ADB_RELAY_PORTS only" "relay|7400|192.168.77.2|first|n
relay|7499|192.168.77.2|last|n
skip|7500|192.168.77.2|out|n|the port is not in ADB_RELAY_PORTS 7400-7499
skip|7399|192.168.77.2|below|n|the port is not in ADB_RELAY_PORTS 7400-7499" "$(
  {
    device first n 192.168.77.2 7400
    device last n 192.168.77.2 7499
    device out n 192.168.77.2 7500
    device below n 192.168.77.2 7399
  } | relay_devices 7400 7499 ""
)"
check "the ports of MCloud are skipped" \
  "skip|8082|192.168.77.2|stf|n|the port is one of MCloud
skip|7404|192.168.77.2|single|n|the port is one of MCloud
skip|7465|192.168.77.3|range|n|the port is one of MCloud
relay|7471|192.168.77.3|free|n" "$(
    {
      device stf n 192.168.77.2 8082
      device single n 192.168.77.2 7404
      device range n 192.168.77.3 7465
      device free n 192.168.77.3 7471
    } | relay_devices 1024 65535 "8082 4446 7404 7460-7469"
  )"
conflict="the port is the one of the device a of the node n1, relayed instead: change connect_port of mcloud-agent of\
 one of them"
check "a port of two devices: the first by the node and the serial is relayed" "relay|7405|192.168.77.2|a|n1
relay|7411|192.168.77.2|b|n1
skip|7405|192.168.77.3|c|n2|${conflict}" "$(
  {
    device c n2 192.168.77.3 7405
    device b n1 192.168.77.2 7411
    device a n1 192.168.77.2 7405
  } | relay_devices 1024 65535 "" | sort -t '|' -k4
)"
check "a port of two devices: the relayed one keeps it" "skip|7405|192.168.77.2|a|n1|the port is the one of the device c of\
 the node n2, relayed instead: change connect_port of mcloud-agent of one of them
relay|7405|192.168.77.3|c|n2" "$(
  {
    device a n1 192.168.77.2 7405
    device c n2 192.168.77.3 7405
  } | relay_devices 1024 65535 "" "" "7405/c/n2 7411/b/n1"
)"
check "no port without ADB_RELAY_PORTS" "skip|7405|192.168.77.2|a|n1|ADB_RELAY_PORTS is not set: no port is relayed" \
  "$(device a n1 192.168.77.2 7405 | relay_devices "" "" "")"
check "a port another program listens on is skipped, not one of a relayed device" \
  "skip|7405|192.168.77.2|a|n1|the port is in use by another program of this server
relay|7406|192.168.77.2|b|n1" "$(
    {
      device a n1 192.168.77.2 7405
      device b n1 192.168.77.2 7406
    } | relay_devices 1024 65535 "" "7405 7406" "7406/x/n9"
  )"
check "a port below 1024 is skipped" "skip|81|192.168.77.2|low|n|the port is not 1024-65535" \
  "$(device low n 192.168.77.2 81 | relay_devices 1024 65535 "")"

section "servers of nginx"
# shellcheck disable=SC2016 # $server_port of nginx
check "a server per device, the resolvers for a host name" '# emulator-5554 of lab-1
server {
  listen 7405 so_keepalive=on;
  proxy_pass 192.168.77.2:$server_port;
}
# R58M_x of lab_2
server {
  listen 7461 so_keepalive=on;
  resolver 10.0.0.53 [fd00::53] valid=30s ipv6=off;
  proxy_pass agent1.lan:$server_port;
}' "$(devices_of_json <<< "$PRETTY" | relay_devices 1024 65535 "" | servers_of "10.0.0.53 [fd00::53]")"
check "no server of a skipped device" "" \
  "$(device x n 127.0.0.1 7500 | relay_devices 1024 65535 "" | servers_of "")"
# shellcheck disable=SC2016 # $server_port of nginx
check "the PROXY protocol header to the node (ADB_RELAY_PROXY_PROTOCOL)" '# a of n1
server {
  listen 7405 so_keepalive=on;
  proxy_protocol on;
  proxy_pass 192.168.77.2:$server_port;
}' "$(device a n1 192.168.77.2 7405 | relay_devices 1024 65535 "" | servers_of "" true)"
check_not_contains "no PROXY protocol header with false" "proxy_protocol" \
  "$(device a n1 192.168.77.2 7405 | relay_devices 1024 65535 "" | servers_of "" false)"
# shellcheck disable=SC2016 # $server_port of nginx
check "the addresses of ADB_RELAY_ADDRESSES only" '# a of n1
server {
  listen 192.0.2.10:7405 so_keepalive=on;
  listen 198.51.100.10:7405 so_keepalive=on;
  proxy_protocol on;
  proxy_pass 192.168.77.2:$server_port;
}' "$(device a n1 192.168.77.2 7405 | relay_devices 1024 65535 "" | servers_of "" true "192.0.2.10 198.51.100.10")"
# shellcheck disable=SC2016 # $server_port of nginx
check "the connections of one client address at a time (ADB_RELAY_CLIENT_CONNECTIONS)" '# a of n1
server {
  listen 7405 so_keepalive=on;
  limit_conn adb_relay_clients 64;
  resolver 10.0.0.53 valid=30s ipv6=off;
  proxy_protocol on;
  proxy_pass node-1.example.com:$server_port;
}' "$(device a n1 node-1.example.com 7405 | relay_devices 1024 65535 "" | servers_of "10.0.0.53" true "" 64)"
check_not_contains "no limit of the connections of a client with 0" "limit_conn" \
  "$(device a n1 192.168.77.2 7405 | relay_devices 1024 65535 "" | servers_of "" true "" 0)"
check "the relayed devices of the servers with a limit" "7405/a/n1" \
  "$(device a n1 192.168.77.2 7405 | relay_devices 1024 65535 "" | servers_of "" true "" 64 | relayed_of)"

section "the ports of the server"
# shellcheck disable=SC2016 # $server_port of nginx
servers='# a of n1
server {
  listen 7405 so_keepalive=on;
  proxy_pass 192.168.77.2:$server_port;
}
# b of n2
server {
  listen 7406 so_keepalive=on;
  proxy_pass 192.168.77.3:$server_port;
}'
check "the relayed devices of the servers" "7405/a/n1 7406/b/n2" "$(relayed_of <<< "$servers")"
check "no server, no relayed device" "" "$(relayed_of <<< "")"
# shellcheck disable=SC2016 # $server_port of nginx
servers_on='# a of n1
server {
  listen 192.0.2.10:7405 so_keepalive=on;
  listen 198.51.100.10:7405 so_keepalive=on;
  proxy_pass 192.168.77.2:$server_port;
}
# b of n2
server {
  listen 192.0.2.10:7406 so_keepalive=on;
  listen 198.51.100.10:7406 so_keepalive=on;
  proxy_pass 192.168.77.3:$server_port;
}'
check "the relayed devices of the servers on the addresses" "7405/a/n1 7406/b/n2" "$(relayed_of <<< "$servers_on")"
PROC="${WORK}/proc"
nginx_pid=4242
mkdir -p "${PROC}/net" "${PROC}/4242/fd"
# proc_sockets <port:inode[:hex address]>...: the listening sockets of ${PROC}/net/tcp (and a connected one), every
# address (00000000) without the address of the kernel; nginx has the inodes of ${PROC}/4242/fd
proc_sockets() {
  local entry inode
  {
    echo "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode"
    for entry in "$@"; do
      inode="${entry#*:}"
      [[ "$entry" == *:*:* ]] || entry="${entry}:00000000"
      printf '   0: %s:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 %s 1\n' \
        "${entry##*:}" "${entry%%:*}" "${inode%%:*}"
    done
    echo "   9: 0100007F:1F90 0100007F:D431 01 00000000:00000000 00:00000000 00000000     0        0 999 1"
  } > "${PROC}/net/tcp"
}
proc_sockets 8082:100 7405:200 7406:300
ln -sf "socket:[200]" "${PROC}/4242/fd/6"
ln -sf "pipe:[201]" "${PROC}/4242/fd/7"
check "the listening sockets of the server" "8082 100 *
7405 200 *
7406 300 *" "$(listening_sockets)"
check "the ports of nginx" "7405" "$(ports_of nginx)"
check "the ports of other programs" "8082 7406" "$(ports_of other)"
check "the ports nginx does not listen on" "7406 " "$(missing_ports <<< "$servers")"
check "the ports nginx does not listen on, of the servers on the addresses" "7406 " "$(missing_ports <<< "$servers_on")"
# 10.234.0.3:7405 and 192.0.2.10:7406 (little endian), 127.0.0.1:7407; 7405 of nginx on 192.0.2.10
proc_sockets 7405:200:0A0200C0 7405:400:0300EA0A 7406:300:0A0200C0 7407:500:0100007F 8082:100
check "the addresses of the listening sockets" "7405 200 192.0.2.10
7405 400 10.234.0.3
7406 300 192.0.2.10
7407 500 127.0.0.1
8082 100 *" "$(listening_sockets)"
check "the ports of other programs on every address" "7405 7406 7407 8082" "$(ports_of other)"
check "the ports of other programs on the addresses of the relay or on every address" "7406 8082" \
  "$(ports_of other "192.0.2.10 198.51.100.10")"
{
  echo "  sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode"
  echo "   0: 00000000000000000000000000000000:1F90 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 700 1"
  echo "   1: 0000000000000000FFFF00000A0200C0:1CEE 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 701 1"
  echo "   2: 00000000000000000000000001000000:1CEF 00000000000000000000000000000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 702 1"
} > "${PROC}/net/tcp6"
check "the addresses of tcp6: every address, an IPv4-mapped one, another IPv6 one" "8080 700 *
7406 701 192.0.2.10
7407 702 v6" "$(listening_sockets | grep -E ' 70[0-9]( |$)')"
check "an IPv6 socket on another address keeps no port from the relay on the addresses" "7406 8082 8080" \
  "$(ports_of other "192.0.2.10")"
rm -f "${PROC}/net/tcp6"
proc_sockets 8082:100 7405:200 7406:300
rm -f "${PROC}/4242/fd/6" "${PROC}/4242/fd/7"
check "without the descriptors of nginx every port is one of nginx" "8082 7405 7406:" "$(ports_of nginx):$(ports_of other)"
ln -sf "socket:[200]" "${PROC}/4242/fd/6"
mv "${PROC}/net" "${PROC}/net.saved"
check "without the sockets of the server nothing is missing" "" "$(missing_ports <<< "$servers")"
mv "${PROC}/net.saved" "${PROC}/net"

section "the ports of MCloud"
check "the published ports of the server and of the MDM" "443 4446 4447 4447 7150 7160 7170 7250 7260 7270 31443 9101 51820" \
  "$(STF_PORT=443 NODES_GRID_PORT=4447 MDM_MQTT_PORT=31443 MDM_ADMIN_PORT=9101 NODES_WG_PORT=51820 reserved_of)"
check "the defaults" "80 4446 4447 4446 7150 7160 7170 7250 7260 7270 31443 9101 51820" \
  "$(
    unset STF_PORT NODES_GRID_PORT MDM_MQTT_PORT MDM_ADMIN_PORT NODES_WG_PORT
    reserved_of
  )"
check "an MQTT port of the MDM is not relayed" "skip|31443|192.168.77.2|a|n1|the port is one of MCloud" \
  "$(device a n1 192.168.77.2 31443 | relay_devices 1024 65535 "$(MDM_MQTT_PORT=31443 reserved_of)")"

section "settings"
check "a port range" "7400 7499" "$(port_range 7400-7499)"
for value in 7400 7499-7400 80-90 7400-70000 x-y ""; do
  check "'${value}' is not a port range" "1" "$(
    port_range "$value" > /dev/null
    echo "$?"
  )"
done
check "no addresses: every address" "0:" "$(
  addresses="$(listen_addresses "")"
  echo "$?:${addresses}"
)"
check "the addresses of ADB_RELAY_ADDRESSES, separated by commas or spaces" "192.0.2.10 198.51.100.10 203.0.113.1" \
  "$(listen_addresses " 192.0.2.10, 198.51.100.10,,203.0.113.1 192.0.2.10")"
check "an address without the leading zeros" "10.1.2.3" "$(listen_addresses "010.001.02.3")"
for value in 0.0.0.0 192.0.2 192.0.2.256 relay.example.com "::1" "192.0.2.10/24" "192.0.2.10:7400" "*"; do
  check "'${value}' is not an address to listen on" "1" "$(
    listen_addresses "192.0.2.10,${value}" > /dev/null
    echo "$?"
  )"
done
for value in 0 1 64 99999; do
  check "'${value}' connections of a client" "$value" "$(client_connections "$value")"
done
for value in "" -1 010 100000 many "64 "; do
  check "'${value}' is not a number of connections of a client" "1" "$(
    client_connections "$value" > /dev/null
    echo "$?"
  )"
done
TOKEN_FILE="${WORK}/stf-token"
printf 'abc123\n' > "$TOKEN_FILE"
check "the access token of the file of ./zebrunner.sh" "abc123" "$(stf_token)"
printf 'abc123 \r\nother\n' > "$TOKEN_FILE"
check "the first line of the token file, without spaces" "abc123" "$(stf_token)"
rm -f "$TOKEN_FILE"
check "no token file" "" "$(stf_token)"

section "sync"
PATH="${WORK}/bin:${PATH}"
AUTO_CONF="${WORK}/auto.conf"
relay_first=1024
relay_last=65535
# no sockets of the server: the reload is not checked
PROC="${WORK}/no-proc"
reserved_ports="8082"
resolvers="10.0.0.53"
stf_api="https://127.0.0.1:8082"
nginx_pid=4242
last_error=""
last_report="none"
printf 'token1\n' > "$TOKEN_FILE"
echo "$PRETTY" > "${WORK}/answer.json"
# curl records its arguments and its configuration of stdin, prints ${WORK}/answer.json, fails with CURL_FAIL; nginx -t
# fails with NGINX_FAIL; kill (of the reload) records
# shellcheck disable=SC2016 # the stub body is expanded when the stub runs
stub curl '(IFS="|"; echo "curl|$*") >> "'"${WORK}"'/calls.log"
cat > "'"${WORK}"'/curl.stdin"
[[ -n "$CURL_FAIL" ]] && echo "curl: (22) The requested URL returned error: 401" >&2 && exit 22
cat "'"${WORK}"'/answer.json"'
# shellcheck disable=SC2016
stub nginx '(IFS="|"; echo "nginx|$*") >> "'"${WORK}"'/calls.log"
[[ -z "$NGINX_FAIL" ]]'
# kill: the reload of nginx is recorded
# shellcheck disable=SC2317,SC2329 # called by sync_devices
kill() {
  (
    IFS='|'
    echo "kill|$*"
  ) >> "${WORK}/calls.log"
}
: > "$AUTO_CONF"
reset_calls
output="$(sync_devices)"
sync_devices > /dev/null
check "the STF API through stf-proxy: the devices of the nodes" \
  "-fsS|-k|--max-time|20|-K|-|https://127.0.0.1:8082/api/v1/nodes/relay" "$(calls curl | head -1)"
check "STF_TOKEN in the configuration of curl on its stdin" 'header = "Authorization: Bearer token1"' \
  "$(cat "${WORK}/curl.stdin")"
check_not_contains "STF_TOKEN is not an argument of curl" "token1" "$(calls curl)"
check_contains "the servers of the devices" "listen 7461 so_keepalive=on;" "$(cat "$AUTO_CONF")"
check "nginx checks and reloads" "-HUP|4242" "$(calls kill)"
check_contains "the relayed devices are logged" \
  "Relays the remote debug port 7405 of the device emulator-5554 of the node lab-1 to 192.168.77.2:7405." "$output"
check_contains "the number of the relayed devices" "Android devices of the nodes relayed: 2." "$output"
reset_calls
output="$(sync_devices)"
check "no reload without a change" "" "$(calls kill)"
check "no log without a change" "" "$output"
echo "$COMPACT" > "${WORK}/answer.json"
reset_calls
output="$(sync_devices)"
check "a change reloads nginx" "-HUP|4242" "$(calls kill)"
check_contains "a change is logged" "Relays the remote debug port 7420 of the device a" "$output"
check_contains "a skipped device is logged" \
  "Skips the remote debug port (none) of the device b of the node lab-3 (192.168.77.3): no remote debug port in STF." "$output"
check_not_contains "the old device is gone" "7461" "$(cat "$AUTO_CONF")"
cp "$AUTO_CONF" "${WORK}/auto.saved"
reset_calls
output="$(CURL_FAIL=1 sync_devices)"
check_contains "a failure of the STF API is logged" "The STF API https://127.0.0.1:8082 failed, the relay keeps its devices: curl: (22)" "$output"
check "a failure of the STF API keeps the servers" "same:" \
  "$(cmp -s "$AUTO_CONF" "${WORK}/auto.saved" && echo same):$(calls kill)"
echo '{"success":false,"description":"Bad Credentials"}' > "${WORK}/answer.json"
output="$(sync_devices)"
check_contains "an answer without devices is logged" "answered without devices, the relay keeps its devices: {\"success\":false" "$output"
check "an answer without devices keeps the servers" "same" "$(cmp -s "$AUTO_CONF" "${WORK}/auto.saved" && echo same)"
echo '{"success":true,"devices":[]}' > "${WORK}/answer.json"
reset_calls
output="$(NGINX_FAIL=1 sync_devices)"
check_contains "a configuration nginx refuses is logged" "nginx refuses the servers of the devices" "$output"
check "a configuration nginx refuses is not kept" "same:" \
  "$(cmp -s "$AUTO_CONF" "${WORK}/auto.saved" && echo same):$(calls kill)"
reset_calls
output="$(sync_devices)"
check "no device: no server" "" "$(cat "$AUTO_CONF")"
check_contains "no device is logged" "Android devices of the nodes relayed: 0." "$output"
: > "$TOKEN_FILE"
reset_calls
output="$(sync_devices)"
check_contains "an empty token is logged" "The access token of STF (STF_TOKEN of variables.env) is empty: no device is relayed" "$output"
check "no request without STF_TOKEN" "" "$(calls curl)"
last_error="The access token of STF (STF_TOKEN of variables.env) is empty: no device is relayed, set it and run ./zebrunner.sh start (README.md#remote-debug-through-the-adb-relay)."
check "an error is logged once" "" "$(sync_devices)"
printf 'token1\n' > "$TOKEN_FILE"
check_contains "the end of an error is logged" "The STF API https://127.0.0.1:8082 answers with the devices again." "$(sync_devices)"

section "a reload nginx does not take"
PROC="${WORK}/proc"
RELOAD_CHECKS=2
echo "$PRETTY" > "${WORK}/answer.json"
: > "$AUTO_CONF"
# nginx has no port yet (a socket of its own that does not listen), 8082 is of another program
proc_sockets 8082:100
rm -f "${PROC}/4242/fd/"*
ln -sf "socket:[500]" "${PROC}/4242/fd/6"
reset_calls
output="$(sync_devices)"
check_contains "a reload without the new ports is logged" \
  "nginx did not take the servers of the devices (it does not listen on 7405 7461" "$output"
check "a reload without the new ports keeps the servers nginx has" "" "$(cat "$AUTO_CONF")"
check "nginx gets its servers back" "-HUP|4242
-HUP|4242" "$(calls kill)"
# kill: the reload of nginx opens the ports of AUTO_CONF
# shellcheck disable=SC2317,SC2329 # called by sync_devices
kill() {
  (
    IFS='|'
    echo "kill|$*"
  ) >> "${WORK}/calls.log"
  local port inode=600 entries=(8082:100)
  rm -f "${PROC}/4242/fd/"*
  while read -r port; do
    entries+=("${port}:${inode}")
    ln -sf "socket:[${inode}]" "${PROC}/4242/fd/${inode}"
    inode=$((inode + 1))
  done < <(awk '$1 == "listen" { print $2 }' "$AUTO_CONF")
  proc_sockets "${entries[@]}"
}
reset_calls
last_error=""
output="$(sync_devices)"
check "the next sync tries again" "-HUP|4242" "$(calls kill)"
check_contains "and nginx takes the servers" "listen 7461 so_keepalive=on;" "$(cat "$AUTO_CONF")"
check_not_contains "a reload nginx takes is no error" "did not take" "$output"
reset_calls
check "the ports nginx listens on are not ones of other programs" "" "$(sync_devices)$(calls kill)"
unset -f kill

finish

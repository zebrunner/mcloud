#!/bin/bash
# The farm end to end (the e2e job of CI, README.md#development): MCloud of this repository and a device host of
# mcloud-agent (E2E_AGENT_DIR, a checkout) on this machine with an Android emulator, the images of
# tests/e2e/build-images.sh. E2E_ADB_ADDRESS is the adb address of the emulator reachable from the containers
# (host:port), E2E_ADB_KEYS the adb keys it trusts (~/.android), E2E_LOGS the directory of the logs.
# MCloud and the node are on one machine (README.md#devices-on-the-mcloud-server): AGENTS_ADDRESS and the address of the
# node are the address of the machine, the node is enrolled with ./zebrunner.sh node-invite and join over https.
# It changes the machine: ports 443, 7401-7410 and 9000 (MinIO), the udev rules, zebrunner-farm and the shell profiles
# of mcloud-agent (sudo without a password), the docker volume mcloud-key-volume; for CI and disposable machines only.
source "$(dirname "$0")/../lib.sh"

require_cmd docker
require_cmd ansible-playbook
require_cmd python3

HOST_IP="${E2E_HOST_IP:-$(hostname -I | awk '{print $1}')}"
URL="https://${HOST_IP}"
ADB_ADDRESS="${E2E_ADB_ADDRESS:?the adb address of the emulator, host:port}"
ADB_KEYS="${E2E_ADB_KEYS:-${HOME}/.android}"
AGENT="${E2E_AGENT_DIR:?a checkout of mcloud-agent}"
LOGS="${E2E_LOGS:-${WORK}/logs}"
MCLOUD="${WORK}/mcloud"
APP="https://github.com/appium/android-apidemos/releases/download/v6.0.2/ApiDemos-debug.apk"
MINIO="e2e-minio"
# the S3 of the artifacts, pinned: the version and the digest of its multi-platform image
MINIO_IMAGE="docker.io/pgsty/minio:RELEASE.2026-08-04T00-00-00Z@sha256:b6bfe7239bfc83fb90d31612d9704d86039dd714f7904b3f1ad68f211e602372"
S3_USER="e2e-user"
S3_PASSWORD="e2e-password"
BUCKET="e2e"
mkdir -p "$LOGS"
copy_repo "$MCLOUD"
export ZEBRUNNER_MCLOUD_AGENT_DIR="$AGENT"

# cleanup: the logs of every container, then the device host, MCloud and MinIO are removed
# called by the EXIT trap of lib.sh
# shellcheck disable=SC2329
cleanup() {
  local container
  docker ps -a --format '{{.Names}}\t{{.Image}}\t{{.Status}}' > "${LOGS}/containers.txt" 2>&1
  for container in $(docker ps -a --format '{{.Names}}'); do
    docker logs "$container" > "${LOGS}/${container}.log" 2>&1
  done
  zebrunner-farm down > "${LOGS}/zebrunner-farm-down.log" 2>&1
  (cd "$MCLOUD" && docker compose down -v) > /dev/null 2>&1
  docker rm -f "$MINIO" > /dev/null 2>&1
}

# wait_for <seconds> <command...>: runs the command every 3 seconds until it succeeds, fails after the timeout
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
    sleep 3
  done
}

# value <file> <name>: the value of a variable of an env file (without its quotes)
value() {
  sed -n "s/^$2='\{0,1\}\([^']*\)'\{0,1\}$/\1/p" "$1"
}

# mcloud <command>: zebrunner.sh of MCloud, its output in the logs
mcloud() {
  bash "${MCLOUD}/zebrunner.sh" "$@" >> "${LOGS}/mcloud.log" 2>&1
}

# mcloud_check <description> <command>: a check of mcloud <command>; a failure shows the errors of the log and the
# listeners of the port 443 of stf-proxy with their processes (a port taken on the machine fails docker compose up)
mcloud_check() {
  local pid
  if mcloud "$2"; then
    pass "$1"
    return
  fi
  fail "$1" "mcloud $2 failed" "$(
    grep -E 'Error|already in use' "${LOGS}/mcloud.log" | tail -n 3
    echo "the listeners of the port 443:"
    sudo -n ss -Hltnp 'sport = :443' 2>&1
    for pid in $(sudo -n ss -Hltnp 'sport = :443' 2> /dev/null | grep -o 'pid=[0-9]*' | cut -d= -f2 | sort -u); do
      ps -o pid=,etimes=,unit=,args= -p "$pid"
    done
  )"
}

# curl: the certificate of stf-proxy is a self-signed one of this run
curl() {
  command curl -k "$@"
}

# stf_up: STF answers through stf-proxy
# shellcheck disable=SC2329
stf_up() {
  curl -sf --max-time 5 -u "$SIGN_IN" "${URL}/auth/mock/"
}

# sign_in: a session of the admin of STF of the mock sign-in in the cookie jar ${WORK}/cookies; the admin signs in with
# the user and the password of the admins (ADMIN_SIGN_IN), the shared ones of the users sign in no admin (README.md#sign-in)
sign_in() {
  local jar="${WORK}/cookies"
  local xsrf
  local redirect
  rm -f "$jar"
  curl -s -o /dev/null -c "$jar" -u "$ADMIN_SIGN_IN" --max-time 10 "${URL}/auth/mock/"
  xsrf="$(awk '$6 == "XSRF-TOKEN" {print $7}' "$jar")"
  redirect="$(curl -s -b "$jar" -c "$jar" -u "$ADMIN_SIGN_IN" --max-time 10 -H "Content-Type: application/json" \
    -H "X-XSRF-TOKEN: ${xsrf}" -d '{"name":"admin","email":"admin@zebrunner.com"}' "${URL}/auth/api/v1/mock" |
    sed -n 's/.*"redirect":"\([^"]*\)".*/\1/p')"
  curl -s -o /dev/null -b "$jar" -c "$jar" --max-time 10 "$redirect"
}

# xsrf: the XSRF token of the signed-in session
xsrf() {
  awk '$6 == "XSRF-TOKEN" {print $7}' "${WORK}/cookies"
}

# device <python expression of d, the STF device>: the value for the device of the emulator of /api/v1/devices
device() {
  curl -s --max-time 10 -H "Authorization: Bearer ${STF_TOKEN}" "${URL}/api/v1/devices" |
    python3 -c "import json, sys
for d in json.load(sys.stdin)['devices']:
    if d['serial'] == sys.argv[1]:
        print($1)" "$ADB_ADDRESS" 2> /dev/null
}

# stf_ready: the device of the emulator is present and ready in STF
# shellcheck disable=SC2329
stf_ready() {
  [[ "$(device "d.get('present') and d.get('ready')")" == "True" ]]
}

# grid_free: the device of the emulator is registered and free in the grid (with the access token of STF_TOKEN)
# shellcheck disable=SC2329
grid_free() {
  curl -s --max-time 10 -H "Authorization: Bearer ${STF_TOKEN}" "${URL}/mcloud/grid/admin/DevicesServlet" | python3 -c "import json, sys
sys.exit(0 if any(d['udid'] == sys.argv[1] and d['status'] == 'free' for d in json.load(sys.stdin)['value']) else 1)" \
    "$ADB_ADDRESS"
}

# healthy <container suffix...>: the containers of the device are healthy
# shellcheck disable=SC2329
healthy() {
  local suffix
  local container
  for suffix in "$@"; do
    container="$(docker ps --format '{{.Names}}' | grep -E "^device-Emulator-.*-${suffix}$")"
    [[ "$(docker inspect --format '{{.State.Health.Status}}' "$container" 2> /dev/null)" == "healthy" ]] || return 1
  done
}

# s3 <aws arguments...>: the AWS CLI of the uploader image against MinIO
# shellcheck disable=SC2329
s3() {
  docker run --rm --network infra --entrypoint aws -e AWS_ACCESS_KEY_ID="$S3_USER" \
    -e AWS_SECRET_ACCESS_KEY="$S3_PASSWORD" -e AWS_DEFAULT_REGION=us-east-1 "$UPLOADER_IMAGE" \
    --endpoint-url "http://${MINIO}:9000" "$@"
}

# artifacts_uploaded: the log and the video of the session SESSION_ID are in the bucket
# the uploader puts them one by one: the log can be listed before the video
# shellcheck disable=SC2329
artifacts_uploaded() {
  s3 s3 ls --recursive "s3://${BUCKET}/artifacts/test-sessions/${SESSION_ID}/" > "${WORK}/artifacts.txt" 2>&1 &&
    grep -q 'session\.log$' "${WORK}/artifacts.txt" && grep -q '\.mp4$' "${WORK}/artifacts.txt"
}

UPLOADER_IMAGE="public.ecr.aws/zebrunner/uploader:$(sed -n 's/^UPLOADER_VERSION: *//p' "${AGENT}/versions.yml")"

# triproxy_logged <text>: the log of stf-triproxy-dev has the text
# shellcheck disable=SC2329
triproxy_logged() {
  docker logs stf-triproxy-dev 2>&1 | grep -qF "$1"
}

section "MCloud"
# https with a self-signed certificate of the address of the machine: the node trusts its pin, the STF units (the
# storage plugins fetch the files from STF_URL) the certificate itself (README.md#https)
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=${HOST_IP}" -addext "subjectAltName=IP:${HOST_IP}" \
  -keyout "${MCLOUD}/configuration/stf-proxy/ssl/ssl.key" -out "${MCLOUD}/configuration/stf-proxy/ssl/ssl.crt" > /dev/null 2>&1
# the answers: protocol, host, port, confirmation, admin name and email, confirmation, sign-in, no start
printf 'https\n%s\n443\ny\nadmin\nadmin@zebrunner.com\ny\nmock\nn\n' "$HOST_IP" | mcloud setup
check "setup" "0" "$?"
# the node is on this machine: the ports of MCloud on its address, the host of the join string
sed -i.bak "s/^AGENTS_ADDRESS=.*/AGENTS_ADDRESS=${HOST_IP}/" "${MCLOUD}/.env"
mcloud_check "start" start
SIGN_IN="$(value "${MCLOUD}/variables.env" STF_AUTH_MOCK_BASIC_AUTH_USERNAME):$(value "${MCLOUD}/variables.env" STF_AUTH_MOCK_BASIC_AUTH_PASSWORD)"
ADMIN_SIGN_IN="$(value "${MCLOUD}/variables.env" STF_AUTH_MOCK_ADMIN_BASIC_AUTH_USERNAME):$(value "${MCLOUD}/variables.env" STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD)"
run_check "STF answers through stf-proxy" wait_for 300 stf_up
sign_in
STF_TOKEN="$(curl -s -b "${WORK}/cookies" --max-time 10 -H "X-XSRF-TOKEN: $(xsrf)" -X POST \
  "${URL}/api/v1/user/accessTokens?title=grid" | python3 -c 'import json, sys; print(json.load(sys.stdin)["token"]["id"])')"
check "an access token of STF for the grid" "true" "$([[ ${#STF_TOKEN} -ge 32 ]] && echo true || echo false)"
sed -i.bak "s/^STF_TOKEN=.*/STF_TOKEN=${STF_TOKEN}/" "${MCLOUD}/variables.env"
mcloud_check "MCloud restarts with STF_TOKEN" restart
run_check "STF answers after the restart" wait_for 300 stf_up
[[ "$FAILED" -eq 0 ]] || finish

section "S3"
# the uploader of a device is on the docker network of its device (mcloud-agent DEVICE_NETWORK_ISOLATION), not on infra:
# it reaches MinIO by its port published on the address of the machine, as an S3 outside the host
docker run -d --name "$MINIO" --network infra -p "${HOST_IP}:9000:9000" \
  -e MINIO_ROOT_USER="$S3_USER" -e MINIO_ROOT_PASSWORD="$S3_PASSWORD" \
  "$MINIO_IMAGE" server /data > /dev/null
run_check "MinIO answers" wait_for 60 s3 s3 ls
run_check "the bucket of the artifacts" s3 s3 mb "s3://${BUCKET}"

section "device host"
# no input: its questions (the autostart) take their defaults, also where the input of the run never ends
run_check "mcloud-agent setup" bash "${AGENT}/zebrunner.sh" setup < /dev/null
# the invite of the node at the address of the machine; the join string is a secret: not in the logs
invite="$(bash "${MCLOUD}/zebrunner.sh" node-invite e2e "$HOST_IP" 30 2>&1)"
check "node-invite" "0" "$?"
join="$(grep -o 'mcloud-join://[^ ]*' <<< "$invite")"
check_contains "the join string" "mcloud-join://${HOST_IP}:443?label=e2e&grid=${HOST_IP}:4446&pin=" "$join"
printf '%s\n' "$join" | bash "${AGENT}/zebrunner.sh" join > "${LOGS}/join.log" 2>&1
check "the node joins MCloud" "0" "$?"
check_contains "the node is enrolled and active" "e2e ${HOST_IP} active" \
  "$(bash "${MCLOUD}/zebrunner.sh" nodes 2>&1 | grep '^e2e ' | tr -s ' ')"
# the settings of the host in config/settings.yml, its devices in config/devices.yml (written by mcloud-agent setup)
python3 - "${AGENT}/config/settings.yml" "${AGENT}/config/devices.yml" "$ADB_ADDRESS" "http://${HOST_IP}:9000" "$BUCKET" \
  "$S3_USER" "$S3_PASSWORD" << 'EOF'
import re, sys
settings_file, devices_file, address, endpoint, bucket, user, password = sys.argv[1:]
settings = {
    "S3_BUCKET": bucket, "S3_ENDPOINT": endpoint, "S3_ACCESS_KEY_ID": user, "S3_SECRET": password,
    "S3_REGION": "us-east-1",
}
text = open(settings_file).read()
for name, value in settings.items():
    text, count = re.subn(r"^%s:.*$" % name, "%s: %s" % (name, value), text, flags=re.M)
    assert count == 1, name
open(settings_file, "w").write(text)
text = open(devices_file).read()
text = text[:text.index("\ndevices:\n")] + """
devices:
  - id: emulator
    os: android
    name: Emulator
    connection: android-sim
    address: %s
    appium_port: 7401
    adb_port: 7402
    min_port: 7405
    max_port: 7410
""" % address
open(devices_file, "w").write(text)
EOF
check "the S3 settings and the device in mcloud-agent" "0" "$?"
# the connector authenticates to the emulator with its adb keys (mcloud-key-volume of the connectors)
docker volume create mcloud-key-volume > /dev/null
docker run --rm -v mcloud-key-volume:/keys -v "${ADB_KEYS}:/host:ro" --entrypoint sh \
  "public.ecr.aws/zebrunner/mcloud-android-connector:$(sed -n 's/^ANDROID_CONNECTOR_VERSION: *//p' "${AGENT}/versions.yml")" \
  -c 'cp /host/adbkey /host/adbkey.pub /keys/'
# the become password of ansible: sudo needs none here
printf '\n' | bash "${AGENT}/zebrunner.sh" ansible > "${LOGS}/ansible.log" 2>&1
check "mcloud-agent ansible" "0" "$?"
zebrunner-farm start > "${LOGS}/zebrunner-farm-start.log" 2>&1
check "zebrunner-farm start" "0" "$?"
run_check "the containers of the device are healthy" wait_for 600 healthy connector stf appium
[[ "$FAILED" -eq 0 ]] || finish

section "device"
run_check "the device is ready in STF" wait_for 300 stf_ready
check "the device is provided by the device host" "mcloud-linux" "$(device "d.get('provider', {}).get('name')")"
check "the device is bound to the node" "e2e" "$(device "d.get('node')")"
output="$(bash "${MCLOUD}/zebrunner.sh" nodes check e2e 2>&1)"
check "nodes check of the node" "0" "$?"
echo "$output" > "${LOGS}/nodes-check.log"
check_contains "stf-proxy reaches the screen of the device" "reachable" "$(grep "^${ADB_ADDRESS} " <<< "$output")"
run_check "the device is free in the grid" wait_for 300 grid_free
# the access token of the user in the URL of the hub, as the clients of Selenium send it (README.md#access-to-the-grid)
STF_TOKEN="$STF_TOKEN" python3 - "${URL}/mcloud/wd/hub" "$ADB_ADDRESS" "$APP" > "${WORK}/session.txt" 2> "${LOGS}/session.err" << 'EOF'
import base64, json, os, ssl, sys, time, urllib.request
hub, udid, app = sys.argv[1:]
authorization = "Basic " + base64.b64encode(("e2e:" + os.environ["STF_TOKEN"]).encode()).decode()
# the self-signed certificate of stf-proxy of this run
context = ssl._create_unverified_context()
def call(method, path, body=None):
    request = urllib.request.Request(hub + path, method=method,
                                     headers={"Content-Type": "application/json", "Authorization": authorization},
                                     data=json.dumps(body).encode() if body is not None else None)
    with urllib.request.urlopen(request, timeout=900, context=context) as response:
        return json.load(response)["value"]
# a reservation of 60 s in STF: the grid keeps it every 30 s while the session runs
caps = {"platformName": "android", "appium:automationName": "UiAutomator2", "appium:udid": udid, "appium:app": app,
        "appium:newCommandTimeout": 120, "zebrunner:STF_TIMEOUT": 60}
session = call("POST", "/session", {"capabilities": {"alwaysMatch": caps}})["sessionId"]
print("session=" + session)
print("source=%d" % ("API Demos" in call("GET", "/session/%s/source" % session)))
print("screenshot=%d" % len(call("GET", "/session/%s/screenshot" % session)))
# the screen changes: the frames of the video
for name in ["Views", "Text", "Graphics", "Animation", "App", "Views"]:
    element = call("POST", "/session/%s/element" % session, {"using": "xpath", "value": "//*[@text='%s']" % name})
    call("POST", "/session/%s/element/%s/click" % (session, list(element.values())[0]), {})
    time.sleep(1)
    call("POST", "/session/%s/back" % session, {})
    time.sleep(1)
print("navigated=1")
# longer than the reservation without a command: the device stays the one of the session
time.sleep(100)
print("kept=%d" % ("API Demos" in call("GET", "/session/%s/source" % session)))
call("DELETE", "/session/%s" % session)
print("deleted=1")
EOF
check "an Appium session through the grid installs and starts an app" "0" "$?"
SESSION_ID="$(sed -n 's/^session=//p' "${WORK}/session.txt")"
check "the page source of the app" "1" "$(sed -n 's/^source=//p' "${WORK}/session.txt")"
check "a screenshot of the device" "true" "$([[ "$(sed -n 's/^screenshot=//p' "${WORK}/session.txt")" -gt 1000 ]] && echo true || echo false)"
check "the app is navigated" "1" "$(sed -n 's/^navigated=//p' "${WORK}/session.txt")"
check "the grid keeps the reservation of a session longer than its timeout in STF" "1" "$(sed -n 's/^kept=//p' "${WORK}/session.txt")"
check "the session ends" "1" "$(sed -n 's/^deleted=//p' "${WORK}/session.txt")"
run_check "the device is free again" wait_for 120 grid_free

section "STF"
sign_in
screen="$(device "d['display']['url']")"
check_contains "the screen of the device is served by stf-proxy" "${HOST_IP}" "$screen"
check "the screen WebSocket for a signed-in user" "101" \
  "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 -b "${WORK}/cookies" -H "Connection: Upgrade" \
    -H "Upgrade: websocket" -H "Sec-WebSocket-Version: 13" -H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
    "${screen/wss:\/\//https://}")"
python3 -c '
import struct, sys, zlib
row = b"\x00" + b"\xff\x00\x00" * 200
chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
sys.stdout.buffer.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 200, 100, 8, 2, 0, 0, 0))
  + chunk(b"IDAT", zlib.compress(row * 100)) + chunk(b"IEND", b""))' > "${WORK}/image.png"
upload="$(curl -s -b "${WORK}/cookies" --max-time 30 -H "X-XSRF-TOKEN: $(xsrf)" \
  -F "file=@${WORK}/image.png;type=image/png" "${URL}/s/upload/image")"
check_contains "an image is uploaded" '"success":true' "$upload"
curl -s -b "${WORK}/cookies" --max-time 30 -o "${WORK}/resized.png" \
  "${URL}$(sed -n 's/.*"href":"\([^"]*\)".*/\1/p' <<< "$upload")?crop=50x"
check "the image is resized" "50x25" \
  "$(python3 -c 'import struct, sys; d = open(sys.argv[1], "rb").read(24); print("%dx%d" % struct.unpack(">II", d[16:24]))' \
    "${WORK}/resized.png" 2> /dev/null)"

section "artifacts"
run_check "the artifacts of the session are uploaded to S3" wait_for 300 artifacts_uploaded
check_contains "the log of the session" "session.log" "$(cat "${WORK}/artifacts.txt" 2> /dev/null)"
check_contains "the video of the session" ".mp4" "$(cat "${WORK}/artifacts.txt" 2> /dev/null)"
cp "${WORK}/artifacts.txt" "${LOGS}/artifacts.txt" 2> /dev/null

section "revocation"
# the revocation of the node ends its open ZeroMQ sessions within seconds (ZEBRUNNER.md#zeromq of STF): the triproxy of
# the devices ends gracefully and docker starts it again, the device units of the node connect again with a key it
# refuses now; mcloud restarts no triproxy itself
started="$(docker inspect -f '{{.State.StartedAt}}' stf-triproxy-app)"
mcloud nodes revoke e2e
check "the node is revoked" "0" "$?"
run_check "stf-triproxy-dev ends the open ZeroMQ sessions of the revoked node" \
  wait_for 30 triproxy_logged "ending the open connections of 1 revoked or retired node keys"
run_check "stf-triproxy-dev refuses the key of the revoked node when its device units connect again" \
  wait_for 30 triproxy_logged "of a revoked node (or a retired key)"
run_check "stf-triproxy-dev ends gracefully" wait_for 30 triproxy_logged "Winding down for graceful exit"
check "no abort of libzmq in stf-triproxy-dev" "" "$(docker logs stf-triproxy-dev 2>&1 | grep -F 'Assertion failed')"
check "stf-triproxy-app was not restarted" "$started" "$(docker inspect -f '{{.State.StartedAt}}' stf-triproxy-app)"

finish

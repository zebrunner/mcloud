#!/bin/bash
# The checked downloads of Headwind MDM (configuration/mdm/hmdm-entrypoint.sh of mcloud-mdm, README.md#mdm): the sums of
# configuration/mdm/hmdm.sha256 cover the downloads of docker-compose.yml, the entrypoint keeps only the files of those
# sums; wget is a stub.
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1

SUMS=configuration/mdm/hmdm.sha256
# compose_value <name>: the value of an environment entry of the service mcloud-mdm-hmdm in docker-compose.yml
compose_value() {
  awk '/^  [a-z]/ { service = $1 } service == "mcloud-mdm-hmdm:"' docker-compose.yml |
    sed -n -E "s/^ +- ${1}=(.*)$/\1/p" | head -1
}

section "the sums"
check "the sums are sha256sum lines" "" "$(grep -vE '^[0-9a-f]{64}  [A-Za-z0-9._-]+$' "$SUMS")"
war="$(basename "$(compose_value HMDM_URL)")"
check "the web application of HMDM_URL has its sum" "1" "$(grep -c "  ${war}$" "$SUMS")"
agent="hmdm-$(compose_value CLIENT_VERSION)-$(compose_value HMDM_VARIANT).apk"
check "the agent of CLIENT_VERSION has its sum" "1" "$(grep -c "  ${agent}$" "$SUMS")"
check_contains "mcloud-mdm-hmdm gets the sums" "- ./configuration/mdm/hmdm.sha256:/hmdm.sha256:ro" "$(cat docker-compose.yml)"

section "the entrypoint"
# sha256sum of macOS
if ! command -v sha256sum > /dev/null; then
  stub sha256sum 'shasum -a 256 "$@"'
fi
# the server of the stub of wget: a file of each name with its name as the content, the sums of them
mkdir -p "${WORK}/server" "${WORK}/sql" "${WORK}/tomcat"
for name in "$war" "$agent"; do
  printf '%s' "$name" > "${WORK}/server/${name}"
done
(cd "${WORK}/server" && PATH="${WORK}/bin:${PATH}" sha256sum "$war" "$agent") > "${WORK}/sums"
# the line of the files of the init.sql of the image
printf "    (10045, 46, '_HMDM_VERSION_', 'https://h-mdm.com/files/hmdm-_HMDM_VERSION_-_HMDM_VARIANT_.apk'),\n" \
  > "${WORK}/sql/hmdm_init.en.sql"
# shellcheck disable=SC2016
stub wget 'while [[ $# -gt 0 ]]; do [[ "$1" == -O ]] && { out="$2"; shift; }; url="$1"; shift; done
echo "$url" >> "${STUB_DIR}/wget.log"
cp "${STUB_DIR}/server/$(basename "$url")" "$out"'
# the entrypoint of the image
stub next 'echo next'
# entrypoint: runs the entrypoint with the stubs, its output and its exit status in the last line
entrypoint() {
  env -i PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" STUB_DIR="$WORK" HMDM_PUBLIC_URL=https://mcloud.example.com/hmdm \
    SHARED_SECRET=s3cr3t0123456789abcd SQL_HOST=pg SQL_BASE=hmdm SQL_USER=hmdm SQL_PASS=p \
    HMDM_MQTT_ADMIN_PASSWORD=Adm1nPassw0rdOfTheBroker HMDM_URL="$(compose_value HMDM_URL)" \
    CLIENT_VERSION="$(compose_value CLIENT_VERSION)" HMDM_VARIANT="$(compose_value HMDM_VARIANT)" \
    HMDM_ENTRYPOINT_TEMPLATE="${REPO}/tests/fixtures/hmdm-context-template.xml" \
    HMDM_ENTRYPOINT_CONTEXT="${WORK}/context" HMDM_ENTRYPOINT_NEXT="${WORK}/bin/next" HMDM_ENTRYPOINT_TOMCAT="${WORK}/tomcat" \
    HMDM_ENTRYPOINT_SQL="${WORK}/sql" HMDM_SHA256_FILE="${WORK}/sums" sh configuration/mdm/hmdm-entrypoint.sh 2>&1
  echo "exit $?"
}
output="$(entrypoint)"
check_contains "the files of the sums are used, then the entrypoint of the image runs" $'next\nexit 0' "$output"
check "the web application and the agent are in the cache of the image" "${war}:${agent}" \
  "$(cat "${WORK}/tomcat/work/cache/${war}"):$(cat "${WORK}/tomcat/work/files/${agent}")"
printf 'another content' > "${WORK}/server/${agent}"
rm "${WORK}/tomcat/work/files/${agent}"
output="$(entrypoint)"
check_contains "a file of another content stops the start" "exit 1" "$output"
check_contains "the reason is logged" "https://h-mdm.com/files/${agent} has the SHA-256" "$output"
check "a file of another content is not kept" "no" "$(test -e "${WORK}/tomcat/work/files/${agent}" && echo yes || echo no)"

finish

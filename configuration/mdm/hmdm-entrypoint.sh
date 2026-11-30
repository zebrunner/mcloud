#!/bin/sh
# A copy of android/hmdm-entrypoint.sh of zebrunner/mcloud-mdm (change it there first), README.md#mdm.
# The entrypoint of Headwind MDM (headwindmdm/hmdm) for mcloud-mdm (README.md#android of zebrunner/mcloud-mdm): writes the context of the web
# application at every start, then runs the entrypoint of the image (it keeps an existing context):
# - base.url is HMDM_PUBLIC_URL: the https URL of the proxy (TLS is terminated there, Headwind MDM serves plain http)
# - secure.enrollment=1: the agents sign their requests with SHARED_SECRET, nobody else enrolls or reads a configuration
# - mqtt.auth=1 with mqtt.admin.password=HMDM_MQTT_ADMIN_PASSWORD: the MQTT broker of Headwind MDM has two users, the
#   agents (hmdm, a password derived from SHARED_SECRET: they read their pushes) and admin (Headwind MDM itself: it
#   publishes them); without the parameter the admin password is the default one built into Headwind MDM, the same in
#   every installation, and whoever reaches the broker could publish pushes (commands) to every agent
# - the downloads of the entrypoint of the image are checked: it fetches the web application (HMDM_URL) into work/cache
#   and the APKs of the applications of its first start (the init.sql of CLIENT_VERSION and HMDM_VARIANT, from
#   https://h-mdm.com/files) into work/files, those missing there, without a checksum. They are fetched here first and
#   kept only with their SHA-256 of HMDM_SHA256_FILE (/hmdm.sha256, `sha256sum` lines by file name); a missing sum or
#   another content stops the start (fails closed), a cached file of another content is fetched again and a ROOT.war of
#   another content is removed (the image copies the checked one). The update of the web panel (Check for updates) is
#   not applied: the web application is the one of HMDM_URL. FORCE_RECONFIGURE=true is refused: the image would fetch
#   again without the check and write its own context.
# Mount it and set it as the entrypoint: entrypoint: ["/bin/sh", "/hmdm-entrypoint.sh"], with the sums in
# /hmdm.sha256. The values must not contain |.
set -eu

: "${HMDM_PUBLIC_URL:?the public URL of Headwind MDM the agents reach, e.g. https://demo-mdm.zebrunner.farm}"
: "${SHARED_SECRET:?the shared secret of the agents}"
: "${SQL_PASS:?the password of the database}"
: "${HMDM_MQTT_ADMIN_PASSWORD:?the password of the admin of the MQTT broker of Headwind MDM, 16+ letters and digits}"
# the paths of the image; the tests of zebrunner/mcloud-mdm (internal/headwind/entrypoint_test.go) set their own
template="${HMDM_ENTRYPOINT_TEMPLATE:-/opt/hmdm/templates/conf/context_template.xml}"
context="${HMDM_ENTRYPOINT_CONTEXT:-/usr/local/tomcat/conf/Catalina/localhost}"
tomcat="${HMDM_ENTRYPOINT_TOMCAT:-/usr/local/tomcat}"
sql="${HMDM_ENTRYPOINT_SQL:-/opt/hmdm/templates/sql}"
sums="${HMDM_SHA256_FILE:-/hmdm.sha256}"
: "${HMDM_URL:?the URL of the web application of Headwind MDM, e.g. https://h-mdm.com/files/hmdm-5.41.1-os.war}"
if test "${FORCE_RECONFIGURE:-false}" = "true"; then
  echo "hmdm-entrypoint: FORCE_RECONFIGURE=true is not supported: the image would fetch again without the check of ${sums}" >&2
  exit 1
fi
if ! test -r "$sums"; then
  echo "hmdm-entrypoint: no ${sums} (HMDM_SHA256_FILE): the SHA-256 of the downloads of Headwind MDM" >&2
  exit 1
fi

# letters and digits only: it goes into an XML attribute and a sed replacement
case "$HMDM_MQTT_ADMIN_PASSWORD" in
*[!A-Za-z0-9]*)
  echo "hmdm-entrypoint: HMDM_MQTT_ADMIN_PASSWORD has characters other than letters and digits" >&2
  exit 1
  ;;
esac
if test "${#HMDM_MQTT_ADMIN_PASSWORD}" -lt 16; then
  echo "hmdm-entrypoint: HMDM_MQTT_ADMIN_PASSWORD is shorter than 16 characters" >&2
  exit 1
fi

mkdir -p "$context"
sed -e "s|_SQL_HOST_|${SQL_HOST}|g; s|_SQL_PORT_|${SQL_PORT:-5432}|g; s|_SQL_BASE_|${SQL_BASE}|g" \
  -e "s|_SQL_USER_|${SQL_USER}|g; s|_SQL_PASS_|${SQL_PASS}|g; s|_SHARED_SECRET_|${SHARED_SECRET}|g" \
  -e "s|_PROTOCOL_://_BASE_DOMAIN_|${HMDM_PUBLIC_URL%/}|g" \
  -e 's|name="secure.enrollment" *value="0"|name="secure.enrollment" value="1"|' \
  -e '/name="mqtt.admin.password"/d' \
  -e "s|<Parameter  *name=\"mqtt.auth\"  *value=\"[^\"]*\" */>|<Parameter name=\"mqtt.auth\" value=\"1\"/><Parameter name=\"mqtt.admin.password\" value=\"${HMDM_MQTT_ADMIN_PASSWORD}\"/>|" \
  "$template" > "${context}/ROOT.xml.new"
grep -q 'name="secure.enrollment" value="1"' "${context}/ROOT.xml.new" || {
  echo "hmdm-entrypoint: secure.enrollment is not in ${template}" >&2
  exit 1
}
# fail closed: no context with the default admin password of the broker
grep -q "name=\"mqtt.auth\" value=\"1\"/><Parameter name=\"mqtt.admin.password\" value=\"${HMDM_MQTT_ADMIN_PASSWORD}\"" \
  "${context}/ROOT.xml.new" || {
  echo "hmdm-entrypoint: mqtt.auth is not in ${template}, the MQTT broker would keep its default admin password" >&2
  exit 1
}
mv "${context}/ROOT.xml.new" "${context}/ROOT.xml"

# sum_of <file name>: its SHA-256 in $sums
sum_of() {
  awk -v name="$1" '$2 == name || $2 == "*" name { print $1; exit }' "$sums"
}
# sha256 <file>
sha256() {
  sha256sum "$1" | cut -d' ' -f1
}
# fetch_checked <url> <dir>: the file of the url in the dir, with the SHA-256 of $sums
fetch_checked() {
  name="$(basename -- "$1")"
  want="$(sum_of "$name")"
  if ! printf '%s\n' "$want" | grep -Eqx '[0-9a-f]{64}'; then
    echo "hmdm-entrypoint: no SHA-256 of ${name} in ${sums}: add the one of $1" >&2
    return 1
  fi
  mkdir -p "$2"
  if test -f "$2/$name"; then
    test "$(sha256 "$2/$name")" = "$want" && return 0
    echo "hmdm-entrypoint: $2/$name is not the one of ${sums}: fetched again"
    rm -f "$2/$name"
  fi
  rm -f "$2/$name.download"
  # DOWNLOAD_CREDENTIALS: the options of wget of the image (e.g. --user, --password), split as there
  # shellcheck disable=SC2086
  if ! wget -q ${DOWNLOAD_CREDENTIALS:-} -O "$2/$name.download" "$1"; then
    rm -f "$2/$name.download"
    echo "hmdm-entrypoint: failed to fetch $1" >&2
    return 1
  fi
  got="$(sha256 "$2/$name.download")"
  if test "$got" != "$want"; then
    rm -f "$2/$name.download"
    echo "hmdm-entrypoint: $1 has the SHA-256 ${got}, ${sums} has ${want}: not used" >&2
    return 1
  fi
  mv "$2/$name.download" "$2/$name"
  echo "hmdm-entrypoint: fetched $1, its SHA-256 is the one of ${sums}"
}

# the web application: work/cache of the image; a ROOT.war of another content goes, the image copies the checked one
fetch_checked "$HMDM_URL" "${tomcat}/work/cache" || exit 1
war="${tomcat}/webapps/ROOT.war"
if test -f "$war" && test "$(sha256 "$war")" != "$(sum_of "$(basename -- "$HMDM_URL")")"; then
  echo "hmdm-entrypoint: ${war} is not the web application of HMDM_URL: replaced"
  rm -rf "$war" "${tomcat}/webapps/ROOT"
fi
manifest="${tomcat}/work/files/hmdm_web_update_manifest.txt"
if test -f "$manifest"; then
  echo "hmdm-entrypoint: the update of the web panel is not applied, the web application is the one of HMDM_URL"
  rm -f "$manifest"
fi
# the files of the applications of the first start, found in its init.sql as the image does
language=en
test "${INSTALL_LANGUAGE:-}" = ru && language=ru
if ! test -r "${sql}/hmdm_init.${language}.sql"; then
  echo "hmdm-entrypoint: no ${sql}/hmdm_init.${language}.sql: the files of Headwind MDM are not known" >&2
  exit 1
fi
files="$(sed "s|_HMDM_VERSION_|${CLIENT_VERSION:-}|g; s|_HMDM_VARIANT_|${HMDM_VARIANT:-}|g" "${sql}/hmdm_init.${language}.sql" |
  grep https://h-mdm.com | awk '{ print $4 }' | sed "s/'//g; s/)//g; s/,//g")"
for file in $files; do
  # another word is no download (wget of the image fails on it)
  case "$file" in
  http://* | https://*) fetch_checked "$file" "${tomcat}/work/files" || exit 1 ;;
  esac
done
echo "hmdm-entrypoint: base.url ${HMDM_PUBLIC_URL%/}, secure.enrollment on, MQTT authentication on with its own admin password, the downloads checked"
exec "${HMDM_ENTRYPOINT_NEXT:-/docker-entrypoint.sh}"

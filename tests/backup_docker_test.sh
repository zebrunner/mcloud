#!/bin/bash
# Tests of the encrypted backup of ./zebrunner.sh backup (README.md#encrypted-backup) in docker, on a server without
# age: the age of the packages of the alpine image of .env.original encrypts the backup in a container for real key
# pairs of age-keygen (a classic X25519 one with one of ssh-keygen, then a post-quantum one alone), each private key
# decrypts it and the backup extracted into another folder is the one of the folder; age itself refuses the mix of
# the two kinds. No service runs: the stub of docker passes the run of age to docker and records the other calls.
source "$(dirname "$0")/lib.sh"

require_cmd docker
require_cmd ssh-keygen
require_cmd python3
docker info > /dev/null 2>&1 || skip "requires a running docker"
if [[ -x /usr/bin/age || -x /bin/age || -x /usr/sbin/age || -x /sbin/age ]]; then
  skip "the machine has age: zebrunner.sh would not run the one of the container"
fi

MCLOUD="${WORK}/mcloud"
ALPINE="alpine:$(sed -n 's/^TAG_ALPINE=//p' "${REPO}/.env.original")"
copy_repo "$MCLOUD"

# the docker of the machine for the run of age, the other calls are recorded only
# shellcheck disable=SC2016
stub docker 'if [[ "$1" == run && "$*" == *"exec age"* ]]; then exec "$REAL_DOCKER" "$@"; fi
(IFS="|"; echo "docker|$*") >> "${STUB_DIR}/calls.log"
exit 0'

# age_container <arguments...>: age of the alpine image with stdin and stdout, the secret key of $KEY in a file of the
# container
age_container() {
  # the arguments go to the shell of the container
  # shellcheck disable=SC2016
  docker run --rm -i -e KEY "$ALPINE" sh -c \
    'apk add --no-cache --quiet age >&2 || exit 1; printf "%s\n" "$KEY" > /tmp/key && exec age "$@"' age "$@"
}

# age_keygen <options...>: a key pair of age-keygen of the alpine image, the private key with the comment of its public key
age_keygen() {
  # the options go to the shell of the container
  # shellcheck disable=SC2016
  docker run --rm "$ALPINE" sh -c 'apk add --no-cache --quiet age > /dev/null 2>&1 && age-keygen "$@" 2> /dev/null' age-keygen "$@"
}

# public_key <key pair>: the public key of a key pair of age_keygen
public_key() {
  sed -n 's/^# public key: //p' <<< "$1"
}

# backup_with <recipients>: ./zebrunner.sh backup of the copy with BACKUP_AGE_RECIPIENTS, output in $OUTPUT (without the
# wrapping), status in $STATUS, the newest encrypted archive in $ARCHIVE
backup_with() {
  local archives
  sed -i.orig "s|^BACKUP_AGE_RECIPIENTS=.*|BACKUP_AGE_RECIPIENTS='$1'|" "${MCLOUD}/.env"
  rm -f "${MCLOUD}/.env.orig"
  OUTPUT="$(env -i HOME="$WORK" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
    "${docker_env[@]}" /bin/bash "${MCLOUD}/zebrunner.sh" backup 2>&1)"
  STATUS=$?
  OUTPUT="$(unwrap <<< "$OUTPUT")"
  archives=("${MCLOUD}/backup/encrypted"/*.tar.age)
  ARCHIVE="${archives[${#archives[@]} - 1]}"
}

# check_restore <description> <private key>: the private key decrypts $ARCHIVE, the files extracted into another folder
# are the ones of the backup
check_restore() {
  local restored="${WORK}/restored"
  local file
  rm -rf "$restored"
  mkdir -p "$restored"
  KEY="$2" age_container -d -i /tmp/key < "$ARCHIVE" | tar -xf - -C "$restored"
  check "$1 decrypts the archive" "0 0" "${PIPESTATUS[0]} ${PIPESTATUS[1]}"
  for file in variables.env.bak .env.bak backup/settings.env.bak configuration/stf-proxy/nginx.conf.bak backup/rethinkdb.tar.gz; do
    check "$1: ${file} is the one of the backup" "same" "$(cmp -s "${MCLOUD}/${file}" "${restored}/${file}" && echo same)"
  done
}

# sha256_of <file>: the SHA-256 of a file, independent of the one of zebrunner.sh
sha256_of() {
  python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
}

section "the keys"
CLASSIC="$(age_keygen -pq=false)"
check "age-keygen -pq=false of the alpine image makes a classic key pair" "ok" \
  "$([[ "$(public_key "$CLASSIC")" =~ ^age1[a-z0-9]{58}$ ]] && echo ok)"
PQ="$(age_keygen -pq)"
check "age-keygen -pq of the alpine image makes a post-quantum key pair" "ok" \
  "$(public_key "$PQ" | grep -qE '^age1pq1[a-z0-9]+$' && [[ "$(public_key "$PQ" | tr -d '\n' | wc -c | tr -d ' ')" -eq 1959 ]] && echo ok)"
ssh-keygen -q -t ed25519 -N "" -C "backup@example.com" -f "${WORK}/id_ed25519" > /dev/null
# the public key with its comment, as ssh-keygen writes it
SSH_PUBLIC="$(cat "${WORK}/id_ed25519.pub")"
check "age itself refuses the mix of post-quantum and classic recipients" "1" "$(
  echo data | KEY="" age_container -r "$(public_key "$PQ")" -r "$(public_key "$CLASSIC")" > /dev/null 2>&1 || echo 1
)"

section "classic recipients"
cp "${REPO}/.env.original" "${MCLOUD}/.env"
cp "${REPO}/variables.env.original" "${MCLOUD}/variables.env"
cp "${REPO}/backup/settings.env.original" "${MCLOUD}/backup/settings.env"
cp "${REPO}/configuration/stf-proxy/nginx.conf.original" "${MCLOUD}/configuration/stf-proxy/nginx.conf"
# the archive of the database the stub does not write
mkdir -p "${WORK}/data"
echo "the database" > "${WORK}/data/table"
tar -czf "${MCLOUD}/backup/rethinkdb.tar.gz" -C "$WORK" data
# the docker of the machine with its context (Docker Desktop) without the other environment of the user
docker_env=(REAL_DOCKER="$(command -v docker)" DOCKER_CONFIG="${DOCKER_CONFIG:-${HOME}/.docker}")
if [[ -n "${DOCKER_HOST:-}" ]]; then
  docker_env+=(DOCKER_HOST="$DOCKER_HOST")
fi
backup_with "$(public_key "$CLASSIC"),${SSH_PUBLIC}"
check "backup with the age of the container succeeds" "0" "$STATUS"
check_contains "backup names the encrypted archive" "The encrypted backup: backup/encrypted/mcloud-" "$OUTPUT"
archives=("${MCLOUD}/backup/encrypted"/*.tar.age)
check "one encrypted archive" "1" "${#archives[@]}"
name="${ARCHIVE##*/}"
check "the sha256 of the archive" "$(sha256_of "$ARCHIVE")  ${name}" "$(cat "${ARCHIVE}.sha256")"
check "the archive is of age" "age-encryption.org/v1" "$(head -n 1 "$ARCHIVE")"
check "the archive has no plain text of the backup" "" "$(grep -a -e 'STF_URL=' -e 'the database' "$ARCHIVE")"
check_restore "the classic age key" "$CLASSIC"
check_restore "the ssh key" "$(cat "${WORK}/id_ed25519")"
check "a key of another pair decrypts nothing" "1" "$(
  KEY="$(age_keygen -pq=false)" age_container -d -i /tmp/key < "$ARCHIVE" > /dev/null 2>&1 || echo 1
)"

section "a post-quantum recipient"
# a name of another second
sleep 1
backup_with "$(public_key "$PQ")"
check "backup with a post-quantum recipient succeeds" "0" "$STATUS"
check "the post-quantum archive is a new one" "2" "$(find "${MCLOUD}/backup/encrypted" -name '*.tar.age' | wc -l | tr -d ' ')"
check_restore "the post-quantum age key" "$PQ"
check "the classic key decrypts no post-quantum archive" "1" "$(
  KEY="$CLASSIC" age_container -d -i /tmp/key < "$ARCHIVE" > /dev/null 2>&1 || echo 1
)"
backup_with "$(public_key "$PQ"), ${SSH_PUBLIC}"
check "backup with a post-quantum and an ssh recipient fails" "1" "$STATUS"
check_contains "the mix is reported before age runs" \
  "BACKUP_AGE_RECIPIENTS of .env mixes post-quantum recipients (age1pq1...) with classic ones" "$OUTPUT"

finish

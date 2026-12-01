#!/bin/bash
# Tests of the encrypted backup of ./zebrunner.sh backup (README.md#encrypted-backup) in docker, on a server without
# age: the age of the packages of the alpine image of .env.original encrypts the backup in a container for a real key
# pair of age-keygen and of ssh-keygen, each private key decrypts it and the backup extracted into another folder is the
# one of the folder. No service runs: the stub of docker passes the run of age to docker and records the other calls.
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

# sha256_of <file>: the SHA-256 of a file, independent of the one of zebrunner.sh
sha256_of() {
  python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
}

section "the keys"
AGE_SECRET="$(docker run --rm "$ALPINE" sh -c 'apk add --no-cache --quiet age > /dev/null 2>&1 && age-keygen 2> /dev/null')"
AGE_PUBLIC="$(sed -n 's/^# public key: //p' <<< "$AGE_SECRET")"
check "age-keygen of the alpine image makes a key pair" "ok" "$([[ "$AGE_PUBLIC" == age1* ]] && echo ok)"
ssh-keygen -q -t ed25519 -N "" -C "backup@example.com" -f "${WORK}/id_ed25519" > /dev/null
SSH_PUBLIC="$(cut -d ' ' -f 1,2 "${WORK}/id_ed25519.pub")"

section "backup"
cp "${REPO}/.env.original" "${MCLOUD}/.env"
cp "${REPO}/variables.env.original" "${MCLOUD}/variables.env"
cp "${REPO}/backup/settings.env.original" "${MCLOUD}/backup/settings.env"
cp "${REPO}/configuration/stf-proxy/nginx.conf.original" "${MCLOUD}/configuration/stf-proxy/nginx.conf"
sed -i.orig "s|^BACKUP_AGE_RECIPIENTS=.*|BACKUP_AGE_RECIPIENTS='${AGE_PUBLIC}, ${SSH_PUBLIC}'|" "${MCLOUD}/.env"
rm -f "${MCLOUD}/.env.orig"
# the archive of the database the stub does not write
mkdir -p "${WORK}/data"
echo "the database" > "${WORK}/data/table"
tar -czf "${MCLOUD}/backup/rethinkdb.tar.gz" -C "$WORK" data
# the docker of the machine with its context (Docker Desktop) without the other environment of the user
docker_env=(REAL_DOCKER="$(command -v docker)" DOCKER_CONFIG="${DOCKER_CONFIG:-${HOME}/.docker}")
if [[ -n "${DOCKER_HOST:-}" ]]; then
  docker_env+=(DOCKER_HOST="$DOCKER_HOST")
fi
output="$(env -i HOME="$WORK" PATH="${WORK}/bin:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb COLUMNS=80 STUB_DIR="$WORK" \
  "${docker_env[@]}" /bin/bash "${MCLOUD}/zebrunner.sh" backup 2>&1)"
check "backup with the age of the container succeeds" "0" "$?"
output="$(unwrap <<< "$output")"
check_contains "backup names the encrypted archive" "The encrypted backup: backup/encrypted/mcloud-" "$output"
ENCRYPTED="${MCLOUD}/backup/encrypted"
archives=("$ENCRYPTED"/*.tar.age)
check "one encrypted archive" "1" "${#archives[@]}"
archive="${archives[0]}"
name="${archive##*/}"
check "the sha256 of the archive" "$(sha256_of "$archive")  ${name}" "$(cat "${archive}.sha256")"
check "the archive is of age" "age-encryption.org/v1" "$(head -n 1 "$archive")"
check "the archive has no plain text of the backup" "" "$(grep -a -e 'STF_URL=' -e 'the database' "$archive")"

section "restore"
for identity in age ssh; do
  restored="${WORK}/restored-${identity}"
  mkdir -p "$restored"
  KEY="$AGE_SECRET"
  if [[ "$identity" == ssh ]]; then
    KEY="$(cat "${WORK}/id_ed25519")"
  fi
  export KEY
  age_container -d -i /tmp/key < "$archive" | tar -xf - -C "$restored"
  check "the ${identity} key decrypts the archive" "0 0" "${PIPESTATUS[0]} ${PIPESTATUS[1]}"
  for file in variables.env.bak .env.bak backup/settings.env.bak configuration/stf-proxy/nginx.conf.bak backup/rethinkdb.tar.gz; do
    check "the ${identity} key: ${file} is the one of the backup" "same" "$(cmp -s "${MCLOUD}/${file}" "${restored}/${file}" && echo same)"
  done
done
check "a key of another pair decrypts nothing" "1" "$(
  KEY="$(docker run --rm "$ALPINE" sh -c 'apk add --no-cache --quiet age > /dev/null 2>&1 && age-keygen 2> /dev/null')" \
    age_container -d -i /tmp/key < "$archive" > /dev/null 2>&1 || echo 1
)"

finish

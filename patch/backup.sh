#!/bin/bash
# The encrypted archive of ./zebrunner.sh backup (README.md#encrypted-backup), sourced by zebrunner.sh: with
# BACKUP_AGE_RECIPIENTS of .env the backup also goes into one file encrypted with age for these public keys, ready to
# be copied off the server (e.g. to S3); MCloud uploads nothing itself. Without the setting nothing of it runs.
# Keep it compatible with the macOS system bash 3.2 (CONVENTIONS.md).

# the folder of the encrypted archives, for the owner of the folder only; shutdown keeps it
BACKUP_ENCRYPTED_DIR="backup/encrypted"
# the encrypted archives kept in the folder without BACKUP_KEEP of .env
BACKUP_KEEP_DEFAULT=7
# the options of age (-r <recipient>...) and the number of the archives kept, of backup_settings
BACKUP_AGE_ARGS=()
BACKUP_KEEP_COUNT=""
# the reason of invalid settings, of backup_settings
BACKUP_PROBLEM=""

# backup_setting <name>: a setting of .env without its quotes, the last line wins
backup_setting() {
  env_setting "$1" | sed -e "s/^'\(.*\)'$/\1/" -e 's/^"\(.*\)"$/\1/'
}

# backup_encrypted_on: BACKUP_AGE_RECIPIENTS of .env is set
backup_encrypted_on() {
  [[ -n "$(backup_setting BACKUP_AGE_RECIPIENTS)" ]]
}

# backup_shown <value>: a value of the settings for a message: a private key of age is not shown, a long value is cut
backup_shown() {
  if [[ "$1" == *AGE-SECRET-KEY-* ]]; then
    echo "AGE-SECRET-KEY-..."
  elif [[ ${#1} -gt 24 ]]; then
    echo "${1:0:24}..."
  else
    echo "$1"
  fi
}

# backup_settings: BACKUP_AGE_ARGS of BACKUP_AGE_RECIPIENTS of .env (age1pq1... or age1... keys of age-keygen,
# ssh-ed25519 and ssh-rsa public keys passed as their type and key, without the comment; separated by commas only, each
# item trimmed, empty items ignored; age does not mix the post-quantum ones with the classic ones) and BACKUP_KEEP_COUNT
# of BACKUP_KEEP (a positive number, BACKUP_KEEP_DEFAULT when empty); fails with the reason in BACKUP_PROBLEM
backup_settings() {
  local items=()
  local item
  local ssh_type
  local ssh_base64
  local pq=0
  local classic=0
  # in a variable: bash 3.2 reads [[:space:]] of an inline regular expression differently
  local ssh_key='^(ssh-ed25519|ssh-rsa)[[:space:]]+([A-Za-z0-9+/]+={0,2})([[:space:]].*)?$'
  BACKUP_AGE_ARGS=()
  BACKUP_PROBLEM=""
  # read -a with IFS=,: the items at the commas only, no glob
  IFS=',' read -r -a items <<< "$(backup_setting BACKUP_AGE_RECIPIENTS)"
  for item in "${items[@]+"${items[@]}"}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    if [[ -z "$item" ]]; then
      continue
    elif [[ "$item" == *AGE-SECRET-KEY-* ]]; then
      BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env has a private key of age (AGE-SECRET-KEY-...): remove it from the server, the setting takes its public key (age-keygen -y)"
      return 1
    elif [[ "$item" == ssh-ed25519 || "$item" == ssh-rsa ]]; then
      BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env has '${item}' without its key"
      return 1
    elif [[ "$item" =~ $ssh_key ]]; then
      ssh_type="${BASH_REMATCH[1]}"
      ssh_base64="${BASH_REMATCH[2]}"
      if [[ ! ("$ssh_type" == ssh-ed25519 && "$ssh_base64" == AAAAC3NzaC1lZDI1NTE5*) &&
        ! ("$ssh_type" == ssh-rsa && "$ssh_base64" == AAAAB3NzaC1yc2E*) ]]; then
        BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env has '$(backup_shown "${ssh_type} ${ssh_base64}")', not a public key of ${ssh_type}"
        return 1
      fi
      BACKUP_AGE_ARGS+=(-r "${ssh_type} ${ssh_base64}")
      classic=$((classic + 1))
    elif [[ "$item" =~ ^age1pq1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]+$ && "${#item}" -eq 1959 ]]; then
      # the post-quantum hybrid (ML-KEM-768 + X25519) of age 1.3+, the default of age-keygen of age 1.4+: age1pq1 and
      # 1952 characters (a regular expression repeats 255 times at most)
      BACKUP_AGE_ARGS+=(-r "$item")
      pq=$((pq + 1))
    elif [[ "$item" =~ ^age1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]{58}$ ]]; then
      # the classic X25519
      BACKUP_AGE_ARGS+=(-r "$item")
      classic=$((classic + 1))
    else
      BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env has '$(backup_shown "$item")', not an age recipient (age1pq1..., age1..., ssh-ed25519 AAAA... or ssh-rsa AAAA..., separated by commas)"
      return 1
    fi
  done
  if [[ "${#BACKUP_AGE_ARGS[@]}" -eq 0 ]]; then
    BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env has no recipient"
    return 1
  fi
  # age refuses the mix itself: told here with the way out
  if [[ "$pq" -gt 0 && "$classic" -gt 0 ]]; then
    BACKUP_PROBLEM="BACKUP_AGE_RECIPIENTS of .env mixes post-quantum recipients (age1pq1...) with classic ones (age1..., ssh-ed25519, ssh-rsa), which age refuses: use keys of one kind only (age-keygen of age 1.4+ makes post-quantum ones, age-keygen -pq=false classic ones)"
    return 1
  fi
  BACKUP_KEEP_COUNT="$(backup_setting BACKUP_KEEP)"
  BACKUP_KEEP_COUNT="${BACKUP_KEEP_COUNT:-$BACKUP_KEEP_DEFAULT}"
  if [[ ! "$BACKUP_KEEP_COUNT" =~ ^[1-9][0-9]{0,4}$ ]]; then
    BACKUP_PROBLEM="BACKUP_KEEP of .env is '$(backup_shown "$BACKUP_KEEP_COUNT")', not a positive number"
    return 1
  fi
}

# backup_archives: the encrypted archives of BACKUP_ENCRYPTED_DIR, the newest first (by the UTC time of their names)
backup_archives() {
  local file
  local stamp
  for file in "${BACKUP_ENCRYPTED_DIR}"/mcloud-*.tar.age; do
    stamp="${file%.tar.age}"
    stamp="${stamp##*-}"
    if [[ -f "$file" && "$stamp" =~ ^[0-9]{8}T[0-9]{6}Z$ ]]; then
      echo "${stamp} ${file}"
    fi
  done | sort -r | cut -d ' ' -f 2-
}

# backup_age <options...>: age of the host, or the one of the packages of alpine (TAG_ALPINE of .env, apk checks their
# signatures) in a container without it; stdin and stdout are the ones of age
backup_age() {
  if command -v age > /dev/null 2>&1; then
    age "$@"
    return
  fi
  # the arguments of age go to the shell of the container; its stdout is the encrypted archive, apk prints to stderr
  # shellcheck disable=SC2016
  docker run --rm -i "alpine:$(alpine_tag)" sh -c 'apk add --no-cache --quiet age >&2 || exit 1; exec age "$@"' age "$@"
}

# backup_encrypted: with BACKUP_AGE_RECIPIENTS of .env, the files of the backup (the *.bak copies, the archives of the
# database and of the MDM) with their paths in this folder in one tar encrypted with age for the recipients:
# BACKUP_ENCRYPTED_DIR/mcloud-<host>-<UTC time>.tar.age and its sha256 for sha256sum -c, readable for the owner only.
# The tar goes to age through a pipe, never to the disk; the archive is renamed into place once complete. The newest
# BACKUP_KEEP archives are kept. Fails for invalid settings and a failed age, the backup itself stays
backup_encrypted() {
  if ! backup_encrypted_on; then
    return 0
  fi
  if ! backup_settings; then
    ui_callout error "The encrypted archive is not made: ${BACKUP_PROBLEM} (README.md#encrypted-backup). The backup of this folder is made."
    return 1
  fi

  local files=()
  local file
  local volume
  for file in variables.env.bak .env.bak backup/settings.env.bak configuration/stf-proxy/nginx.conf.bak \
    configuration/stf-proxy/nginx.conf.sha256.bak configuration/stf-proxy/ssl/ssl.crt.bak \
    configuration/stf-proxy/ssl/ssl.key.bak "${TRUST_CA}.bak" "${MDM_ENV}.bak" "${ACME_ENV}.bak" backup/rethinkdb.tar.gz; do
    if [[ -f "$file" ]]; then
      files+=("$file")
    fi
  done
  for volume in $MDM_STATE_VOLUMES; do
    if [[ -f "backup/mdm-${volume}.tar.gz" ]]; then
      files+=("backup/mdm-${volume}.tar.gz")
    fi
  done

  local host
  local name
  local archive
  host="$(hostname -s 2> /dev/null | LC_ALL=C tr -cd 'A-Za-z0-9-')"
  name="mcloud-${host:-host}-$(date -u +%Y%m%dT%H%M%SZ).tar.age"
  archive="${BACKUP_ENCRYPTED_DIR}/${name}"
  mkdir -p "$BACKUP_ENCRYPTED_DIR"
  chmod 700 "$BACKUP_ENCRYPTED_DIR"
  # the part of an archive of an interrupted backup
  rm -f "${BACKUP_ENCRYPTED_DIR}"/*.tmp
  if ! (
    umask 077
    tar -cf - "${files[@]}" | backup_age "${BACKUP_AGE_ARGS[@]}" > "${archive}.tmp"
    statuses=("${PIPESTATUS[@]}")
    [[ "${statuses[0]}" -eq 0 && "${statuses[1]}" -eq 0 && -s "${archive}.tmp" ]] &&
      printf '%s  %s\n' "$(file_sha256 "${archive}.tmp")" "$name" > "${archive}.sha256.tmp" &&
      mv -f "${archive}.tmp" "$archive" && mv -f "${archive}.sha256.tmp" "${archive}.sha256"
  ); then
    rm -f "${archive}.tmp" "${archive}.sha256.tmp"
    ui_callout error "The encrypted archive ${archive} is not made: tar or age failed (the messages above). The backup of this folder is made, the earlier encrypted archives are kept."
    return 1
  fi

  local count=0
  while IFS= read -r file; do
    count=$((count + 1))
    if [[ "$count" -gt "$BACKUP_KEEP_COUNT" ]]; then
      rm -f "$file" "${file}.sha256"
    fi
  done < <(backup_archives)
  ui_ok "The encrypted backup: ${archive} and its .sha256, the newest ${BACKUP_KEEP_COUNT} are kept; copy it off the server (README.md#encrypted-backup)"
}

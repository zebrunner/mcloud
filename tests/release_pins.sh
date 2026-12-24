#!/bin/bash
# tests/release_pins.sh <version>: the hook of make release (tests/release.sh, CONVENTIONS.md#versions), run at the top
# of the worktree of the branch release-<version>: TAG_STF, TAG_SELENIUM_HUB and TAG_MDM of .env.original and of the
# table of README.md are pinned to the latest releases of zebrunner/stf, zebrunner/mcloud-grid and zebrunner/mcloud-mdm
# (the highest tag of numbers of each one). develop takes develop-latest and never gets the pins (README.md#development).
# It fails, and changes nothing, when a repository has no release or the image of its release is not published. The
# changes are left to tests/release.sh, which commits them.
# Keep it compatible with the macOS system bash 3.2.

# the pins: <variable> <repository> <image>, one a line
PINS="TAG_STF zebrunner/stf public.ecr.aws/zebrunner/stf
TAG_SELENIUM_HUB zebrunner/mcloud-grid public.ecr.aws/zebrunner/mcloud-grid
TAG_MDM zebrunner/mcloud-mdm public.ecr.aws/zebrunner/mcloud-mdm"
ENV_FILE=.env.original
README=README.md

# die <message>: prints the error and exits with 1
die() {
  echo "release_pins: $1" >&2
  exit 1
}

# say <message>
say() {
  echo "release_pins: $1"
}

# greater <a> <b>: the version a is greater than b, a missing number is 0 (3.2 is 3.2.0), as tests/release.sh
greater() {
  local IFS=. i x y
  local -a a b
  read -r -a a <<< "$1"
  read -r -a b <<< "$2"
  for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
    x=$((10#${a[i]:-0}))
    y=$((10#${b[i]:-0}))
    if ((x != y)); then
      ((x > y))
      return
    fi
  done
  return 1
}

# latest_release <repository>: the highest tag of numbers of the repository of GitHub
latest_release() {
  local tags tag latest=""
  tags="$(gh api --paginate "repos/$1/tags?per_page=100" --jq '.[].name')" || die "the tags of $1 are not read: gh auth status"
  while read -r tag; do
    [[ "$tag" =~ ^[0-9]+(\.[0-9]+)*$ ]] || continue
    if [[ -z "$latest" ]] || greater "$tag" "$latest"; then
      latest="$tag"
    fi
  done <<< "$tags"
  [[ -n "$latest" ]] || die "$1 has no release (a tag X.Y or X.Y.Z): release it first"
  echo "$latest"
}

# readme_row <variable>: the start of the row of the variable in the table of README.md, | `<variable>` | `<value>` |
readme_row() {
  grep -oE "^\| \`$1\` \| \`[^\`]*\` \|" "$README"
}

[[ $# -eq 1 && "$1" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "usage: tests/release_pins.sh <X.Y or X.Y.Z>"
version="$1"
while read -r variable _ _; do
  [[ "$(grep -c "^${variable}=" "$ENV_FILE" 2> /dev/null)" -eq 1 ]] || die "${ENV_FILE} has no line ${variable}=<tag>"
  [[ -n "$(readme_row "$variable" 2> /dev/null)" ]] || die "${README} has no row of ${variable}"
done <<< "$PINS"

# every release is found and published before a file is changed
pins=""
while read -r variable repo image; do
  release="$(latest_release "$repo")" || exit 1
  digest="$(docker buildx imagetools inspect --format '{{.Manifest.Digest}}' "${image}:${release}" 2> /dev/null)"
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
    die "the image ${image}:${release} of the release ${release} of ${repo} is not published (docker buildx imagetools inspect)"
  pins="${pins}${variable} ${release} ${repo}"$'\n'
done <<< "$PINS"

while read -r variable release repo; do
  [[ -n "$variable" ]] || continue
  pinned="$(sed -E "s#^${variable}=.*#${variable}=${release}#" "$ENV_FILE")" || die "${ENV_FILE} is not pinned"
  printf '%s\n' "$pinned" > "$ENV_FILE" || die "${ENV_FILE} is not written"
  pinned="$(sed -E "s#^(\| \`${variable}\` \| \`)[^\`]*(\` \|)#\1${release}\2#" "$README")" || die "${README} is not pinned"
  printf '%s\n' "$pinned" > "$README" || die "${README} is not written"
  [[ "$(readme_row "$variable")" == "| \`${variable}\` | \`${release}\` |" ]] || die "the row of ${variable} in ${README} is not ${release}"
  say "${variable} of ${version} is the release ${release} of ${repo}"
done <<< "$pins"
say "mcloud-device of the release of mcloud-agent must be on the STF release $(sed -n 's/^TAG_STF=//p' "$ENV_FILE") (its hook checks it)"

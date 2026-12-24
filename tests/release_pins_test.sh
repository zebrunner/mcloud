#!/bin/bash
# Tests of tests/release_pins.sh, the hook of make release, with gh and docker stubs on a copy of .env.original and
# README.md: TAG_STF, TAG_SELENIUM_HUB and TAG_MDM are pinned to the latest releases of their repositories (the GitHub
# release marked Latest), a missing release or image fails it and changes nothing.
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1

require_cmd jq

DIGEST="sha256:$(printf '1%.0s' {1..64})"
TREE="${WORK}/tree"
VARIABLES="TAG_STF TAG_SELENIUM_HUB TAG_MDM"

# gh api graphql: the latest release of ${WORK}/latest-<repository> through the filter of --jq (none with an empty
# file), fails without the file; docker: a digest for the images of ${WORK}/images, fails for another one
stub gh "(IFS='|'; echo \"gh|\$*\") >> '${WORK}/calls.log'
for arg; do [[ \"\$arg\" != name=* ]] || repo=\"\${arg#name=}\"; done
[[ -f '${WORK}/latest-'\"\$repo\" ]] || exit 1
while [[ \$# -gt 0 && \"\$1\" != --jq ]]; do shift; done
jq -n --arg tag \"\$(cat '${WORK}/latest-'\"\$repo\")\" \\
  '{data: {repository: {latestRelease: (if \$tag == \"\" then null else {tagName: \$tag} end)}}}' | jq -r \"\$2\""
stub docker "(IFS='|'; echo \"docker|\$*\") >> '${WORK}/calls.log'
grep -qxF \"\${@: -1}\" '${WORK}/images' 2> /dev/null || exit 1
echo '${DIGEST}'"

# tree: the worktree of a release, .env.original and README.md of this repository
tree() {
  rm -rf "$TREE"
  mkdir -p "$TREE"
  cp .env.original README.md "$TREE"
  reset_calls
}

# pins <version>: the output of the hook in the worktree, its status in ${WORK}/status
pins() {
  (cd "$TREE" && PATH="${WORK}/bin:${PATH}" "${REPO}/tests/release_pins.sh" "$@" 2>&1)
  echo "$?" > "${WORK}/status"
}

# tag <variable>: the tag of .env.original of the worktree and of its row of README.md
tag() {
  echo "$(sed -n "s/^$1=//p" "${TREE}/.env.original") $(grep -oE "^\| \`$1\` \| \`[^\`]*\` \|" "${TREE}/README.md")"
}

# unchanged <description>: the files of the worktree are the ones of develop
unchanged() {
  check "${1}: .env.original is not changed" "" "$(diff .env.original "${TREE}/.env.original")"
  check "${1}: README.md is not changed" "" "$(diff README.md "${TREE}/README.md")"
}

# releases: the latest releases of the repositories and their published images
releases() {
  echo 3.10 > "${WORK}/latest-stf"
  echo 3.2 > "${WORK}/latest-mcloud-grid"
  echo 1.0.3 > "${WORK}/latest-mcloud-mdm"
  printf '%s\n' public.ecr.aws/zebrunner/stf:3.10 public.ecr.aws/zebrunner/mcloud-grid:3.2 \
    public.ecr.aws/zebrunner/mcloud-mdm:1.0.3 > "${WORK}/images"
}

# latest <repository>: the call of gh of the latest release of the repository
latest() {
  # shellcheck disable=SC2016 # the variables of GraphQL
  echo "api|graphql|-f|owner=zebrunner|-f|name=$1|-f|query=query(\$owner: String!, \$name: String!) { repository(owner: \$owner, name: \$name) { latestRelease { tagName } } }|--jq|.data.repository.latestRelease.tagName // \"\""
}

section "the pins of develop"
releases
tree
out="$(pins 3.5)"
check "the hook passes" "0" "$(cat "${WORK}/status")"
check "the latest releases of the repositories" "$(latest stf)
$(latest mcloud-grid)
$(latest mcloud-mdm)" "$(calls gh)"
check "the images of the latest releases" \
  "buildx|imagetools|inspect|--format|{{.Manifest.Digest}}|public.ecr.aws/zebrunner/stf:3.10
buildx|imagetools|inspect|--format|{{.Manifest.Digest}}|public.ecr.aws/zebrunner/mcloud-grid:3.2
buildx|imagetools|inspect|--format|{{.Manifest.Digest}}|public.ecr.aws/zebrunner/mcloud-mdm:1.0.3" "$(calls docker)"
check "TAG_STF is the release of stf" "3.10 | \`TAG_STF\` | \`3.10\` |" "$(tag TAG_STF)"
check "TAG_SELENIUM_HUB is the release of mcloud-grid" "3.2 | \`TAG_SELENIUM_HUB\` | \`3.2\` |" "$(tag TAG_SELENIUM_HUB)"
check "TAG_MDM is the release of mcloud-mdm" "1.0.3 | \`TAG_MDM\` | \`1.0.3\` |" "$(tag TAG_MDM)"
check "nothing else changes in .env.original" "" \
  "$(diff <(grep -vE '^TAG_(STF|SELENIUM_HUB|MDM)=' .env.original) <(grep -vE '^TAG_(STF|SELENIUM_HUB|MDM)=' "${TREE}/.env.original"))"
rows="^\| \`TAG_(STF|SELENIUM_HUB|MDM)\` "
check "nothing else changes in README.md" "" "$(diff <(grep -vE "$rows" README.md) <(grep -vE "$rows" "${TREE}/README.md"))"
check_contains "the pinned releases are printed" "release_pins: TAG_STF of 3.5 is the release 3.10 of zebrunner/stf" "$out"
check_contains "the STF of mcloud-device is printed" \
  "release_pins: mcloud-device of the release of mcloud-agent must be on the STF release 3.10 (its hook checks it)" "$out"
check "no other file is left" ".env.original README.md" "$(find "$TREE" -mindepth 1 -exec basename {} \; | sort | xargs)"
pins 3.5 > /dev/null
check "a second run: the same pins" "0 3.10 | \`TAG_STF\` | \`3.10\` |" "$(cat "${WORK}/status") $(tag TAG_STF)"

section "the pins of main"
tree
for variable in $VARIABLES; do
  sed -i.bak -E "s#^${variable}=.*#${variable}=3.1#; s#^(\| \`${variable}\` \| \`)[^\`]*#\13.1#" "${TREE}/.env.original" "${TREE}/README.md"
done
rm -f "${TREE}"/*.bak
pins 3.5.1 > /dev/null
check "the pins of the release before (main merged into develop): pinned again" \
  "0 3.10 | \`TAG_STF\` | \`3.10\` | 3.2 | \`TAG_SELENIUM_HUB\` | \`3.2\` | 1.0.3 | \`TAG_MDM\` | \`1.0.3\` |" \
  "$(cat "${WORK}/status") $(tag TAG_STF) $(tag TAG_SELENIUM_HUB) $(tag TAG_MDM)"

section "refused"
tree
for args in "" "3" "3.5-rc1" "v3.5" "3.5 3.6"; do
  # the arguments are split on purpose: one or two of them
  # shellcheck disable=SC2086
  out="$(pins $args)"
  check "arguments '${args}': refused" "1" "$(cat "${WORK}/status")"
  check_contains "arguments '${args}': the usage" "release_pins: usage: tests/release_pins.sh <X.Y or X.Y.Z>" "$out"
done
check "a refused version reads no release" "" "$(calls gh)"
unchanged "a refused version"

echo v1.1.0 > "${WORK}/latest-mcloud-mdm"
out="$(pins 3.5)"
check "a latest release of mcloud-mdm that is not a version: fails" "1" "$(cat "${WORK}/status")"
check_contains "a latest release that is not a version: the error" \
  "release_pins: zebrunner/mcloud-mdm has no release (its latest GitHub release is not a tag X.Y or X.Y.Z: 'v1.1.0'): release it first" "$out"
unchanged "a latest release that is not a version"
releases

: > "${WORK}/latest-mcloud-grid"
out="$(pins 3.5)"
check "no release of mcloud-grid: fails" "1" "$(cat "${WORK}/status")"
check_contains "no release: the error" "release_pins: zebrunner/mcloud-grid has no release" "$out"
unchanged "no release"
releases

rm -f "${WORK}/latest-stf"
out="$(pins 3.5)"
check "the latest release is not read: fails" "1" "$(cat "${WORK}/status")"
check_contains "the latest release is not read: the error" \
  "release_pins: the latest release of zebrunner/stf is not read: gh auth status" "$out"
unchanged "the latest release is not read"
releases

grep -v mcloud-mdm "${WORK}/images" > "${WORK}/images.new" && mv "${WORK}/images.new" "${WORK}/images"
out="$(pins 3.5)"
check "the image of a release is not published: fails" "1" "$(cat "${WORK}/status")"
check_contains "not published: the error" \
  "release_pins: the image public.ecr.aws/zebrunner/mcloud-mdm:1.0.3 of the release 1.0.3 of zebrunner/mcloud-mdm is not published (docker buildx imagetools inspect)" "$out"
unchanged "not published: the images before it are not pinned either"
releases

sed -i.bak '/^TAG_SELENIUM_HUB=/d' "${TREE}/.env.original"
out="$(pins 3.5)"
check "an .env.original without TAG_SELENIUM_HUB: fails" "1" "$(cat "${WORK}/status")"
check_contains "without TAG_SELENIUM_HUB: the error" "release_pins: .env.original has no line TAG_SELENIUM_HUB=<tag>" "$out"
tree
sed -i.bak "/^| \`TAG_MDM\`/d" "${TREE}/README.md"
out="$(pins 3.5)"
check "a README.md without the row of TAG_MDM: fails" "1" "$(cat "${WORK}/status")"
check_contains "without the row of TAG_MDM: the error" "release_pins: README.md has no row of TAG_MDM" "$out"
check "without the row of TAG_MDM: .env.original is not changed" "" "$(diff .env.original "${TREE}/.env.original")"

finish

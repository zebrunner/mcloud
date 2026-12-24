#!/bin/bash
# make release VERSION=<X.Y or X.Y.Z>: the pull request of a release into main (CONVENTIONS.md#versions,
# README.md#the-releases of mcloud-conventions), made of the head of develop of origin in a temporary worktree (the
# checkout is not changed):
#   1. the version is X.Y or X.Y.Z, greater than the latest release of the repository (its GitHub release marked
#      Latest) and not a tag of origin yet;
#   2. the branch release-<version> of develop gets main merged into it: main has the pins of the releases before, which
#      develop never gets; a conflict is resolved to the side of develop, the hook pins the files again;
#   3. the hook of the project, tests/release_pins.sh <version> when it exists, pins the images of the release (mcloud,
#      mcloud-agent, mcloud-device): it commits its changes, or this script commits what it leaves changed;
#   4. the branch is pushed and the pull request `release: <version>` into main is opened.
# Nothing is merged or tagged here: the next steps of the maintainer are printed (the merge after CI, then the tag).
# A repository that still has VERSION on develop is refused: it releases its release in work (until it is migrated).
# Keep it compatible with the macOS system bash 3.2.

HOOK=tests/release_pins.sh
# the tag of the latest release of a repository (the GitHub release marked Latest: published, not a draft, not a
# prerelease), null without a release; the same as the release and docker-publish workflows
# shellcheck disable=SC2016 # the variables of GraphQL
LATEST_QUERY='query($owner: String!, $name: String!) { repository(owner: $owner, name: $name) { latestRelease { tagName } } }'

# die <message>: prints the error and exits with 1
die() {
  echo "release: $1" >&2
  exit 1
}

# say <message>
say() {
  echo "release: $1"
}

# github_repo <url>: owner/name of a GitHub remote URL (https or ssh), empty for another host
github_repo() {
  local repo
  repo="$(sed -E -n 's#^(https://|ssh://git@|git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' <<< "$1")"
  echo "${repo%.git}"
}

# greater <a> <b>: the version a is greater than b, a missing number is 0 (3.2 is 3.2.0); the same comparison as the
# release and docker-publish workflows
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

# merge_main: origin/main merged into HEAD; the conflicting files take the side of develop (the hook pins them again),
# a file that develop deleted stays deleted; prints the conflicting files
merge_main() {
  local message="Merge main into ${branch}" conflicts path
  git merge --quiet --no-edit -m "$message" origin/main > /dev/null 2>&1 && return 0
  conflicts="$(git diff --name-only --diff-filter=U)"
  [[ -n "$conflicts" ]] || die "main is not merged into ${branch}: git merge origin/main failed"
  git merge --abort || die "the merge of main is not aborted"
  # the changed lines of both sides take develop, the files that one side deleted are left unmerged
  git merge --quiet --no-edit -X ours -m "$message" origin/main > /dev/null 2>&1
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    if git cat-file -e "HEAD:${path}" 2> /dev/null; then
      git checkout --quiet HEAD -- "$path"
    else
      git rm --quiet -- "$path"
    fi
  done <<< "$(git diff --name-only --diff-filter=U)"
  if [[ -f "$(git rev-parse --git-path MERGE_HEAD)" ]]; then
    git commit --quiet --no-edit || die "the merge of main is not committed"
  fi
  echo "$conflicts"
}

[[ $# -eq 1 && -n "$1" ]] || die "usage: make release VERSION=<X.Y or X.Y.Z>, e.g. VERSION=3.2 or VERSION=3.2.1"
version="$1"
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "VERSION=${version} is not a release: X.Y or X.Y.Z, e.g. 3.2 or 3.2.1"
command -v gh > /dev/null 2>&1 || die "gh is missing: https://cli.github.com"
top="$(git rev-parse --show-toplevel 2> /dev/null)" || die "not a git checkout"
cd "$top" || exit 1
repo="$(github_repo "$(git config --get remote.origin.url)")"
[[ -n "$repo" ]] || die "origin is not a repository of github.com"
git fetch --quiet origin || die "git fetch origin failed"
for base in develop main; do
  git rev-parse --verify --quiet "refs/remotes/origin/${base}" > /dev/null || die "origin has no branch ${base}"
done
if git cat-file -e origin/develop:VERSION 2> /dev/null; then
  die "develop has VERSION: the repository releases its release in work, see CONVENTIONS.md#versions (delete VERSION to migrate)"
fi

# a tag without a GitHub release and an older release of an earlier numbering of higher numbers are not compared
latest="$(gh api graphql -f owner="${repo%/*}" -f name="${repo#*/}" -f query="$LATEST_QUERY" \
  --jq '.data.repository.latestRelease.tagName // ""')" || die "the latest release of ${repo} is not read: gh auth status"
if [[ -n "$latest" ]]; then
  [[ "$latest" =~ ^[0-9]+(\.[0-9]+)*$ ]] ||
    die "the latest release ${latest} of ${repo} is not a version X.Y or X.Y.Z: set the release of the newest version as the latest one (Releases, Edit)"
  greater "$version" "$latest" || die "${version} is not greater than the latest release ${latest}: a release is a new version"
fi
refs="$(git ls-remote --tags origin "refs/tags/${version}")" || die "the tags of origin are not read"
[[ -z "$refs" ]] || die "the tag ${version} is on origin already: a release is a new tag, take a greater version"
branch="release-${version}"
[[ -z "$(git ls-remote --heads origin "refs/heads/${branch}")" ]] ||
  die "the branch ${branch} is on origin already: continue its pull request, or delete the branch"

work="$(mktemp -d)"
worktree="${work}/worktree"
trap 'git -C "$top" worktree remove --force "$worktree" 2> /dev/null; rm -rf "$work"' EXIT
git worktree add --quiet --detach "$worktree" origin/develop || die "no worktree of origin/develop"
cd "$worktree" || exit 1
develop="$(git rev-parse --short=7 HEAD)"
say "${branch} of develop (${develop}) with main merged into it"
conflicts="$(merge_main)" || exit 1
if [[ -n "$conflicts" ]]; then
  say "the conflicts with main take the side of develop: $(tr '\n' ' ' <<< "$conflicts")"
fi

pins=""
if [[ -e "$HOOK" ]]; then
  [[ -x "$HOOK" ]] || die "${HOOK} is not executable"
  say "${HOOK} ${version}"
  "./${HOOK}" "$version" || die "${HOOK} failed: nothing is pushed"
  if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
    git add -A || die "the changes of ${HOOK} are not added"
    git commit --quiet -m "chore(release): pin the images of ${version}" || die "the changes of ${HOOK} are not committed"
  fi
  pins=", with the pins of \`${HOOK}\`"
fi
[[ "$(git rev-list --count origin/main..HEAD)" -gt 0 ]] ||
  die "nothing to release: main has every commit of develop and of the pins (tag main itself when it is not released)"

git push --quiet origin "HEAD:refs/heads/${branch}" || die "${branch} is not pushed"
body="The release ${version}: \`develop\` (${develop}) into \`main\`${pins}, made by \`make release\` (CONVENTIONS.md#versions).

After the merge the tag of the release on the merge commit: \`git fetch origin && git tag ${version} origin/main && git push origin ${version}\`; its CI publishes the release."
url="$(gh pr create --repo "$repo" --base main --head "$branch" --title "release: ${version}" --body "$body")" ||
  die "the pull request is not opened: ${branch} is pushed, open it by hand (gh pr create --base main --head ${branch})"
number="${url##*/}"
# gh pr merge enqueues the pull request when main has a merge queue (its method), else it needs --merge
merge="gh pr merge ${number} --merge"
if [[ "$(gh api "repos/${repo}/rules/branches/main" --jq '[.[] | select(.type == "merge_queue")] | length' 2> /dev/null)" =~ ^[1-9] ]]; then
  merge="gh pr merge ${number}"
fi
say "the pull request of the release ${version}: ${url}"
echo "The next steps:"
echo "  1. CI of the pull request passes; ${merge} (no --delete-branch)"
echo "  2. git fetch origin && git tag ${version} origin/main && git push origin ${version}: CI of the tag publishes the release"
if [[ -f tests/attest-macos.sh ]]; then
  echo "  3. make attest-macos REF=${version} when the macOS tests of the tag wait for the runner"
fi

#!/bin/bash
# make attest-macos: the macOS tests of CI on the Mac of a maintainer (README.md#the-macos-tests of mcloud-conventions).
# It runs `make lint test` for the commit of HEAD, pushed and without a local change, then sets the commit status
# `tests (macos-local)` of it on GitHub: the macos-gate job of CI takes it instead of the macOS runner. The status has
# the tree of the commit, the versions of macOS and bash and the number of the tests; the logs stay on this Mac.
# Keep it compatible with the macOS system bash 3.2.

CONTEXT="tests (macos-local)"

# die <message>: prints the error and exits with 1
die() {
  echo "attest-macos: $1" >&2
  exit 1
}

# github_repo <url>: owner/name of a GitHub remote URL (https or ssh), empty for another host
github_repo() {
  local repo
  repo="$(sed -E -n 's#^(https://|ssh://git@|git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' <<< "$1")"
  echo "${repo%.git}"
}

# clean_tree: fails when the checkout has a change or an untracked file
clean_tree() {
  [[ -z "$(git status --porcelain --untracked-files=all)" ]]
}

[[ "$(uname)" == Darwin ]] || die "the macOS tests run on macOS, this is $(uname)"
top="$(git rev-parse --show-toplevel 2> /dev/null)" || die "not a git checkout"
cd "$top" || exit 1
clean_tree || die "the checkout has local changes: commit and push them, or stash them"
sha="$(git rev-parse HEAD)"
tree="$(git rev-parse 'HEAD^{tree}')"
repo="$(github_repo "$(git config --get remote.origin.url)")"
[[ -n "$repo" ]] || die "origin is not a repository of github.com"
git fetch --quiet origin || die "git fetch origin failed"
[[ -n "$(git for-each-ref --contains "$sha" refs/remotes/origin)" ]] ||
  die "HEAD ${sha:0:7} is not on a branch of origin: push it first"

junit="$(mktemp -d)"
trap 'rm -rf "$junit"' EXIT
echo "attest-macos: make lint test of ${repo}@${sha:0:7}"
make lint || die "make lint failed: nothing is attested"
JUNIT_DIR="$junit" make test || die "make test failed: nothing is attested"
# what was tested is the commit: the tests changed no file and HEAD did not move
clean_tree || die "the tests changed the checkout: nothing is attested"
[[ "$(git rev-parse HEAD)" == "$sha" ]] || die "HEAD moved while the tests ran: nothing is attested"

tests="$(cat "$junit"/*.xml 2> /dev/null | grep -c '<testcase')"
skipped="$(cat "$junit"/*.xml 2> /dev/null | grep -c '<skipped')"
[[ "$tests" -gt 0 ]] || die "make test wrote no JUnit XML into JUNIT_DIR: nothing is attested"
description="tree ${tree}, macOS $(sw_vers -productVersion), bash ${BASH_VERSION%%(*}, ${tests} tests (${skipped} skipped)"

login="$(gh api --method POST "repos/${repo}/statuses/${sha}" -f state=success -f context="$CONTEXT" \
  -f description="$description" --jq .creator.login)" || die "the commit status was not set"
echo "attest-macos: ${repo}@${sha:0:7} '${CONTEXT}' = success by ${login}: ${description}"
echo "attest-macos: a run of CI started before it takes it after Re-run all jobs, not after Re-run failed jobs"

#!/bin/bash
# make attest-macos: the macOS tests of CI on the Mac of a maintainer (README.md#the-macos-tests of mcloud-conventions).
# It runs `make lint test` for a pushed commit, then sets the commit status `tests (macos-local)` of it on GitHub: the
# macos-gate job of CI takes it instead of the macOS runner. The status has the tree of the commit, the versions of
# macOS and bash and the number of the tests; the logs stay on this Mac.
#   make attest-macos            HEAD of this checkout, pushed and without a local change
#   make attest-macos PR=123     the head of the pull request, in a temporary worktree
#   make attest-macos REF=<ref>  a branch of origin, a tag or a commit, in a temporary worktree
# A tree that this login has already attested (on a parent of the commit or earlier on this Mac,
# ATTEST_CACHE_DIR) is not tested again: its status is copied to the commit (ATTEST_RETEST=true tests it again).
# Then the runs of CI of the commit whose macOS tests wait for the runner or were cancelled run their job macos-gate
# again, and the jobs after it, so that it takes the status (ATTEST_RERUN=false leaves them as they are): Re-run all
# jobs would delete the records of the tested trees of the run, and its Linux tests would run again. A failure of the
# tests on the macOS runner is only reported.
# Keep it compatible with the macOS system bash 3.2.

CONTEXT="tests (macos-local)"
CACHE_DIR="${ATTEST_CACHE_DIR:-${XDG_CACHE_HOME:-${HOME}/.cache}/mcloud-attest}"
# the seconds between the checks of a cancelled run and how many checks
POLL_SECONDS="${ATTEST_POLL_SECONDS:-5}"
POLLS=60

# die <message>: prints the error and exits with 1
die() {
  echo "attest-macos: $1" >&2
  exit 1
}

# say <message>
say() {
  echo "attest-macos: $1"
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

# newest_python: the newest python3.<minor> of PATH, python3 without one (mcloud-agent needs a newer one than the
# python3 of macOS)
newest_python() {
  local newest
  newest="$(compgen -c python3. | grep -E '^python3\.[0-9]+$' | sort -t . -k 2 -n -u | tail -n 1)"
  echo "${newest:-python3}"
}

# attested <sha>: the description of the latest status CONTEXT of this login on the commit, when it is a success and
# names the tree; empty otherwise
attested() {
  gh api "repos/${repo}/commits/$1/statuses?per_page=100" --jq "[.[] |
    select(.context == \"${CONTEXT}\" and .creator.login == \"${login}\")][0] |
    select(.state == \"success\" and (.description // \"\" | startswith(\"tree ${tree},\"))) | .description" 2> /dev/null
}

# run_jobs <run id>: the macOS tests and macos-gate (`macos-gate / macos-gate` of the reusable workflow) of the latest
# attempt of the run, a line each: `macos <status> <conclusion>` or `gate <job id>`
run_jobs() {
  gh api "repos/${repo}/actions/runs/$1/jobs?per_page=100" --jq '.jobs[] |
    if (.name | startswith("tests (macos-")) then "macos \(.status) \(.conclusion // "")"
    elif (.name == "macos-gate" or (.name | startswith("macos-gate /"))) then "gate \(.id)"
    else empty end'
}

# rerun <run id> <status> <job id>: the run cancelled when it is not completed, then the job macos-gate and the jobs
# after it run again; the records of the tested trees of the run (its artifacts) stay, unlike with Re-run all jobs
rerun() {
  local id="$1"
  local status="$2"
  local gate="$3"
  local polls=0
  [[ -n "$gate" ]] || return 1
  if [[ "$status" != completed ]]; then
    gh api --method POST "repos/${repo}/actions/runs/${id}/cancel" > /dev/null || return 1
    until [[ "$(gh api "repos/${repo}/actions/runs/${id}" --jq .status)" == completed ]]; do
      polls=$((polls + 1))
      [[ "$polls" -lt "$POLLS" ]] || return 1
      sleep "$POLL_SECONDS"
    done
  fi
  gh api --method POST "repos/${repo}/actions/jobs/${gate}/rerun" > /dev/null
}

# rerun_runs: the runs of CI of the commit whose macOS tests wait for the runner or were cancelled run again; a macOS
# runner that runs the tests is left alone, a failure of the tests on the runner is only reported
rerun_runs() {
  local runs id status jobs action kind job_status conclusion gate
  if ! runs="$(gh api "repos/${repo}/actions/runs?head_sha=${sha}&per_page=100" \
    --jq '.workflow_runs[] | "\(.id) \(.status)"')"; then
    say "the runs of CI of ${sha:0:7} are not read: run their job macos-gate again by hand (Re-run job)"
    return 0
  fi
  while read -r id status; do
    [[ -n "$id" ]] || continue
    jobs="$(run_jobs "$id")" || continue
    action=""
    gate=""
    while read -r kind job_status conclusion; do
      if [[ "$kind" == gate ]]; then
        gate="$job_status"
        continue
      fi
      case "${job_status}:${conclusion}" in
      in_progress:*) action=running ;;
      completed:failure) action=failed ;;
      queued:* | waiting:* | pending:* | requested:* | completed:cancelled | completed:timed_out)
        [[ -n "$action" ]] || action=rerun
        ;;
      esac
    done <<< "$jobs"
    case "$action" in
    rerun)
      if rerun "$id" "$status" "$gate"; then
        say "the run ${id} of CI runs macos-gate and the jobs after it again: macos-gate takes the status"
      else
        say "the run ${id} of CI was not run again: run its job macos-gate again by hand (Re-run job)"
      fi
      ;;
    failed)
      say "the run ${id} of CI: the macOS runner failed the tests, see its log (Re-run job macos-gate takes the status)"
      ;;
    esac
  done <<< "$runs"
}

[[ "$(uname)" == Darwin ]] || die "the macOS tests run on macOS, this is $(uname)"
top="$(git rev-parse --show-toplevel 2> /dev/null)" || die "not a git checkout"
cd "$top" || exit 1
repo="$(github_repo "$(git config --get remote.origin.url)")"
[[ -n "$repo" ]] || die "origin is not a repository of github.com"
[[ -z "$PR" || -z "$REF" ]] || die "PR and REF are both set: one commit at a time"
git fetch --quiet origin || die "git fetch origin failed"
if [[ -n "$PR" ]]; then
  [[ "$PR" =~ ^[0-9]+$ ]] || die "PR=${PR} is not the number of a pull request"
  git fetch --quiet origin "pull/${PR}/head" || die "the pull request #${PR} is not fetched"
  sha="$(git rev-parse FETCH_HEAD)"
  base="$(gh api "repos/${repo}/pulls/${PR}" --jq .base.ref)" || die "the pull request #${PR} is not read"
  # the run of a pull request tests its merge with the base: the same tree only when the base has nothing else
  git merge-base --is-ancestor "origin/${base}" "$sha" ||
    die "the pull request #${PR} is behind ${base}: merge ${base} into it first, the gate takes the tree of the merge"
  what="${repo}#${PR} (${sha:0:7})"
elif [[ -n "$REF" ]]; then
  sha="$(git rev-parse --verify --quiet "refs/remotes/origin/${REF}^{commit}" ||
    git rev-parse --verify --quiet "${REF}^{commit}")" || die "REF=${REF} is not a commit"
  what="${repo}@${sha:0:7} (${REF})"
else
  clean_tree || die "the checkout has local changes: commit and push them, or stash them"
  sha="$(git rev-parse HEAD)"
  what="${repo}@${sha:0:7}"
fi
[[ -n "$PR" || -n "$(git for-each-ref --contains "$sha" refs/remotes/origin refs/tags)" ]] ||
  die "${sha:0:7} is not on a branch of origin: push it first"
tree="$(git rev-parse "${sha}^{tree}")"
login="$(gh api user --jq .login)" || die "the login of gh is not read: gh auth login"

# the tree attested before: on the commit itself, on its parents, on the commit of the cache of this Mac
description=""
on=""
if [[ "$ATTEST_RETEST" != true ]]; then
  cached="$(cat "${CACHE_DIR}/${repo}/${tree}" 2> /dev/null)"
  for candidate in $(git rev-list --parents -n 1 "$sha") $cached; do
    [[ "$(git rev-parse --quiet --verify "${candidate}^{tree}" 2> /dev/null)" == "$tree" ]] || continue
    description="$(attested "$candidate")"
    if [[ -n "$description" ]]; then
      on="$candidate"
      break
    fi
  done
fi

if [[ "$on" == "$sha" ]]; then
  say "${what} is attested already: ${description}"
elif [[ -n "$on" ]]; then
  say "the tree of ${what} is attested on ${on:0:7}: no tests, its status is set on ${sha:0:7}"
else
  junit="$(mktemp -d)"
  worktree=""
  trap 'rm -rf "$junit"; [[ -z "$worktree" ]] || git -C "$top" worktree remove --force "$worktree"' EXIT
  if [[ -n "$PR" || -n "$REF" ]]; then
    worktree="${junit}.worktree"
    git worktree add --quiet --detach "$worktree" "$sha" || die "no worktree of ${sha:0:7}"
    cd "$worktree" || exit 1
  fi
  if [[ ! -d .venv ]]; then
    "$(newest_python)" -m venv .venv || die "no .venv"
  fi
  say "make lint test of ${what}"
  make lint || die "make lint failed: nothing is attested"
  JUNIT_DIR="$junit" make test || die "make test failed: nothing is attested"
  # what was tested is the commit: the tests changed no file and HEAD did not move
  clean_tree || die "the tests changed the checkout: nothing is attested"
  [[ "$(git rev-parse HEAD)" == "$sha" ]] || die "HEAD moved while the tests ran: nothing is attested"
  tests="$(cat "$junit"/*.xml 2> /dev/null | grep -c '<testcase')"
  skipped="$(cat "$junit"/*.xml 2> /dev/null | grep -c '<skipped')"
  [[ "$tests" -gt 0 ]] || die "make test wrote no JUnit XML into JUNIT_DIR: nothing is attested"
  description="tree ${tree}, macOS $(sw_vers -productVersion), bash ${BASH_VERSION%%(*}, ${tests} tests (${skipped} skipped)"
fi

if [[ "$on" != "$sha" ]]; then
  gh api --method POST "repos/${repo}/statuses/${sha}" -f state=success -f context="$CONTEXT" \
    -f description="$description" > /dev/null || die "the commit status was not set"
  say "${what} '${CONTEXT}' = success by ${login}: ${description}"
fi
mkdir -p "${CACHE_DIR}/${repo}" && echo "${on:-$sha}" > "${CACHE_DIR}/${repo}/${tree}"

if [[ "$ATTEST_RERUN" == false ]]; then
  say "the runs of CI started before take the status after Re-run job of macos-gate, not after Re-run failed jobs"
else
  rerun_runs
fi

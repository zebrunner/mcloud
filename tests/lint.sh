#!/bin/bash
# Static checks of the project files, every linter run is a check (also in JUnit XML with JUNIT_DIR);
# the tools: pip install -r tests/requirements-lint.txt (hadolint on macOS: brew install hadolint).
# The same file in all the MCloud repositories, synced from zebrunner/mcloud-conventions (CONVENTIONS.md):
# the settings and the checks of the project are in tests/lint_project.sh.
source "$(dirname "$0")/lib.sh"
cd "$REPO" || exit 1

# The settings of the project, tests/lint_project.sh changes them
# the shell scripts: bash -n, shellcheck and the rules of CONVENTIONS.md
scripts=()
# the scripts formatted by shfmt, the scripts when it is empty (e.g. templates that are checked after rendering)
sources=()
# the generated files kept byte for byte and the build output: no text file checks
generated=()
# the files indented with tabs
tab_files=(Makefile)
# the Dockerfiles of hadolint
dockerfiles=(Dockerfile)
# the tools of the project checks
tools=()
# the checksums of the shared files written by the sync of mcloud-conventions, empty in mcloud-conventions itself
manifest=.mcloud-conventions
# the release in work of a repository that is not migrated, checked when it exists: without it the version is the tag
# of the release (CONVENTIONS.md#versions); empty in mcloud-conventions itself (its releases are the tags v1, v2)
version_file=VERSION

# project_checks: the sections of the project, after markdown; they may add rendered scripts to scripts
# (the default, tests/lint_project.sh usually redefines it)
# shellcheck disable=SC2329
project_checks() {
  :
}

# shellcheck source=lint_project.sh
source tests/lint_project.sh

# sha256: the SHA-256 of stdin
sha256() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum | cut -d ' ' -f 1
  else
    shasum -a 256 | cut -d ' ' -f 1
  fi
}

# shared_sum <path>[#block]: the SHA-256 of a shared file, or of the shared block of a file (the marker lines included;
# in Markdown they are link reference definitions, a `#` line is a heading there)
shared_sum() {
  local file="${1%#block}"
  [[ -f "$file" ]] || return 0
  if [[ "$1" == *".md#block" ]]; then
    sed -n '/^\[\/\/\]: <> (>>> mcloud-conventions/,/^\[\/\/\]: <> (<<< mcloud-conventions/p' "$file" | sha256
  elif [[ "$1" == *"#block" ]]; then
    sed -n '/^# >>> mcloud-conventions/,/^# <<< mcloud-conventions/p' "$file" | sha256
  else
    sha256 < "$file"
  fi
}

missing=""
for tool in actionlint hadolint pymarkdown shellcheck shfmt yamllint "${tools[@]}"; do
  command -v "$tool" > /dev/null 2>&1 || missing="${missing} ${tool}"
done
if [[ -n "$missing" ]]; then
  fail "lint tools are installed" "missing:${missing}" \
    "missing tools:${missing} (pip install -r tests/requirements-lint.txt, hadolint on macOS: brew install hadolint)"
  finish
fi

section "yaml"
run_check "yamllint" yamllint --strict .

section "GitHub workflows"
# the files are listed: actionlint looks for the project by .git otherwise, and the sources may come without it
run_check "actionlint" actionlint .github/workflows/*.yml

section "Dockerfile"
for dockerfile in "${dockerfiles[@]}"; do
  run_check "hadolint ${dockerfile}" hadolint "$dockerfile"
done

# the files of the project but the generated ones
prune=(-name .git -o -name .venv -o -name .idea)
for path in "${generated[@]}"; do
  prune+=(-o -path "./${path}")
done

section "markdown"
markdown_files=()
while IFS= read -r file; do
  markdown_files+=("$file")
done < <(find . \( "${prune[@]}" \) -prune -o -type f -name '*.md' -print | sort)
run_check "pymarkdown" pymarkdown scan "${markdown_files[@]}"

section "README"
if [[ -f Dockerfile ]]; then
  # every env var of the image is documented
  env_vars="$(sed -n -E 's/^(ENV)?[[:space:]]+([A-Z][A-Z0-9_]*)=.*/\2/p; s/^ENV ([A-Z][A-Z0-9_]*)=.*/\1/p' Dockerfile | sort -u)"
  check "README documents every env var of the Dockerfile" "" \
    "$(for var in $env_vars; do grep -qF "\`${var}\`" README.md || echo "${var} is missing in README.md"; done)"
  check_contains "the image is labeled Apache-2.0" 'org.opencontainers.image.licenses="Apache-2.0"' "$(cat Dockerfile)"
fi
# the license of CONVENTIONS.md: LICENSE and the README section
check_contains "LICENSE is the Apache License 2.0" "Apache License" "$(head -3 LICENSE 2> /dev/null)"
check_contains "README links LICENSE" "[Apache License 2.0](LICENSE)" "$(cat README.md)"
# the headings of level 2 outside of the code blocks
check "the last section of README is License" "## License" \
  "$(awk '/^(```|~~~)/ { code = !code } !code && /^## / { last = $0 } END { print last }' README.md 2> /dev/null)"

# the page of the image in the ECR Public Gallery, set by the publish job (README.md#the-gallery of mcloud-conventions)
if [[ -d .github/gallery ]]; then
  section "gallery"
  check "the files of .github/gallery are description.txt, about.md and usage.md" "" \
    "$(find .github/gallery -mindepth 1 ! -name description.txt ! -name about.md ! -name usage.md | sort)"
  check "the short description of the gallery is set" "" \
    "$(grep -q '[^[:space:]]' .github/gallery/description.txt 2> /dev/null || echo ".github/gallery/description.txt is empty")"
  check "the texts of the gallery fit the limits of ECR Public" "" \
    "$(for limit in description.txt:1024 about.md:25600 usage.md:25600; do
      file=".github/gallery/${limit%%:*}"
      [[ -f "$file" ]] || continue
      text="$(cat "$file")"
      ((${#text} <= ${limit#*:})) || echo "${file}: ${#text} characters, ECR Public takes ${limit#*:}"
    done)"
fi

# the documentation whose change alone does not run the tests again (README.md#the-tested-trees of mcloud-conventions):
# only the patterns of the documentation, and no file of the tests is left out of the key of the code
if [[ -f .github/tested-tree-ignore ]]; then
  section "tested tree"
  patterns="$(sed -E 's/#.*//; s/[[:space:]]//g' .github/tested-tree-ignore | grep -v '^$')"
  check "the patterns of .github/tested-tree-ignore are documentation (CONVENTIONS.md#yaml-and-github-actions)" "" \
    "$(grep -vxE '\*\*/\*\.md|docs/\*\*|LICENSE|\.github/gallery/\*\*' <<< "$patterns" | sed 's/^/not a pattern of the documentation: /')"
  if git rev-parse --git-dir > /dev/null 2>&1; then
    check "no file of tests/ is left out of the key of the code" "" \
      "$(while IFS= read -r pattern; do
        [[ -z "$pattern" ]] || git ls-files -- ":(top,glob)${pattern}"
      done <<< "$patterns" | grep '^tests/' | sed 's/^/left out of the key: /')"
  else
    skip_check "no file of tests/ is left out of the key of the code" "not a git checkout"
  fi
fi

section "version"
if [[ -n "$version_file" && -e "$version_file" ]]; then
  # one line, the version only: the tag of the next release of a repository that is not migrated (CONVENTIONS.md#versions)
  version="$(cat "$version_file" 2> /dev/null)"
  check "${version_file} is the release in work, e.g. 3.1" "" \
    "$([[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] || echo "${version_file}: '${version}' is not a version (CONVENTIONS.md#versions)")"
elif [[ -n "$version_file" ]]; then
  pass "no ${version_file}: the version is the tag of the release (CONVENTIONS.md#versions)"
else
  pass "no release in work: the releases are the tags of the major versions"
fi

project_checks

section "shell"
[[ ${#sources[@]} -gt 0 ]] || sources=("${scripts[@]}")
for script in "${scripts[@]}"; do
  run_check "bash -n ${script#"${WORK}/"}" bash -n "$script"
done
run_check "shellcheck" shellcheck --severity=info "${scripts[@]}"
# style of .editorconfig
run_check "shfmt" shfmt -d "${sources[@]}"
# the rules of CONVENTIONS.md that shfmt and shellcheck do not check, the comment lines are skipped
check "tests use [[ ]] only" "" \
  "$(grep -nE '(^|[[:space:];&|(!])\[[[:space:]]' "${scripts[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#')"
check "functions are defined without the function keyword" "" \
  "$(grep -nE '^[[:space:]]*function[[:space:]]' "${scripts[@]}")"

section "shared files"
# the shared files are changed in zebrunner/mcloud-conventions, its sync brings them here with their checksums
if [[ -z "$manifest" ]]; then
  pass "the shared files are the sources of mcloud-conventions"
elif [[ ! -f "$manifest" ]]; then
  fail "${manifest} lists the shared files" "${manifest} is missing" "the sync of zebrunner/mcloud-conventions writes it"
else
  while read -r sum path; do
    [[ -z "$sum" || "$sum" == "#"* ]] && continue
    if [[ "$(shared_sum "$path")" == "$sum" ]]; then
      pass "${path} is the one of mcloud-conventions"
    else
      fail "${path} is the one of mcloud-conventions" "${path} is changed here" \
        "a shared file is changed in https://github.com/zebrunner/mcloud-conventions, its sync opens a pull request here"
    fi
  done < "$manifest"
fi

section "text files"
# every text file of the project but the generated ones
text_files=()
while IFS= read -r file; do
  grep -Iq '' "$file" 2> /dev/null && text_files+=("$file")
done < <(find . \( "${prune[@]}" \) -prune -o -type f -print | sort)
check "ASCII characters only" "" "$(LC_ALL=C grep -n '[^[:print:][:space:]]' "${text_files[@]}")"
check "LF line ends" "" "$(grep -l $'\r' "${text_files[@]}")"
check "no trailing whitespace" "" "$(grep -nE '[[:blank:]]+$' "${text_files[@]}")"
check "a final newline" "" "$(for file in "${text_files[@]}"; do [[ -z "$(tail -c 1 "$file")" ]] || echo "$file"; done)"
tabbed="$(grep -l $'\t' "${text_files[@]}")"
for file in "${tab_files[@]}"; do
  tabbed="$(grep -vxF "./${file}" <<< "$tabbed")"
done
check "tabs only in ${tab_files[*]}" "" "$tabbed"

[[ "$FAILED" -eq 0 ]] && echo "lint: ok"
finish

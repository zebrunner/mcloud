# Conventions

The conventions of the style, the formatting and the tooling of the Zebrunner MCloud repositories:

- [appium](https://github.com/zebrunner/appium)
- [mcloud-android-connector](https://github.com/zebrunner/mcloud-android-connector)
- [mcloud-ios-connector](https://github.com/zebrunner/mcloud-ios-connector)
- [mcloud-device](https://github.com/zebrunner/mcloud-device)
- [mcloud-grid](https://github.com/zebrunner/mcloud-grid)
- [mcloud-agent](https://github.com/zebrunner/mcloud-agent)
- [mcloud](https://github.com/zebrunner/mcloud)
- [mcloud-dummy](https://github.com/zebrunner/mcloud-dummy)
- [mcloud-mdm](https://github.com/zebrunner/mcloud-mdm)

Outside of them: [stf](https://github.com/zebrunner/stf), the fork of DeviceFarmer STF, keeps the tooling of upstream (the npm scripts, its own linters, `ZEBRUNNER.md`), its `Makefile` has the targets of [Makefile](#makefile) without the shared block: `help`, `check`, `lint` and `test` over the npm scripts, `build` and `push` of the image. artifacts-uploader (the uploader image) has no conventions.

This file is the same in all of them: a change of a convention is made in every repository, and a new repository starts with a copy of it and of the shared files listed below. Most of the rules are checked by `make lint`; the rest is kept by review. The rules that come from the kind of a project (Java, Ansible) are in [Project rules](#project-rules).

## Contents

- [Repository layout](#repository-layout)
- [Shared files](#shared-files)
- [Checks](#checks)
- [All files](#all-files)
- [Shell scripts](#shell-scripts)
- [Tests](#tests)
- [Dockerfile](#dockerfile)
- [YAML and GitHub Actions](#yaml-and-github-actions)
- [Markdown](#markdown)
- [Makefile](#makefile)
- [Versions](#versions)
- [License](#license)
- [Private values](#private-values)
- [Git](#git)
- [Project rules](#project-rules)
- [New repository checklist](#new-repository-checklist)

## Repository layout

| Path | What it is |
| --- | --- |
| `Dockerfile` | the image (mcloud-agent and mcloud have none) |
| `entrypoint.sh`, `util/`, `bin/` | the scripts and binaries of the image (`files/` in appium, `src/` in mcloud-grid, `roles/` in mcloud-agent, `cmd/` and `internal/` in mcloud-dummy and mcloud-mdm) |
| `tests/lib.sh` | the shared helpers of the test scripts; `tests/project_lib.sh` the helpers of the project |
| `tests/lint.sh` | the static checks of `make lint`; `tests/lint_project.sh` the settings and the checks of the project |
| `tests/release.sh` | `make release`, the pull request of a release; `tests/release_pins.sh` the pins of the release of the project, see [Versions](#versions) |
| `tests/<subject>_test.sh` | a test script; the docker ones are listed in `DOCKER_TESTS` of the `Makefile` |
| `tests/requirements-lint.txt` | the pinned linters, installed into `.venv` by `make lint` |
| `Makefile` | the entry point of all the checks: `make help` |
| `VERSION` | the release in work of a repository that is not migrated yet, see [Versions](#versions); a migrated repository has none |
| `.github/workflows/ci.yml` | CI, runs the same checks as `make check` |
| `.github/gallery/` | the page of the image in the ECR Public Gallery: `description.txt`, `about.md`, `usage.md` (README.md#the-gallery of mcloud-conventions) |
| `.github/dependabot.yml` | weekly updates of the actions, the base image, the packages of the project and its own linters, one pull request per ecosystem; the shared linters are ignored, they are updated in mcloud-conventions (see [YAML and GitHub Actions](#yaml-and-github-actions)) |
| `.github/tested-tree-ignore` | the documentation whose change alone does not run the tests again (see [YAML and GitHub Actions](#yaml-and-github-actions)) |
| `.editorconfig` | the formatting of every file type, also the style of shfmt |
| `.gitignore`, `.dockerignore` | what git and the docker build context skip |
| `.hadolint.yaml`, `.shellcheckrc`, `.yamllint`, `.pymarkdown` | the configuration of the linters |
| `README.md` | the user documentation of the image |
| `AGENTS.md` | the instructions for the AI coding agents, see [Shared files](#shared-files) |
| `CONVENTIONS.md` | this file |
| `.mcloud-conventions` | the checksums of the shared files, written by the sync of mcloud-conventions |
| `LICENSE` | the Apache License 2.0, see [License](#license) |

## Shared files

The shared files live in [mcloud-conventions](https://github.com/zebrunner/mcloud-conventions) and are changed there only:

- the whole files, the same in every repository: `CONVENTIONS.md`, `LICENSE`, `.shellcheckrc`, `.pymarkdown`, `tests/lib.sh`, `tests/lint.sh`, `tests/release.sh` of `make release`; in the images of shell scripts also the debug mode `util/debug.sh` and the logger `util/logger.sh` (`files/util/` in appium) with their tests `tests/debug_test.sh` and `tests/logger_test.sh`; in mcloud and mcloud-agent also `patch/curve_keygen.py`, the CURVE keys of STF, `patch/ui.sh`, the [terminal output](#terminal-output), and `patch/completion.sh`, the [completion](#completion), and `tests/attest-macos.sh` of `make attest-macos` (see [YAML and GitHub Actions](#yaml-and-github-actions));
- the shared blocks of `.editorconfig`, `.gitignore`, `tests/requirements-lint.txt` and `Makefile`: the lines between `# >>> mcloud-conventions` and `# <<< mcloud-conventions`, the other lines are the project part;
- the shared block of `AGENTS.md`, the rules of the AI coding agents: the lines between `[//]: <> (>>> mcloud-conventions)` and `[//]: <> (<<< mcloud-conventions)` (link reference definitions, a `#` line is a heading in Markdown), the other lines are the project part: the title and the sections after the block, what the agents need to know of the repository.

A merge into mcloud-conventions syncs them: its workflow opens (or updates) the pull request `mcloud-conventions-sync` into `develop` of every repository it changes, which is reviewed and merged like any other one. The sync also writes `.mcloud-conventions`, the checksums of the shared files and blocks, and `make lint` fails when one of them is changed in the repository.

The project parts of the shared files:

- `tests/lint.sh`: the settings and the checks of the project are in `tests/lint_project.sh`: `scripts`, `sources`, `generated`, `tab_files`, `dockerfiles`, `tools`, and the function `project_checks` for the project sections, which run after `markdown`;
- `tests/lib.sh`: the helpers of the project tests are in `tests/project_lib.sh`, which `tests/lib.sh` sources when it exists;
- `.github/workflows/ci.yml`: the `lint` job is the reusable workflow `zebrunner/mcloud-conventions/.github/workflows/lint.yml@v1`.

These files have a shared part and a project part kept by review:

| File | Project part |
| --- | --- |
| `.yamllint` | the rules after the shared ones (mcloud-agent) |
| `.dockerignore` | the comment with the paths the image build needs |
| `.hadolint.yaml` | the ignored rules, each one with its reason |
| `.github/workflows/ci.yml` | the jobs after `lint`, the timeouts, the OS matrix |
| `.github/dependabot.yml` | the ecosystems of the project (e.g. `maven`); `docker` only when the base image can be updated without a manual change; `pip` only for the project linters |

## Checks

`make check` runs everything CI runs, every step runs and the failed ones fail the target:

| Target | What it runs | Needs |
| --- | --- | --- |
| `make lint` | `tests/lint.sh`: yamllint, actionlint, hadolint, pymarkdown, `bash -n`, shellcheck, shfmt, the text file checks below, every env var of the Dockerfile in the README, the [license](#license), `.github/gallery/`, `.github/tested-tree-ignore`, `VERSION` when it exists, the shared files and the project checks | Python 3 (the tools are installed into `.venv`); on macOS `brew install hadolint` |
| `make test` | the tests without docker and devices, the tools are stubs (see [Project rules](#project-rules)) | bash, the tools of the project |
| `make docker` | the tests of the image: its build, contents and startup | Docker |

- The linters are pinned in `tests/requirements-lint.txt` as `name==version` and updated by Dependabot: the shared ones in mcloud-conventions, the project ones in the repository.
- The `shared files` section checks the shared files and blocks against `.mcloud-conventions`, see [Shared files](#shared-files).
- shellcheck runs with `--severity=info`: every finding is fixed, or disabled on the line above with the reason (see [Shell scripts](#shell-scripts)).
- shfmt takes its style from `.editorconfig`, it has no flags of its own.
- The text file checks of `tests/lint.sh` cover every text file but `.git`, `.venv`, `.idea` and the `generated` paths: no non-ASCII and control characters, no CR, no trailing whitespace, a final newline, tabs only in `tab_files`.
- Every check prints `ok   - <description>` or `FAIL - <description>` with the details, and with `JUNIT_DIR` set it is also written as JUnit XML, which CI shows in the job summary and as annotations.

## All files

- UTF-8 with ASCII characters only: `-`, `...`, `->` instead of the typographic dash, ellipsis or arrow.
- LF line ends, a final newline, no trailing whitespace.
- Indentation by spaces, 2 per level: shell, YAML, JSON, JavaScript; 4 for Java. Tabs only in the `Makefile` (and `pom.xml`).
- The continuation lines of a Dockerfile instruction are indented by 4 spaces (see [Dockerfile](#dockerfile)).
- Generated files (e.g. the Appium patch of appium) are kept byte for byte: `.editorconfig` unsets the formatting for them and `tests/lint.sh` lists them in `generated`.
- The line length is not limited for shell and Markdown, YAML allows 160 characters; keep the code lines readable, around 120 characters.
- The comments are in English, short and to the point: why the code does something, not what it does.

## Shell scripts

### Format

The format is the one of shfmt with `.editorconfig`: 2 spaces, a space after a redirect operator (`> /dev/null`, `2> /dev/null`, `<<< "$x"`), `then` and `do` on the line of `if`, `for` and `while`, a long pipeline is split after `|` or `&&` with the next line indented.

```bash
#!/bin/bash

# wait_for <seconds> <command...>: runs the command every second until it succeeds, fails after the timeout
wait_for() {
  local timeout="$1"
  local start="$SECONDS"
  until "${@:2}" > /dev/null 2>&1; do
    if [[ $((SECONDS - start)) -ge "$timeout" ]]; then
      return 1
    fi
    sleep 1
  done
}
```

### Rules

- The shebang is `#!/bin/bash`, the scripts are bash scripts; `/bin/sh` code is only in the Dockerfile (`RUN`, the shell form of `HEALTHCHECK`).
- Tests with `[[ ]]`, never `[ ]` or `test`; arithmetic with `$(( ))` or `(( ))`.
- Command substitution with `$( )`, never backticks.
- Functions are defined as `name() {`, without the `function` keyword, and use `local` for their variables.
- A function has a comment line above it: `# name <arguments>: what it does or returns`.
- The expansions are quoted (`"$var"`, `"${array[@]}"`) unless word splitting is intended, and then a comment says why.
- Braces when the name is followed by a name character or for an expansion with an operator: `"${name}_suffix"`, `"${VAR:-default}"`, `"${var%%.*}"`; `"$var"` and `"${var}"` are both fine otherwise, keep one of them within a file.
- Another script is sourced with `.` or `source` and a `# shellcheck source=<path relative to the script>` line above it when its path is the one inside the image.
- A shellcheck finding is disabled only on the line above the code with the reason: `# <reason>` and `# shellcheck disable=SC2016`.
- The scripts of the image do not use `set -e`: they check the status of the commands that can fail and exit with the code of [Exit codes](#exit-codes). A tool script of `scripts/` that must stop on the first error starts with `set -euo pipefail`.
- Long scripts are split into sections with a `#### <Section>` comment line.

### Naming

| What | Style | Example |
| --- | --- | --- |
| env vars of the image, exported vars, constants | `UPPER_SNAKE_CASE` | `DEVICE_UDID`, `MIN_ANDROID` |
| variables and functions of the scripts of an image | `lowerCamelCase` | `isConfigValid`, `exitIfAdbServerStopped()` |
| variables and functions of the [host scripts](#host-scripts) | `snake_case` | `create_containers()` |
| variables and functions of `tests/`, `scripts/` | `snake_case` | `check_contains()`, `diff_file` |
| file names | `kebab-case.sh`; `<subject>_test.sh` for the tests | `build-patch.sh`, `entrypoint_test.sh` |

The env vars of tools keep the names of the tools (e.g. `npm_config_cache`).

### Logging

- Every shell script of an image (the exceptions: [Project rules](#project-rules)) sources `util/logger.sh` itself (`. /opt/...` with a `# shellcheck source=` line) and logs with `logger <LEVEL> <message>`: `[dd/mm/YYYY HH:MM:SS] [LEVEL] message`, the levels are `DEBUG`, `INFO`, `WARN`, `ERROR` and `LOGGER_LEVEL` sets the minimum one.
- The messages are sentences: `logger "ERROR" "Device ${DEVICE_UDID} is not connected!"`.
- A script whose stdout is data (e.g. a JSON generator) logs to stderr: `logger "ERROR" "..." >&2`.
- `echo` is for data only: files, pipes, the output of a generator.
- The first line of the entrypoint is `loggerBanner <service> <version> [<fact>...]`, see [Terminal output](#terminal-output).
- The level is colored on a terminal only (`LOGGER_COLOR=auto`, `always`, `never`; `NO_COLOR`): the lines of `docker logs` stay plain.
- `DEBUG=true`, `DEBUG_TIMEOUT` and `VERBOSE=true` of `util/debug.sh` are supported by every shell entrypoint.

### Host scripts

The scripts that run on the hosts, not in an image (`zebrunner.sh` and `patch/*.sh` of mcloud-agent and mcloud, the script templates of mcloud-agent):

- bash 3.2 compatible: macOS runs them too;
- `snake_case`, see [Naming](#naming);
- the messages are for a person at the terminal, not the log lines of `util/logger.sh`: they are printed with the functions of `patch/ui.sh` (see [Terminal output](#terminal-output)), `echo` and `printf` are for data (e.g. `version`, a table, a join string).

### Terminal output

One style for every MCloud repository: a lime accent on a dark terminal, badges for the titles, colored dots for the statuses, a heavy line under the banner and thin lines after the sections. The host scripts print it with `patch/ui.sh` (shared, see [Shared files](#shared-files)); the source files stay ASCII, the glyphs are written as the bytes of their UTF-8 (`$'\xe2\x94\x81'` in bash, `"\u2501"` in Go and Java).

| Element | Function of `patch/ui.sh` | Look |
| --- | --- | --- |
| banner | `ui_banner <product> [<version>]` | the badge `ZEBRUNNER`, the product in bold, the version at the right, a heavy line (U+2501) under them |
| section | `ui_section <title> [<counter>] [<detail>]` | the title in upper case as a badge, a thin line (U+2500), the counter (e.g. `1/3`) at the right; the detail (e.g. a folder) muted under it |
| status | `ui_ok`, `ui_info`, `ui_warn`, `ui_fail` `<message> [<fix>]` | a green, amber or red dot (U+25CF), a muted circle (U+25CB) for info; `fix <command>` under it after a branch (U+2514); both wrapped under themselves |
| callout | `ui_callout <warn\|error\|note> <text> [<title>]` | a bar (U+2503) at the left of `WARNING`, `ERROR` or `NOTE` and of the wrapped text, after an empty line (one only after a section or a paragraph) |
| text | `ui_paragraph <text>`, `ui_step <number> <text>` | a paragraph, a numbered step: wrapped to the width, an empty line after them |
| table | `ui_table_head <text>` | the header of a table muted, the same text without colors; the rows are `printf` of the caller (data) |
| prompt | `read -r -p "$(ui_prompt <question> [<hint>])"` | a lime pointer (U+25B8), the question, the muted hint `[Y/n]` |
| help | `ui_usage`, `ui_help_group`, `ui_help_cmd <command> <arguments> <description>` | the groups of commands as badges, the commands in bold, the arguments muted, the descriptions aligned |
| summary | `ui_summary <passed> <warnings> <problems>` | a thin line and the counts as green, amber and red badges |
| spinner | `ui_spin <message> <command...>` | a braille spinner on a terminal while a command without input runs, then its status; its output when it fails |
| secondary text | `ui_muted <text>`, `ui_rule` | muted text (e.g. where to get help), a thin line |

- The colors: on a terminal only, without `NO_COLOR` and `TERM=dumb`; `UI_COLOR=always` or `never` overrides it. 24-bit with `COLORTERM=truecolor` or `24bit`, else the 256 colors of xterm. Without colors the statuses are the words `ok`, `info`, `warn`, `FAIL` and the badges `[ TITLE ]`, so a log of CI stays readable.
- The glyphs: Unicode with a UTF-8 locale (`LC_ALL`, `LC_CTYPE`, `LANG`), else ASCII (`=`, `-`, `*`, `` `- ``, `|`, `>`); `UI_ASCII=true` forces ASCII.
- The width: the terminal up to 80 columns, at least 40. The text is wrapped at the spaces; a longer word (a path, a URL, a command) stays whole on its own line, so it can be copied.
- The services keep the format of their logs (see [Logging](#logging), [Java](#java), [Go](#go)); their first log line is `<U+2501><U+2501> <service> <version> <U+00B7> <fact> ...` (e.g. the UDID of the device, the port): `loggerBanner` of `util/logger.sh`, the message of the first `slog` line in Go, the message of the first JSON line in Java.

### Completion

`patch/completion.sh` (shared, see [Shared files](#shared-files)) completes `zebrunner.sh`, `./zebrunner.sh` and `zebrunner-farm` in bash and zsh: `eval "$(./zebrunner.sh completion bash)"` in `~/.bashrc` (`zsh` and `~/.zshrc` for zsh), the deploy of mcloud-agent installs it for `zebrunner-farm`. It asks the program of the command line for the candidates, so one file serves every repository:

- `<program> __complete <index> <words...>` prints the candidates of the word `<index>` (1 is the first word after the program), one per line, all of them: the completion keeps the ones of the typed prefix. The words are the ones of the command line after the program, the last one may be empty (a new word).
- `__complete` answers at once and changes nothing: no docker, no network, no file written, no question; it is handled before the checks and the setup of the program, and prints nothing else on stdout.
- The completion runs only a program of the current user or of root that the group and the others cannot write: a TAB in a strange folder does not run its `zebrunner.sh`.
- `<program> completion bash|zsh` prints `patch/completion.sh` for the eval.

### Exit codes

The entrypoint of a container started with a restart policy exits with:

- `0` for a problem a restart does not fix (an invalid configuration, a device that needs a person), so the restarts stop;
- `1` for a problem a restart may fix, so the container is started again;
- another code only when a caller expects it (e.g. `101` of appium), documented in the README.

The configuration is validated before anything starts: every invalid variable is logged, then the entrypoint exits with `0`.

## Tests

- A test script sources `tests/lib.sh` first, goes to `$REPO` and ends with `finish`:

  ```bash
  #!/bin/bash
  # Tests of util/logger.sh: the levels and the format.
  source "$(dirname "$0")/lib.sh"
  cd "$REPO" || exit 1

  section "levels"
  check "INFO is the default level" "1" "$(LOGGER_LEVEL= bash -c 'source util/logger.sh; logger DEBUG x; echo $?')"

  finish
  ```

- The checks are grouped by `section`; the assertions are `check`, `check_contains`, `check_not_contains`, `run_check`, or `pass`/`fail` for the rest; `skip_check` records a check that cannot run, `skip` the whole script (`require_cmd`, `require_os`).
- The tools of the image are replaced by stubs (`stub`, `record_stub`, `calls`) in `${WORK}/bin` at the front of `PATH`, so `make test` needs no docker and no device.
- The temporary files go to `$WORK`, removed on exit; a script frees its other resources (containers, ...) in its own `cleanup()`, which replaces the empty one of `tests/lib.sh`: never a new `trap ... EXIT`.
- The docker tests build the image once, `IMAGE` overrides its tag and `REBUILD=true` forces a new build.
- `tests/lib.sh`, `tests/lint.sh`, `util/debug.sh`, `util/logger.sh`, `patch/ui.sh`, `patch/completion.sh`, `tests/attest-macos.sh` and `tests/release.sh` run on the macOS system bash 3.2 (no `mapfile`, no associative arrays, no `${var^^}`); a test of a script of the image may need bash 4+ like the image (`brew install bash`).

## Dockerfile

```dockerfile
FROM alpine:3.25.1@sha256:<digest>

# the defaults of the configuration, all of them are documented in README.md
ENV DEVICE_UDID="" \
    POLLING_SEC=5 \
    # Debug mode
    DEBUG=false \
    DEBUG_TIMEOUT=3600 \
    VERBOSE=false

WORKDIR /opt/zebrunner/

# gcompat is needed by the glibc build of the tool
RUN apk add --no-cache \
        bash=5.3.9-r2 gcompat=1.1.0-r5 && \
    wget -q -O /tmp/tool.zip https://example.com/tool-1.2.3.zip && \
    echo "<sha256>  /tmp/tool.zip" > /tmp/tool.sha256 && \
    sha256sum -c /tmp/tool.sha256 && \
    rm -rf /tmp/tool.zip /tmp/tool.sha256

COPY util/ /opt/zebrunner/util/
COPY entrypoint.sh /opt/zebrunner/

ARG VERSION=dev
LABEL org.opencontainers.image.title="Zebrunner MCloud <name>" \
      org.opencontainers.image.description="<one line>" \
      org.opencontainers.image.source="https://github.com/zebrunner/<repository>" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.version="${VERSION}"

ENTRYPOINT ["/opt/zebrunner/entrypoint.sh"]

HEALTHCHECK --interval=20s --timeout=5s --start-period=120s --retries=3 \
    CMD ["sh", "-c", "<check>"]
```

- Everything is pinned: the base image by version (and digest where Dependabot updates it), the packages by version (`name=version-rN` for apk), the drivers and the npm packages by version, a download by its version and SHA-256 checked with `sha256sum -c`.
- The comments are `#` lines, the instructions are upper case.
- The continuation lines are indented by 4 spaces, the package names of an install command by 8; `&& \` ends a continued line.
- `${VAR}` with braces for the variables in the instructions; an empty default is `""`.
- `ENV` lists every variable of the configuration with its default, grouped by `#` comments; each one is documented in the README.
- `ENTRYPOINT`, `CMD` and `HEALTHCHECK` in the exec form; `sh -c` inside it when an env var is expanded.
- The layers go from the rarely to the often changed ones, the downloads are removed in the `RUN` that made them.
- The OCI labels with `ARG VERSION=dev`, the build passes the version: `--build-arg VERSION=<tag>`; `org.opencontainers.image.licenses="Apache-2.0"` (see [License](#license)).
- A hadolint rule is ignored for one instruction with `# hadolint ignore=<rule>` above it, for the whole file in `.hadolint.yaml`; both with the reason in a comment.
- `.dockerignore` keeps the build context to the files the image needs: `.git`, `.github`, `.idea`, `.venv`, `tests`, `*.md`, `.DS_Store` are excluded everywhere, and the files the image does not take (the shared files `.editorconfig`, `.gitignore`, `.hadolint.yaml`, `.mcloud-conventions`, `.pymarkdown`, `.shellcheckrc`, `.yamllint`, the `Makefile`, `VERSION`): a change of a file of the context builds the image of `develop` again (README.md#the-skipped-builds of mcloud-conventions).

## YAML and GitHub Actions

- Every YAML file starts with `---`, 2 spaces, lines up to 160 characters, booleans only `true` and `false`, strings in double quotes when they need quotes (yamllint `--strict` with `.yamllint`).
- A comment is `#` and a space, at least one space after the content.
- The workflow is `.github/workflows/ci.yml`: `push` and `pull_request` on `develop` and `main`, `merge_group` (`types: [checks_requested]`) on `develop` and `main`, which every required check runs on (README.md#the-merge-queue of mcloud-conventions), `push` of the tags of the releases (`tags: ["[0-9]*"]`) and `workflow_dispatch`; `concurrency` cancels the outdated runs of a pull request; `permissions: contents: read`.
- The `lint` job is the reusable workflow of mcloud-conventions: `uses: zebrunner/mcloud-conventions/.github/workflows/lint.yml@v1` (`with: java-version` for the Maven checks). It skips its steps on the code that passed it before: the key is every file of the checkout (the documentation too) with the salt of `lint.yml`, the image of the runner and the JDK (README.md#the-tested-trees of mcloud-conventions); the caller adds no permission.
- The other jobs are `tests`, `docker` (those that apply, plus the project ones), each with `timeout-minutes` (10 unless the project needs more) and a JUnit report step `mikepenz/action-junit-report` with `annotate_only: true`, `detailed_summary: true`, `require_tests: true`.
- The `tests` job runs the tests of `make test`; the JUnit report step is enough for it, an artifact only when the job has more to keep (e.g. the XML of every OS of a matrix, the coverage). The `docker` job uploads its JUnit XML as the artifact `junit-docker` (`junit-docker-<test>` of every test of a matrix; with its other reports when it has them), the `lint` job as `junit-lint`.
- The repositories of an image have the `publish` job after the checks: the reusable workflow `uses: zebrunner/mcloud-conventions/.github/workflows/docker-publish.yml@v1` with `needs` of all the other jobs, `if: github.event_name == 'push' && (github.ref == 'refs/heads/develop' || startsWith(github.ref, 'refs/tags/'))` and `permissions: contents: read, id-token: write`; it pushes the image of a merge into `develop` that changes the inputs of the image (README.md#the-skipped-builds of mcloud-conventions) and of every release (see [Versions](#versions)) with the role `github-actions-ecr-push-<repository>`, which trusts only this workflow at `v1` on `develop` and on the tags of the repository and pushes and deletes only its images: the job is not copied into the repository, a new image needs its role (README.md of mcloud-conventions). With `develop-latest` (`<version>-develop-latest` with `VERSION`) it sets the page of the image in the ECR Public Gallery from `.github/gallery/` (README.md#the-gallery of mcloud-conventions).
- The `release` job is last: the reusable workflow `uses: zebrunner/mcloud-conventions/.github/workflows/release.yml@v1` with `needs` of all the other jobs, `if: github.event_name == 'push' && startsWith(github.ref, 'refs/tags/')`, `permissions: contents: write` and `with: image: ${{ needs.publish.outputs.image }}` (none in a repository without an image); it creates the GitHub release of the tag.
- A job that pulls from public.ecr.aws logs docker in first with `uses: zebrunner/mcloud-conventions/.github/actions/ecr-public-login@v1` and `permissions: contents: read, id-token: write` of the job: the anonymous pulls are limited to 1 per second per IP of the runners.
- A repository with the macOS tests in CI (mcloud, mcloud-agent: `macos-latest` in the matrix of `tests`) takes the tests of the Mac of a maintainer instead of the macOS runner, which GitHub often does not give in time (README.md#the-macos-tests of mcloud-conventions): the `macos-gate` job `uses: zebrunner/mcloud-conventions/.github/workflows/macos-gate.yml@v1` with `permissions: contents: read, statuses: read` and `secrets: attesters: ${{ secrets.MCLOUD_MACOS_ATTESTERS }}` (an Actions secret and a Dependabot secret); the `changes` job `needs` it (`if: ${{ !cancelled() }}`) and leaves `macos-latest` out of the matrix when `needs.macos-gate.outputs.attested` is `true` (attested, or a merge group covered by a commit with the same files of the macOS tests) or the tested-tree action finds the record of `tests (macos-latest)` (see the tested trees below); `.github/macos-paths` lists the files of the macOS tests (extended regular expressions from the start of a path, one a line, `#` comments), the `changes` job of a pull request and `macos-gate` of a merge group read it; the last step of the macOS runner sets the output `macos` of `tests`; the `macos` job (`if: always()`) is the verdict: success when the tests are attested, passed on this code before, not needed (a pull request without a file of the macOS tests) or passed on the runner; the `release` job `needs` it with `tests`. The target `attest-macos` of the `Makefile` runs the shared `tests/attest-macos.sh`.
- The jobs of the tests (`tests`, `docker`, an end to end job) skip their steps on the code that passed them before (README.md#the-tested-trees of mcloud-conventions): the step after the checkout is `uses: zebrunner/mcloud-conventions/.github/actions/tested-tree@v1` with `id: tested` and `with: jobs: <the name of the job>` (the value of the matrix in it, e.g. `tests (${{ matrix.os }})`), the steps of the tests and of their reports run `if: steps.tested.outputs.tested != 'true'`, and the last step, on the same condition, records the job: the action with `mode: record`, the same `jobs` and `key: ${{ steps.tested.outputs.key }}`; the job has `permissions: contents: read, actions: read`. A job that needs the output of another one (e.g. the image of `build`) checks the records of the jobs after it too. The `private-values`, `publish` and `release` jobs always run, `lint` skips on its own (above). `.github/tested-tree-ignore` lists the documentation left out of the key of the code, one pattern a line, only `**/*.md`, `docs/**`, `LICENSE` and `.github/gallery/**`, and no file of `tests/` (`make lint`): a change of the documentation only does not run the tests again.
- The `private-values` job is the reusable workflow of mcloud-conventions with the secret of the repository: `uses: zebrunner/mcloud-conventions/.github/workflows/private-values.yml@v1` and `secrets: patterns: ${{ secrets.MCLOUD_PRIVATE_PATTERNS }}` (see [Private values](#private-values)).
- The `actions/*` are referenced by their major version tag, the other actions by the full commit SHA with the version in a comment: `uses: mikepenz/action-junit-report@<sha> # v6.6.0`.
- `.github/dependabot.yml` updates `github-actions`, `docker` and the ecosystem of the project weekly, `pip` (`directory: /tests`) only for the project linters (an `ignore` of the shared ones, they are updated in mcloud-conventions), each with a comment of what it covers; every ecosystem has a group of all its version updates (`patterns: ["*"]`): one pull request a week instead of one per dependency, so fewer CI runs, merges and image publishes; the security updates stay one pull request each.

## Markdown

- pymarkdown with `.pymarkdown` checks every `*.md` of the repository but the `generated` ones: the line length is not limited, the allowed HTML is `p`, `a`, `img`, `b`, `br`.
- A paragraph or a list item is one line, no hard wraps.
- `-` for the list items, 2 spaces for a nested list.
- Tables with `| --- |` delimiters and spaces around the cell content.
- Fenced code blocks with the language: `bash`, `dockerfile`, `yaml`, `json`.
- The names of variables, files, commands and values are in backticks.
- The README sections, in this order, those that apply:
  1. `# <Title>`: what the image does, its base and platforms
  2. `## Image contents`: the components and their versions
  3. `## Build`
  4. `## Run`
  5. `## Configuration`: a table `| Variable | Default | Description |` with every env var of the Dockerfile
  6. the sections of the project (e.g. `## Startup`, `## Device type`, `## Limitations`, `## Troubleshooting`)
  7. `## Exit codes and health`
  8. `## Development`: the `make` targets and what they check, a link to this file
  9. `## Support`
  10. `## License`: `[Apache License 2.0](LICENSE)`

## Makefile

- The shared block follows the comment of the first line (what `make check` runs): `SHELL := /bin/bash`, `VENV` and its `bin` in `PATH`, `make help` as the default goal (it lists the targets with their `## <description>` comments) and the `.venv/.installed` stamp of `lint`. The project part after it: the variables of the project (`DOCKER_TESTS`, the image), `.PHONY`, the targets.
- The targets are `help`, `check`, `lint`, `test`, `docker`, then the project ones; all of them are `.PHONY`.
- `check` runs `lint`, `test` and `docker` (plus the project targets), every one of them, and fails when one failed.
- In the images of shell scripts `test` runs every `tests/*_test.sh` but the ones of `DOCKER_TESTS`, `docker` runs `DOCKER_TESTS`: a new test script is picked up without a change of the `Makefile`.
- `lint` installs `tests/requirements-lint.txt` into `.venv` once (the stamp `.venv/.installed`).
- The repositories with the macOS tests in CI have `attest-macos` after the checks, not run by `check`: `tests/attest-macos.sh`, `make lint test` on a Mac and the commit status `tests (macos-local)` of the pushed commit (HEAD, `PR=<number>` or `REF=<ref>`) for the `macos-gate` job (see [YAML and GitHub Actions](#yaml-and-github-actions)).
- The repositories without `VERSION` have `release` after the checks, not run by `check`: `make release VERSION=<X.Y or X.Y.Z>` runs the shared `tests/release.sh "$(VERSION)"`, the pull request of a release (see [Versions](#versions)).
- The repositories of an image have `build` and `push` after the checks, not run by `check`: `make build VERSION=<tag>` builds `public.ecr.aws/zebrunner/<image>:<tag>` in the local docker (for the platform of the machine, `linux/amd64` for an amd64-only image), `make push VERSION=<tag>` builds the platforms of `PLATFORMS` with `docker buildx` (the builder `mcloud`, docker-container driver) and pushes them. The `docker buildx build` of `push` ends with `$(PUSH_CACHE) $(PUSH_OUTPUT) .`, `PUSH_OUTPUT ?= --tag $(IMAGE_REPO):$(VERSION) --push` and `PUSH_CACHE ?=`: the `publish` job of CI builds each platform on its own runner, pushes it by digest (`PUSH_OUTPUT`) with its cache in GitHub Actions (`PUSH_CACHE`, left out of a `Makefile` whose image gets nothing from it) and merges the platforms. `VERSION` is the tag and `--build-arg VERSION` (`dev` by default, `push` refuses it), `IMAGE_REPO` overrides the repository; both pass `--provenance=false`, as the docker tests. The tests of `make test` check their commands with a docker stub (`tests/make_test.sh`) where it runs the shell tests.
- The recipes are indented with a tab, `SHELL := /bin/bash`.

## Versions

- The version is the tag of git of a release: `X.Y` (e.g. `3.2`) or `X.Y.Z` (a patch, e.g. `3.2.1`), greater than the latest release of the repository (the numbers are compared: `3.10` is after `3.9`, `3.2.0` is `3.2`). No file keeps it: `develop` has no version.
- A release is a GitHub release of such a tag; the latest release is the one GitHub marks Latest (not a draft, not a prerelease), and every new release becomes it. A tag without a GitHub release and an older release of an earlier numbering are not releases to compare with or to pin (README.md#the-releases of mcloud-conventions); their tags stay, a new release takes a version that is not a tag yet. The prereleases are not used.
- The `publish` job of CI pushes the image of every merge into `develop` after all the checks passed, with `make push`: `public.ecr.aws/zebrunner/<image>:develop-latest`, the only image of `develop`, moved to the newest commit of `develop`; its label `org.opencontainers.image.version` is `develop-<sha>` (the first 7 characters of the commit). Its name has no version: a release does not change it, nor what takes it (the hosts, the pins of `develop`, the documentation). The earlier images of `develop` are deleted; the repository keeps the releases, `develop-latest` and the `<version>-develop-latest` of before the migration (deleted by hand, README.md#migrate-a-repository of mcloud-conventions).
- A release: `make release VERSION=<version>` opens the pull request `release: <version>` into `main` of the branch `release-<version>`: `develop` with `main` merged into it and the pins of the hook `tests/release_pins.sh` of the project when it has one (mcloud, mcloud-agent and mcloud-device pin the images they take to their releases; `develop` never gets the pins, it takes `develop-latest`). After its CI a maintainer merges it (`gh pr merge <number> --merge`, `gh pr merge <number>` with a merge queue) and tags the merge commit (`git fetch origin && git tag 3.2 origin/main && git push origin 3.2`; only the maintainers create, move and delete the tags). CI of the tag runs all the checks, the `publish` job pushes `public.ecr.aws/zebrunner/<image>:<version>` and the `release` job creates the GitHub release with the image and the notes of the merged pull requests, the latest release. A tag that is not `X.Y` or `X.Y.Z`, not greater than the latest release or not on `main` fails both jobs; the image and the release of a version are never overwritten, a fix is a new version (`3.2.1`), released from `develop` the same way.
- The README, the gallery and the examples name the images by `<version>` or `develop-latest` (`public.ecr.aws/zebrunner/<image>:<version>`), not by the number of a release, so a release does not change them.
- A repository that still has the file `VERSION` (until it is migrated: README.md#migrate-a-repository of mcloud-conventions) keeps the model of before: `VERSION` is the release in work, one line, the version only, e.g. `3.1` (`make lint` checks it), changed to the next version in `develop` after a release; the image of `develop` is `<version>-develop-latest` (the label `<version>-develop-<sha>`; its `<version>-develop-latest` of another version is deleted too); a release is the tag of `VERSION` on the merge of `develop` into `main`; mcloud and mcloud-agent set the tags of the images to the released versions in a pull request into `develop` before the merge into `main`, the next one takes `<version>-develop-latest` again.

## License

All the repositories are licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0):

- `LICENSE`: the text of the license, the same file in all the repositories;
- `README.md`: the last section is `## License` with `[Apache License 2.0](LICENSE)`;
- `Dockerfile`: the label `org.opencontainers.image.licenses="Apache-2.0"`.

`make lint` checks the three of them. The code taken from another project keeps its license and notices (e.g. the Appium patch of appium: Apache-2.0). The images also contain the programs of their base images and packages under their own licenses (e.g. GPL for bash and busybox), they are not changed by the license of the repository.

## Private values

The repositories are public, so are their commits, pull requests, issues and the logs of their CI:

- No value of a real farm: its public and private addresses, the names of its hosts and domains, its access (ports, users), the serials, udids and names of its devices, their locations and USB ports, its Wi-Fi, its accounts and buckets, the logs and outputs of its hosts.
- The tests and the examples take placeholders: the addresses of RFC 5737 (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`) or of a private range of their own, the names of RFC 2606 (`mcloud.example.com`), made-up serials and udids of the same format (`R3CX00000AA`, `00008110-000A1B2C3D4E0001`), neutral hosts and locations (`host-1`, `lab-1`, `R1_A1`); an address that must be public for the code takes `1.2.3.4` (Python counts the ranges of RFC 5737 as private).
- A pull request or an issue tells "on a test farm", not the host, its address or its devices; a log is cut to the lines that matter and its values are replaced.
- The `private-values` job checks the files, the commits and the pull request against the private list of the repository (README.md#the-private-values of mcloud-conventions).

## Git

- `develop` is the branch of the work, the pull requests go into it; `main` gets the releases.
- A pull request is merged with a merge commit; through the merge queue of its base: `gh pr merge <number>`, without `--delete-branch` (README.md#the-merge-queue of mcloud-conventions).
- A branch is named in `kebab-case` by its subject: `fix-issue-288`, `style-conventions`.
- The commit messages are [Conventional Commits](https://www.conventionalcommits.org/): `<type>(<optional scope>): <summary>`, the summary in lower case without a final period, the types `feat`, `fix`, `docs`, `style`, `refactor`, `test`, `build`, `ci`, `chore`.
- A formatting-only commit is listed in `.git-blame-ignore-revs` (GitHub skips it in blame; locally: `git config blame.ignoreRevsFile .git-blame-ignore-revs`).
- `make check` passes before a push.

## Project rules

The rules above are the same for every repository; these ones come from the kind of the project:

| Repository | Kind | Its own rules |
| --- | --- | --- |
| appium, mcloud-android-connector, mcloud-ios-connector, mcloud-device | a docker image of shell scripts | `make test` runs `tests/*_test.sh` but `DOCKER_TESTS`, `make docker` the image tests |
| mcloud-grid | a docker image of a Java 11 application (Maven, Selenium 3 hub) | see [Java](#java) |
| mcloud-agent | Ansible playbooks and the scripts of the farm hosts (Linux and macOS), no image | see [Ansible and host scripts](#ansible-and-host-scripts) |
| mcloud | a docker compose deployment and its [host scripts](#host-scripts), no image | the project checks are described in its README |
| mcloud-dummy | a docker image of a Go program (the dummy devices for the tests of the farm) | see [Go](#go) |
| mcloud-mdm | a docker image of a Go program (the MDM of the farms: iOS with NanoHUB, Android with Headwind MDM) | see [Go](#go) |

### Java

- Java: 4 spaces, the rules of `config/checkstyle/checkstyle.xml` and SpotBugs (`config/spotbugs/exclude.xml`) in `make lint`; `pom.xml` keeps its tabs (`tab_files` of `tests/lint.sh`).
- `make test` is `mvn verify`: the unit and integration tests with the JaCoCo coverage. Maven is the command of `MVN` of the `Makefile`: by default `tests/mvn.sh`, which runs Maven in docker (the pinned Maven image, no JDK and no Maven needed on the machine); `MVN=mvn` takes the Maven of the machine.
- The entrypoint logs JSON lines with the fields of the `JsonLogFormatter` of the hub, so the logs of the container stay one format: it does not use `util/logger.sh`.

### Go

- Go: the format of gofmt (tabs: the Go sources and `go.mod` are `tab_files` of `tests/lint.sh`), `go vet` and `go mod tidy -diff` in `make lint`; the Python tests and tools: ruff (`ruff.toml`).
- `make test` is `go test -race ./...`, no docker and no device needed; with `JUNIT_DIR` gotestsum (pinned by version in the `Makefile`) writes the JUnit XML.
- The program is the entrypoint of the image: it validates its configuration and exits with the codes of [Exit codes](#exit-codes), its healthcheck is the program itself (no shell tool in the image); it logs the text lines of `log/slog` with the levels of `LOGGER_LEVEL`, so it does not use `util/logger.sh`.
- The build stage pins the Go image by version and digest and builds without cgo for `TARGETOS`/`TARGETARCH`; the final stage adds no package to its pinned base image.
- The Go checks of the `lint` job use the Go of the runner, which downloads the toolchain of `go.mod`; the `tests` job sets up Go with `go-version-file: go.mod`.

### Ansible and host scripts

- The playbooks: `ansible-lint --strict` and `ansible-playbook --syntax-check`; `.yamllint` adds the rules ansible-lint needs and the `*.yml.original` files.
- The templates of the scripts (`zebrunner-farm`, `zebrunner-device-listener`) are rendered with the example settings, then checked like the other scripts (`render`, `render_farm` of `tests/project_lib.sh`).
- `zebrunner.sh` and the templates run on the farm hosts: see [Host scripts](#host-scripts).
- Python (the test fakes): ruff (`ruff.toml`).
- `make test` runs every `tests/*_test.sh` in parallel with `tests/run_all.sh` (`TEST_JOBS` at once, the number of CPUs by default; `TEST_JOBS=1` one after another): the output of a script is printed whole when it ends, the scripts that change the whole machine (its `serial` list) run alone after the others.
- The tests run on Linux and macOS (the CI matrix); `make docker` runs the checks in the Linux image of `tests/Dockerfile`.

## New repository checklist

1. Create `.editorconfig`, `.gitignore`, `tests/requirements-lint.txt`, `Makefile` and `AGENTS.md` with the markers of the shared block and the project part.
2. Add the repository to `sync/targets.yml` of mcloud-conventions: its sync brings the [shared files](#shared-files) and `.mcloud-conventions`.
3. Set the project parts: `tests/lint_project.sh`, `.dockerignore` comment, `.hadolint.yaml`, `DOCKER_TESTS`, the `lint` and `private-values` jobs of the reusable workflows (with the secret `MCLOUD_PRIVATE_PATTERNS`) and the other jobs, the `release` job and the target `release` (no `VERSION`), the tested-tree steps of the jobs of the tests and `.github/tested-tree-ignore`; for an image the `publish` job, its repository in public.ecr.aws (README.md#the-push-to-publicecraws of mcloud-conventions) and its page in the gallery, `.github/gallery/` (README.md#the-gallery of mcloud-conventions).
4. Write `tests/<subject>_test.sh` for the scripts of the image and `tests/image_test.sh` for the image.
5. Write the README with the sections above.
6. `make check`.

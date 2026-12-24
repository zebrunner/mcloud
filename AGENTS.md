# Agent instructions

The instructions for the AI coding agents in this repository ([AGENTS.md](https://agents.md)).

[//]: <> (>>> mcloud-conventions)

## MCloud rules

The rules of all the Zebrunner MCloud repositories, synced from [mcloud-conventions](https://github.com/zebrunner/mcloud-conventions); the sections after this one are the project part.

- [CONVENTIONS.md](CONVENTIONS.md) is binding: the layout, the style, the tests, the checks and the Git rules of the repository; read it before a change. README.md documents the project and its `make` targets.
- The shared files listed in `.mcloud-conventions` and the shared blocks between the `>>> mcloud-conventions` and `<<< mcloud-conventions` markers (this one too) are changed in mcloud-conventions only: `make lint` fails when one of them is changed here.
- `make check` runs what CI runs and passes before a push; a change of the behavior comes with its tests and its documentation.
- The files are ASCII only (`-`, `...`, `->`, not the typographic dash, ellipsis or arrow); the comments and the documentation are in English.
- The pull requests go into `develop`; the branches and the commit messages follow [Git](CONVENTIONS.md#git).
- The repository is public: no secrets (tokens, keys, passwords, certificates) and no data of a real farm in the files, the commits, the pull requests and the issues: IP addresses, host and domain names, user names, device names, serials, UDIDs, IMEIs, MAC addresses, Wi-Fi names, logs and outputs of real hosts. The examples use the addresses of RFC 5737 (`192.0.2.10`), the names of RFC 2606 (`mcloud.example.com`) and fake serials.
- A change stays in the scope of its task; security and the function come before the looks: a cosmetic change does not change the behavior or an output.

[//]: <> (<<< mcloud-conventions)

## This repository

mcloud is the docker compose deployment of MCloud and its host scripts, no image; README.md documents it, its `## Development` section the `make` targets and what they check. The rules: [Host scripts](CONVENTIONS.md#host-scripts) and the rules of the repository at the end of `## Development`.

- `make test` runs `zebrunner.sh` and the scripts of the services with stubs, no docker; `make docker` runs `DOCKER_TESTS`: the services are started and checked (`TAG_STF`, `TAG_SELENIUM_HUB` override the image tags).
- `develop` takes `develop-latest` of stf, mcloud-grid and mcloud-mdm (`TAG_STF`, `TAG_SELENIUM_HUB`, `TAG_MDM`), never pinned there; `make release` pins them to the latest releases with the hook `tests/release_pins.sh` (README.md#development). `./zebrunner.sh version` is the release of the checkout of git (its tag), else `develop-<sha>`.
- `tests/e2e/farm_test.sh` changes the machine (the ports, udev, `zebrunner-farm`): it runs in CI (`.github/workflows/e2e.yml`) and only on disposable machines.

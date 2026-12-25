## Project Overview

ONLYOFFICE OneClickInstall-Docs — one-click installer scripts for ONLYOFFICE Docs supporting Docker and native Linux package (DEB/RPM) deployment methods.

## Tech Stack

Bash/Shell, Docker, Vagrant (testing), GitHub Actions, jq

## Project Structure

```
docs-install.sh       — Community Edition wrapper (detects OS, routes to installer)
install.sh            — Docker installer: loads its parts from install-Docker/ and starts them
install-Debian.sh     — Debian/Ubuntu package installer wrapper
install-RedHat.sh     — RHEL/CentOS/Amazon package installer wrapper
common/               — Shared helpers (sourced locally or downloaded like the other parts)
  check-ports.sh      — DEB/RPM port and dependency checks
  lib.sh              — Errors, titles, questions, validation, installed packages, services, hardware and port checks
  deb.sh, rpm.sh      — apt and debconf helpers; repositories, pinned keys, PostgreSQL and documentserver-configure on RPM
  docs-db.sh          — PostgreSQL database and user of Docs, JWT settings, values saved in local.json
  docker.sh           — Docker installer: xtrace pauses, OS and ports checks, Docker Desktop, registry login, network
  containers.sh       — Docker installer: Docker Engine, images, archives, containers and their settings
  logging.sh          — Compacted OneClick*.log for docs-install.sh (bash 3.2 compatible)
install-Docker/       — Parts of install.sh
  main.sh             — Order of the installation and the uninstall
  args.sh             — Defaults, command line parameters, help
  registry.sh         — Newest version, download or archive of the image
  document-server.sh  — Container of Docs, its settings and license
install-Debian/       — Debian-specific scripts
  install-preq.sh     — Prerequisites
  install-app.sh      — App installation (APT)
  tools.sh            — Hardware, architecture and OS checks, nginx helpers
  uninstall.sh        — Uninstall
install-RedHat/       — RedHat-specific scripts
  install-preq.sh     — Prerequisites (standard)
  install-preq-amzn.sh — Prerequisites (Amazon Linux)
  install-app.sh      — App installation (YUM/DNF)
  tools.sh            — Hardware and architecture checks, OS detection
  uninstall.sh        — Uninstall
tests/vagrant/        — Vagrant multi-OS test infrastructure
tests/arm/            — ARM64 CI: Debian/CentOS Stream systemd-nspawn guests on arm64 runners
tests/docker-args/    — Expected docker calls of install.sh and their check against a fake docker
tests/fake-bin/       — Fake docker and open, shared with the macOS check
tests/lint/           — Check of the files shared with the other OneClickInstalls
tests/smoke/          — run-smoke.sh: runs the Docs smoke test of Docker-DocumentServer (.github/scripts/smoke.py, pinned commit)
```

## Usage

```bash
# Download and run (Community Edition)
curl -O https://download.onlyoffice.com/docs/docs-install.sh
sudo bash docs-install.sh

# Key flags
--installationtype    community|enterprise|developer
--docsport            <PORT>     (default: 80, a Docker update keeps the current one)
--jwtenabled          true|false
--jwtsecret           <SECRET>
--letsencryptdomain   <DOMAIN>
--letsencryptmail     <EMAIL>
--skiphardwarecheck   true|false
--update              true|false
--uninstall           true|false
--logging             true|false   (default: true; keep a compacted OneClick*.log after a failed run)
```

## Testing

```bash
# Static checks of a pull request: syntax, ShellCheck (rules in .shellcheckrc), the docker calls of install.sh
git ls-files '*.sh' tests/fake-bin | xargs shellcheck --severity=warning
bash tests/docker-args/check.sh            # --update records the calls after a deliberate change

# Vagrant-based multi-OS testing
cd tests/vagrant
TEST_CASE='--local-install' OS='base-ubuntu2404' vagrant up

# Docker installation test
sudo bash install.sh --localscripts true --skiphardwarecheck true

# Smoke test against installed Docs (API, conversions, editors in Chrome, restart); Docker:
DS_CONTAINER=<container> SMOKE_FILES_HOST=<container gateway> INSTALLATION_TYPE=enterprise bash tests/smoke/run-smoke.sh
# DEB/RPM on this machine:
DS_SERVICES=systemd SMOKE_FILES_HOST=127.0.0.1 INSTALLATION_TYPE=enterprise bash tests/smoke/run-smoke.sh
```

Pull request checks: `.gitea/workflows/lint.yml` runs in Gitea, where the pull requests are; the workflows of `.github/workflows` run only on the GitHub mirror (Gitea ignores that directory while `.gitea/workflows` exists). A ShellCheck warning or error fails it; a rule is switched off for all scripts in `.shellcheckrc`, for one place with a `# shellcheck disable=` line. `tests/docker-args/check.sh` runs `install.sh` against the fake CLI `tests/fake-bin/docker` (no Docker, no root) and compares every call that changes something with `tests/docker-args/expected/`; add a scenario to `tests/docker-args/scenarios.sh` for a new option. `tests/lint/shared-files.sh` lists the files that must stay identical in OneClickInstall-Workspace and DocSpace-buildtools; its `Shared files` job is red when a file that the pull request changes is not the same in the other repositories on GitHub, in the branch of the same name or in `develop` (other differences are only warnings, unless the pull request changes the script itself): give the branches of one change the same name everywhere, push them all before you open the pull requests, and do not make it a required check.

Smoke test: `tests/smoke/run-smoke.sh` downloads `smoke.py` from Docker-DocumentServer at the commit in `SMOKE_REF`, installs poppler-utils and selenium, starts a `selenium/standalone-chromium` container when there is no Chrome (arm64), and turns on `allowPrivateIPAddress` in Docs' `local.json` (Docs downloads the test files from the machine running the test). Env: `DS_URL` (default `http://localhost`), `DS_SERVICES` (`supervisor` for Docker, `systemd` for packages), `DS_CONTAINER`, `DS_EXEC` (command prefix that runs a shell script as root on the Docs host: `docker exec`, `tests/vagrant/vm-exec.sh`, `tests/arm/package-install.sh exec`, default `sudo sh -c`), `SMOKE_FILES_HOST` (this machine as Docs sees it: Docker gateway, `10.0.2.2` from a Vagrant VM, `127.0.0.1` on the runner), `INSTALLATION_TYPE` (EE/DE require the admin panel), `EXPECTED_VERSION`, `SELENIUM_REMOTE_URL`. Bump `SMOKE_REF` to take changes of `smoke.py`.

CI coverage: docker workflow tests a community+enterprise matrix (`4testing-*` images on branches, stable on `master`) and waits for real readiness — container healthy, then the entrypoint's final log-tail process (fonts/static/plugins generation finished). Its `Update` jobs (amd64, not on `master`) first install the published `install.sh` with its images, then update with the script of the branch and check that the data and the JWT settings are kept. Vagrant jobs reach the VM through forwarded `localhost:8080`; nginx inside the VM also listens on 8080 so server-side URLs built from the Host header resolve. ARM64 (`arm64-install` job in `ci-docs-test.yml`, keys `*-arm` in `OS_MAP` with distr `arm` and the runner label): Ubuntu 22.04/24.04/26.04 install on the arm64 runner itself, Debian 12/13 and CentOS Stream 9/10 in a systemd-nspawn guest booted by `tests/arm/package-install.sh` (debootstrap / exported `quay.io/centos/centos` rootfs, host network, guest processes visible from the runner). `package_url` runs skip ARM (the package is x86_64).

Supported OS: RHEL 8/9, CentOS 8-10 Stream, Amazon Linux 2023, Debian 11-13, Ubuntu 20.04/22.04/24.04/26.04, ARM64. macOS (Docker Desktop, Docker install only): the scripts run without sudo and re-exec under Homebrew bash with GNU tools (block at the top of `install.sh`; the `docs-install.sh` wrapper stays bash 3.2 compatible). CI: the `macOS-script-check` job in `ci-docker-install.yml` runs `.github/scripts/macos-check/check.sh` on `macos-26` against a fake docker (no VM, no containers). There is no real macOS install in CI: Apple Silicon runners cannot start a Docker VM and the VM on the Intel ones is very slow.

## Key Patterns

- `docs-install.sh` detects OS and routes to Docker or package installer
- `install.sh` only loads `install-Docker/main.sh` and calls `main "$@"`: marketplace images keep an `install.sh` of an earlier release, so keep `load_part`, `LOCAL_SCRIPTS`, `XTRACE_STATE` and `BREW_BIN` working; `--help` runs under bash 3.2 on macOS
- The Docker installer handles the full lifecycle: pull, configure, run; `--update true` always re-pulls the tag and recreates the container when the image ID changed, so images republished under the same tag are picked up
- `install-Debian/` and `install-RedHat/` mirror each other in structure
- The entry scripts load every part with `load_part` (local with `--localscripts true`, otherwise downloaded); set a variable for other parts with a plain assignment (`export` for child processes), `declare` would keep it inside the function
- `common/lib.sh`, `deb.sh`, `rpm.sh`, `docs-db.sh`, `docker.sh` and `logging.sh` are the same in OneClickInstall-Workspace and DocSpace-buildtools, `containers.sh` in OneClickInstall-Workspace (apart from the license header): change all the copies
- Hardware checks (code): 2 CPU cores, 10 GB disk, 4 GB RAM in Docker mode (2 GB in package mode); README documents 40 GB disk and 4 GB swap, which the scripts do not check
- Docs images since 10.1 have zstd layers, which Docker before 23.0 cannot unpack: `pull_image` calls `update_docker` before the pull of a numeric Docker Hub version, for any other image when the pull fails with `invalid tar header`. It updates Docker with `--updatedocker true` or a yes in the terminal (`stop_for_docker_update` of each installer stops its containers with data first), otherwise the installer stops and the old container goes on running
- Three editions: Community, Enterprise, Developer
- JWT auto-generation if secret not provided
- Let's Encrypt integration for HTTPS

## Review Focus

**Shell**: POSIX compatibility, quoting, `set -e`, error handling, root checks
**Security**: Credential handling, JWT secret generation, SSL/TLS setup
**Portability**: Multi-distro support (Debian/RedHat/Amazon), architecture detection (x86_64/aarch64)
**Docker**: Image pull logic, container configuration, registry auth
**Idempotency**: Install/update/uninstall scripts must be safe to re-run

## Git Workflow

- **Main branch**: `master`
- **Integration branch**: `develop`
- **Branch naming**: `feature/*`, `bugfix/*`, `hotfix/*`, `release/*`

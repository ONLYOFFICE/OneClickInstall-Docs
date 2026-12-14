#!/bin/bash
# Run Docker-DocumentServer's smoke.py against installed Docs; env is described in smoke.py and in CLAUDE.md (Testing)

set -euo pipefail

# Docker-DocumentServer commit that provides .github/scripts/smoke.py
SMOKE_REF=78abd0f41847d15922ce34f7ef1e3741dde9f9c4
SMOKE_URL="https://raw.githubusercontent.com/ONLYOFFICE/Docker-DocumentServer/${SMOKE_REF}/.github/scripts/smoke.py"

export DS_URL=${DS_URL:-http://localhost}
export DS_SERVICES=${DS_SERVICES:-supervisor}
case "$DS_SERVICES" in
  supervisor|systemd) ;;
  *) echo "DS_SERVICES must be supervisor or systemd, not '$DS_SERVICES'" >&2; exit 1 ;;
esac
if [[ -z ${DS_EXEC:-} ]]; then
  if [[ $DS_SERVICES == systemd ]]; then
    DS_EXEC="sudo sh -c"
  else
    DS_EXEC="docker exec ${DS_CONTAINER:?DS_CONTAINER or DS_EXEC must be set for Docker} sh -c"
  fi
fi
export DS_EXEC
# Split DS_EXEC exactly as smoke.py does
mapfile -t HOST_EXEC < <(python3 -c 'import shlex, sys; print("\n".join(shlex.split(sys.argv[1])))' "$DS_EXEC")
(( ${#HOST_EXEC[@]} )) || { echo "DS_EXEC is empty after splitting: '$DS_EXEC'" >&2; exit 1; }

case "${INSTALLATION_TYPE:-}" in
  enterprise|developer) export CHECK_ADMINPANEL=${CHECK_ADMINPANEL:-true} ;;
  ''|community) ;;
  *) echo "INSTALLATION_TYPE must be community, enterprise or developer, not '${INSTALLATION_TYPE}'" >&2; exit 1 ;;
esac

CONF=/etc/onlyoffice/documentserver/local.json
if [[ $DS_SERVICES == systemd ]]; then
  RESTART="systemctl restart ds-docservice ds-converter"
else
  RESTART="supervisorctl restart ds:docservice ds:converter"
fi

work_dir=$(mktemp -d)
selenium_started=""
conf_saved=""
cleanup() {
  local status=$?
  [[ -z $selenium_started ]] || docker rm -f selenium >/dev/null 2>&1 || true
  # Put back the request filtering Docs had before the test
  if [[ -n $conf_saved ]]; then
    "${HOST_EXEC[@]}" "mv -f $CONF.smoke-backup $CONF && $RESTART" \
      || echo "::warning::failed to restore $CONF from $CONF.smoke-backup"
  fi
  rm -rf "$work_dir"
  exit "$status"
}
trap cleanup EXIT

# pdftotext checks the conversion results, selenium drives the browser
if ! command -v pdftotext >/dev/null; then
  if command -v apt-get >/dev/null; then
    sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends poppler-utils >/dev/null
  else
    sudo "$(command -v dnf || command -v yum)" install -y -q poppler-utils >/dev/null
  fi
fi
PIP_BREAK_SYSTEM_PACKAGES=1 pip install -q --disable-pip-version-check "selenium==4.27.1"
curl -fsSL --retry 3 --max-time 60 -o "$work_dir/smoke.py" "$SMOKE_URL"

# arm64 runners have no Chrome/chromedriver builds: use the selenium container there
if [[ -z ${SELENIUM_REMOTE_URL:-} ]] && ! command -v google-chrome >/dev/null; then
  docker pull -q selenium/standalone-chromium:latest
  docker run -d --name selenium --network host --shm-size 2g selenium/standalone-chromium:latest >/dev/null
  selenium_started=1
  timeout 60 bash -c 'until curl -sf http://localhost:4444/status | grep -qE "\"ready\":\s*true"; do sleep 2; done' \
    || { echo "::error::selenium container is not ready"; exit 1; }
  export SELENIUM_REMOTE_URL=http://localhost:4444
fi

# Docs refuses to download from private addresses by default; the test files come from this machine
# json -I replaces the file, which makes it root-owned, so the owner is copied back from the backup for the ds user
"${HOST_EXEC[@]}" "cp -p $CONF $CONF.smoke-backup" || { echo "::error::failed to back up $CONF"; exit 1; }
conf_saved=1
"${HOST_EXEC[@]}" "/var/www/onlyoffice/documentserver/npm/json -q -I -f $CONF \
  -e \"var agent = this.services.CoAuthoring['request-filtering-agent'] = this.services.CoAuthoring['request-filtering-agent'] || {}; agent.allowPrivateIPAddress = true\" \
  && chown --reference=$CONF.smoke-backup $CONF \
  && $RESTART" \
  || { echo "::error::failed to allow private addresses in Docs"; exit 1; }

python3 "$work_dir/smoke.py"

#!/bin/bash
# Run the Docs smoke test from the host against the Docs VM (forwarded localhost:8080).
# Optional env: EXPECTED_VERSION — assert the installed version (used by update CI); INSTALLATION_TYPE — edition.

set -e
cd "$(dirname "$0")"

if ! vagrant status | grep -q "running"; then
  echo "VM is not running, skipping smoke test"
  exit 0
fi

# make the Host header the tests use (localhost:8080) reachable from inside the VM
# the curl retries briefly — nginx workers need a moment to bind the new listener after reload
vagrant ssh -c "sudo sed -i '0,/listen 0.0.0.0:80/s//&;\n  &80/' /etc/onlyoffice/documentserver/nginx/ds.conf && sudo systemctl reload nginx && timeout 20 bash -c 'until curl -sf http://localhost:8080/healthcheck >/dev/null; do sleep 1; done'" \
  || { echo "::error::failed to expose port 8080 inside the VM"; exit 1; }

# 10.0.2.2 is the host as the VirtualBox NAT shows it to the VM
DS_URL=http://localhost:8080 DS_SERVICES=systemd DS_EXEC="bash $PWD/vm-exec.sh" SMOKE_FILES_HOST=10.0.2.2 \
  bash ../smoke/run-smoke.sh

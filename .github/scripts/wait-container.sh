#!/bin/bash
# Waits until a Docs container is healthy and its entrypoint has finished. Usage: wait-container.sh CONTAINER

set -uo pipefail

timeout 5m bash -c 'while :; do
  state=$(docker inspect -f "{{.State.Status}}/{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}" "$1")
  case "$state" in running/starting) sleep 5 ;; running/healthy|running/none) echo "$1 is $state"; exit 0 ;; *) echo "$1 is $state"; exit 1 ;; esac
done' -- "$1" \
  || { echo "::error::$1 failed to become healthy"; exit 1; }

# log tailing is the entrypoint's last step — its start means fonts/static/plugins are done
timeout 5m bash -c 'until docker exec "$1" pgrep -f "tail -F" >/dev/null; do sleep 5; done' -- "$1" \
  || { echo "::error::Timed out waiting for container initialization"; exit 1; }

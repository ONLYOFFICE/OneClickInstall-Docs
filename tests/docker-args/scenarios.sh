#!/bin/bash
# Scenarios of tests/docker-args/check.sh for ONLYOFFICE Docs

LICENSE_FILE="$WORK_DIR/license.lic"
echo "dummy license" > "$LICENSE_FILE"

scenario community
run_installer -it community -dv 10.0 -skiphc true
# The update keeps the secret, the same version keeps the container
run_installer -it community -dv 10.0.1 -skiphc true -u true
run_installer -it community -dv 10.0.1 -skiphc true -u true
run_installer -it community -dv 10.0.1 -skiphc true

scenario enterprise
run_installer -it enterprise -dv 10.0.0 -skiphc true --licensepath "$LICENSE_FILE"
run_installer -it enterprise -dv 10.0.1 -skiphc true -u true

scenario developer-all-options
run_installer -it developer -dv 10.0.0 -skiphc true -dp 8080 -je true -jh CustomHeader -js "given secret" -we true -led docs.example.com -lem admin@example.com -un user -p password
# Containers of the earlier installers have no such mount: the update must not stop because of it
[ "$SKIP_SCENARIO" = "true" ] || sed -i '\|:/etc/letsencrypt$|d' "$STATE/containers/onlyoffice-document-server/binds"
# The settings of the container survive an update that does not repeat them
run_installer -it developer -dv 10.0.1 -skiphc true -u true -dp 8080

# Docs before 10.0 gets no mount for its certificate
scenario without-jwt-and-ports
run_installer -it community -dv 9.5.0 -skiphc true -je false -es false

scenario pull-only
run_installer -it community -dv 10.0.0 -skiphc true -ids pull

scenario image-archive
printf 'registry.example.com:5000/onlyoffice/documentserver-ee:10.0.0\nonlyoffice/other:1.0\n' > "$WORK_DIR/images.tar"
run_installer -it community -di "$WORK_DIR/images.tar" -skiphc true

scenario failed-start
FAKE_DOCKER_FAIL_RUN="onlyoffice-document-server"
run_installer -it community -dv 10.0.0 -skiphc true

# Docker before 23.0 cannot unpack the images since 10.1: the update stops before it touches the container
scenario old-docker
FAKE_DOCKER_ENGINE="20.10.24+dfsg1"
run_installer -it community -dv 10.0.5 -skiphc true
run_installer -it community -dv 10.1 -skiphc true -u true
# The compression of these images is not known, so the installer tries to pull them and names the possible reason when that fails
FAKE_DOCKER_FAIL_PULL="onlyoffice/documentserver:latest"
run_installer -it community -dv latest -skiphc true -u true
run_installer -it community -di registry.example.com/onlyoffice/documentserver -dv 10.1 -skiphc true -u true -ids pull
FAKE_DOCKER_ENGINE="23.0.0"
run_installer -it community -dv 10.1.0.1 -skiphc true -u true -ids pull
# Podman unpacks zstd, its version numbers say nothing about that
FAKE_DOCKER_ENGINE="4.9.3"
FAKE_DOCKER_SERVER="Podman Engine"
run_installer -it community -dv 10.1.0.2 -skiphc true -u true -ids pull

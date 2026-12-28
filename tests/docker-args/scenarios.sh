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
# The settings and the ports of the container survive an update that does not repeat them
run_installer -it developer -dv 10.0.1 -skiphc true -u true
run_installer -it developer -dv 10.0.2 -skiphc true -u true -dp 9090

# Docs before 10.0 gets no mount for its certificate
scenario without-jwt-and-ports
run_installer -it community -dv 9.5.0 -skiphc true -je false -es false
run_installer -it community -dv 9.5.1 -skiphc true -u true
run_installer -it community -dv 9.5.2 -skiphc true -u true -dp 8080
run_installer -it community -dv 9.5.3 -skiphc true -u true -es true
run_installer -it community -dv 9.5.4 -skiphc true -u true -es false

# A container that was started by hand behind a proxy of the host. An update keeps its first address and warns about the second one
scenario port-on-one-address
run_installer -it community -dv 10.0.0 -skiphc true
[ "$SKIP_SCENARIO" = "true" ] || printf '127.0.0.1:8080:80\n192.0.2.10:8080:80\n' > "$STATE/containers/onlyoffice-document-server/ports"
run_installer -it community -dv 10.0.1 -skiphc true -u true
# The proxy has the HTTPS port of Docs on the other addresses, which does not matter for an update that keeps this port
[ "$SKIP_SCENARIO" = "true" ] || { echo "127.0.0.1:443:443" >> "$STATE/containers/onlyoffice-document-server/ports"; echo 443 > "$STATE/busy-ports"; }
run_installer -it community -dv 10.0.2 -skiphc true -u true -dp 9090
[ "$SKIP_SCENARIO" = "true" ] || rm "$STATE/busy-ports"
run_installer -it community -dv 10.0.3 -skiphc true -u true -es true

# Such a container has no port bindings, but its ports are open
scenario host-network
run_installer -it community -dv 10.0.0 -skiphc true
[ "$SKIP_SCENARIO" = "true" ] || { : > "$STATE/containers/onlyoffice-document-server/ports"; echo "host false" > "$STATE/containers/onlyoffice-document-server/network"; }
run_installer -it community -dv 10.0.1 -skiphc true -u true

# An update that cannot get its ports leaves the installed container as it was
scenario taken-port
run_installer -it community -dv 10.0.0 -skiphc true
[ "$SKIP_SCENARIO" = "true" ] || printf '8080:80\n8443:443\n' > "$STATE/containers/onlyoffice-document-server/ports"
run_installer -it community -dv 10.0.1 -skiphc true -u true -dp 8443
# On the network of the host only a stop shows that another program has 443. The installed container starts again
[ "$SKIP_SCENARIO" = "true" ] || { : > "$STATE/containers/onlyoffice-document-server/ports"; echo "host false" > "$STATE/containers/onlyoffice-document-server/network"; echo 443 > "$STATE/busy-ports"; }
run_installer -it community -dv 10.0.1 -skiphc true -u true
# One started with -P does not stop, it would get other random ports
[ "$SKIP_SCENARIO" = "true" ] || echo "onlyoffice true" > "$STATE/containers/onlyoffice-document-server/network"
run_installer -it community -dv 10.0.1 -skiphc true -u true
# Another program has taken the port of the stopped container, which stays stopped
[ "$SKIP_SCENARIO" = "true" ] || { printf '8080:80\n8443:443\n' > "$STATE/containers/onlyoffice-document-server/ports"; touch "$STATE/containers/onlyoffice-document-server/stopped"; echo 8080 > "$STATE/busy-ports"; }
run_installer -it community -dv 10.0.1 -skiphc true -u true

# Docker removes such a container when it stops, so an update that finds a port busy leaves it alone, also when Docs has this port itself
scenario started-with-rm
run_installer -it community -dv 10.0.0 -skiphc true
[ "$SKIP_SCENARIO" = "true" ] || { touch "$STATE/containers/onlyoffice-document-server/auto-remove"; echo "127.0.0.1:8080:80" > "$STATE/containers/onlyoffice-document-server/ports"; echo 8080 > "$STATE/busy-ports"; }
run_installer -it community -dv 10.0.1 -skiphc true -u true -es true
run_installer -it community -dv 10.0.1 -skiphc true -u true -dp 9090

# Docker would refuse such a port only after the update has removed the installed container
scenario wrong-port
run_installer -it community -dv 10.0.0 -skiphc true -dp 80800
run_installer -it community -dv 10.0.0 -skiphc true -dp 08080

scenario pull-only
run_installer -it community -dv 10.0.0 -skiphc true -ids pull

scenario image-archive
printf 'registry.example.com:5000/onlyoffice/documentserver-ee:10.0.0\nonlyoffice/other:1.0\n' > "$WORK_DIR/images.tar"
run_installer -it community -di "$WORK_DIR/images.tar" -skiphc true

scenario failed-start
FAKE_DOCKER_FAIL_RUN="onlyoffice-document-server"
run_installer -it community -dv 10.0.0 -skiphc true

# Docker before 23.0 cannot unpack the images since 10.1: without the permission to update Docker the installer stops before it touches the container
scenario old-docker
FAKE_DOCKER_ENGINE="20.10.24+dfsg1"
run_installer -it community -dv 10.0.5 -skiphc true
run_installer -it community -dv 10.1 -skiphc true -u true
# Without --update the installed container stays, so its image and Docker do too
run_installer -it community -dv 10.1 -skiphc true -ud true
# The compression of these images is not known, so the installer tries to pull them
FAKE_DOCKER_ZSTD_IMAGE="onlyoffice/documentserver:latest"
run_installer -it community -dv latest -skiphc true -u true
run_installer -it community -di registry.example.com/onlyoffice/documentserver -dv 10.1 -skiphc true -u true -ids pull
# Another error has its three attempts and does not touch Docker
FAKE_DOCKER_FAIL_PULL="registry.example.com/onlyoffice/documentserver:10.2"
run_installer -it community -di registry.example.com/onlyoffice/documentserver -dv 10.2 -skiphc true -u true -ids pull -ud true
# Newer versions of Docker do not start with this storage driver
FAKE_DOCKER_DRIVER="devicemapper"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
# The new packages would lose the options of the daemon
FAKE_DOCKER_DRIVER=""
FAKE_DOCKER_OPTIONS="--data-root /data/docker"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
# The new unit does not read the proxy from this file, and its value may have a password
FAKE_DOCKER_OPTIONS=""
mkdir -p "$STATE"/host/{lib/systemd/system,etc/default,etc/docker}
echo "EnvironmentFile=-/etc/default/docker" > "$STATE/host/lib/systemd/system/docker.service"
echo 'HTTPS_PROXY="http://user:secret@proxy.example.com:3128"' > "$STATE/host/etc/default/docker"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
# Newer versions of Docker do not start with this setting
rm "$STATE/host/etc/default/docker"
echo '{"graph": "/data/docker"}' > "$STATE/host/etc/docker/daemon.json"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
# Podman unpacks zstd, its version numbers say nothing about that
FAKE_DOCKER_ENGINE="4.9.3"
FAKE_DOCKER_SERVER="Podman Engine"
run_installer -it community -dv 10.1.0.2 -skiphc true -u true -ids pull

# The update of Docker saves the open documents first and starts the containers again
scenario update-docker
FAKE_DOCKER_ENGINE="20.10.24+dfsg1"
run_installer -it community -dv 10.0.5 -skiphc true
# A failed update of Docker starts the containers again too
FAKE_DOCKER_FAIL_UPDATE="true"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
FAKE_DOCKER_FAIL_UPDATE=""
# The update removes a container that was started with --rm, so the installer names it
mkdir -p "$STATE/containers/temporary" && touch "$STATE/containers/temporary/auto-remove"
run_installer -it community -dv 10.1 -skiphc true -u true -ud true
# The updated Docker is not updated again
run_installer -it community -dv 10.1.1 -skiphc true -u true -ids pull -ud true

scenario update-docker-latest
FAKE_DOCKER_ENGINE="20.10.24+dfsg1"
FAKE_DOCKER_ZSTD_IMAGE="onlyoffice/documentserver:latest"
run_installer -it community -dv latest -skiphc true -ids pull -ud true

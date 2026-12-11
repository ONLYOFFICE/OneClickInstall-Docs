#!/bin/bash
# ARM64 install checks for Debian and CentOS Stream in systemd-nspawn guests on an arm64 runner; Ubuntu runs on the runner itself.
set -euo pipefail

case "${GUEST_DISTRO:-}:${GUEST_VERSION:-}" in
    debian:12|debian:13|centos:9|centos:10) ;;
    *) echo "Unsupported guest: ${GUEST_DISTRO:-} ${GUEST_VERSION:-}" >&2; exit 1 ;;
esac

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
MACHINE="docs-${GUEST_DISTRO}"
ROOTFS="${RUNNER_TEMP:?}/${MACHINE}-rootfs"
# The tests/vagrant scripts expect the VM layout: the repository copied to /home/vagrant
INSTALL_DIR=/home/vagrant
cd "$REPO_DIR"

# Mirrors and registries fail now and then: retry a command before failing the job
retry() {
    local attempt
    for attempt in 1 2 3; do
        "$@" && return 0
        echo "Attempt $attempt of '$1' failed" >&2
        sleep 15
    done
    return 1
}

debootstrap_guest() {
    sudo rm -rf "$ROOTFS"
    sudo debootstrap "$@"
}

prepare_debian() {
    local suite mirror=https://deb.debian.org/debian
    case "$GUEST_VERSION" in
        12) suite=bookworm ;;
        13) suite=trixie ;;
    esac
    sudo apt-get -o Acquire::Retries=5 install -y debootstrap gnupg
    curl -fsSL --retry 3 "https://ftp-master.debian.org/keys/archive-key-${GUEST_VERSION}.asc" \
        | gpg --dearmor --batch --yes -o "$RUNNER_TEMP/debian-archive.gpg"
    retry debootstrap_guest --arch=arm64 --variant=minbase --components=main,contrib \
        --keyring="$RUNNER_TEMP/debian-archive.gpg" \
        --include=systemd-sysv,dbus,ca-certificates,curl,gnupg,iproute2,procps,psmisc,lsb-release,locales,sudo,debconf-utils \
        "$suite" "$ROOTFS" "$mirror"
    printf 'deb [check-valid-until=no] %s %s main contrib\n' "$mirror" "$suite" "$mirror" "${suite}-updates" \
        https://security.debian.org/debian-security "${suite}-security" | sudo tee "$ROOTFS/etc/apt/sources.list"
    sudo systemctl --root="$ROOTFS" mask apt-daily.timer apt-daily-upgrade.timer
}

prepare_centos() {
    # Docker only prepares the rootfs; the services under test run under the guest's own systemd
    retry docker pull -q --platform linux/arm64 "quay.io/centos/centos:stream${GUEST_VERSION}"
    docker run --name "${MACHINE}-rootfs" --platform linux/arm64 \
        "quay.io/centos/centos:stream${GUEST_VERSION}" /bin/bash -ec '
            # Keep the language files some packages need at run time
            rm -f /etc/rpm/macros.image-language-conf
            # yum-utils: tests/vagrant/install.sh adds the test repository before the installer installs it; semanage needs the policy store real hosts have
            dnf -y --setopt=retries=5 install systemd dbus sudo ca-certificates curl-minimal gnupg2 iproute procps-ng psmisc util-linux \
                hostname crypto-policies-scripts dnf-plugins-core yum-utils selinux-policy-targeted findutils which tar
            dnf clean all
            # The image has no shadow entry for root, and sudo fails its PAM account check without one
            pwconv
        '
    sudo mkdir -p "$ROOTFS"
    docker export "${MACHINE}-rootfs" | sudo tar -xpf - -C "$ROOTFS"
    docker rm "${MACHINE}-rootfs"
}

boot_guest() {
    sudo rm -rf /usr/local/lib/android || true
    # The guest shares the runner's network, so nothing on the runner may hold the ports Docs needs
    sudo systemctl stop mysql postgresql nginx apache2 redis-server rabbitmq-server 2>/dev/null || true
    sudo apt-get -o Acquire::Retries=5 update
    sudo apt-get -o Acquire::Retries=5 install -y systemd-container
    # The runner's AppArmor profile for unix_chkpwd also confines the guest's copy, and without this root cannot read CentOS's mode 0000 /etc/shadow
    if [[ -f /etc/apparmor.d/unix-chkpwd ]]; then
        if grep -q "local/unix-chkpwd" /etc/apparmor.d/unix-chkpwd; then
            echo "capability dac_read_search," | sudo tee /etc/apparmor.d/local/unix-chkpwd
            sudo apparmor_parser -r /etc/apparmor.d/unix-chkpwd
        else
            sudo apparmor_parser -R /etc/apparmor.d/unix-chkpwd
        fi
    fi
    case "$GUEST_DISTRO" in
        debian) prepare_debian ;;
        centos) prepare_centos ;;
    esac
    echo "$MACHINE" | sudo tee "$ROOTFS/etc/hostname"
    printf '127.0.0.1 localhost\n::1 localhost ip6-localhost ip6-loopback\n127.0.1.1 %s\n' "$MACHINE" | sudo tee "$ROOTFS/etc/hosts"
    sudo mkdir -p "$ROOTFS$INSTALL_DIR"
    sudo systemd-run --unit="$MACHINE" --service-type=exec \
        --property=Delegate=yes --property=KillMode=mixed --property=TasksMax=infinity \
        /usr/bin/systemd-nspawn --boot --keep-unit --machine="$MACHINE" \
        --directory="$ROOTFS" --console=read-only --resolv-conf=copy-host \
        --bind-ro="$REPO_DIR"
    for _ in $(seq 1 60); do
        if timeout 5s sudo systemctl --machine="$MACHINE" is-active --quiet dbus.service; then
            # tests/vagrant/install.sh runs sudo, so check it here rather than in the middle of the install
            if ! run_in_guest sudo -n true; then
                echo "sudo does not work in the $GUEST_DISTRO $GUEST_VERSION guest" >&2
                run_in_guest journalctl --no-pager -n 30 || true
                return 1
            fi
            return 0
        fi
        sleep 2
    done
    echo "$GUEST_DISTRO $GUEST_VERSION systemd did not become ready" >&2
    return 1
}

run_in_guest() {
    sudo systemd-run --machine="$MACHINE" --wait --pipe --collect \
        /bin/bash -c 'cd "$1" && shift && exec "$@"' _ "$INSTALL_DIR" "$@"
}

case "${1:-}" in
    boot) boot_guest ;;
    license)
        # The guest mounts its own /tmp, so the license is written from inside it
        run_in_guest /bin/sh -c 'umask 077; cat > /tmp/docs-license.lic'
        ;;
    install)
        # install.sh moves /tmp/docs into /home/vagrant, as the Vagrantfile provisioning does
        run_in_guest /bin/sh -c 'rm -rf /tmp/docs && mkdir -p /tmp/docs'
        run_in_guest cp -a "$REPO_DIR/." /tmp/docs/
        run_in_guest /bin/bash "$REPO_DIR/tests/vagrant/install.sh" "${@:2}"
        ;;
    healthcheck|uninstall)
        run_in_guest /bin/bash "$INSTALL_DIR/tests/vagrant/post-install.sh" "$1" "${@:2}"
        ;;
    exec)
        # A shell script as root in the guest: DS_EXEC of the smoke test
        run_in_guest /bin/sh -c "$2"
        ;;
    logs)
        run_in_guest /bin/bash "$INSTALL_DIR/tests/vagrant/post-install.sh" logs || true
        sudo journalctl -u "$MACHINE" --no-pager || true
        ;;
    cleanup)
        sudo systemctl stop "${MACHINE}.service" || true
        if [[ "$GUEST_DISTRO" == centos ]]; then docker rm -f "${MACHINE}-rootfs" 2>/dev/null || true; fi
        ;;
    *)
        echo "Usage: $0 {boot|license|install|healthcheck|uninstall|exec|logs|cleanup} [arguments]" >&2
        exit 1
        ;;
esac

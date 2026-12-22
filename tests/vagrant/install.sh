#!/bin/bash

set -e

while [ "$1" != "" ]; do
  case $1 in
    -ds  | --download-scripts  ) [ -n "$2" ] && DOWNLOAD_SCRIPTS="$2"      && shift ;;
    -arg | --arguments         ) [ -n "$2" ] && ARGUMENTS="$2"            && shift ;;
    -tr  | --test-repo         ) [ -n "$2" ] && TEST_REPO_ENABLE="$2"     && shift ;;
    -v   | --version           ) [ -n "$2" ] && VER="$2"                  && shift ;;
    -it  | --installation-type ) [ -n "$2" ] && INSTALLATION_TYPE="$2"    && shift ;;
  esac
  shift
done

[ -f /tmp/docs-license.lic ] && ARGUMENTS+=" --licensepath /tmp/docs-license.lic"

export TERM=xterm-256color

get_colors() {
  export LINE_SEPARATOR="-----------------------------------------"
  export COLOR_BLUE=$'\e[34m' COLOR_GREEN=$'\e[32m' COLOR_RED=$'\e[31m' COLOR_RESET=$'\e[0m' COLOR_YELLOW=$'\e[33m'
}

check_hw() {
  echo "${COLOR_RED}$(free -h)${COLOR_RESET}"
  echo "${COLOR_RED}$(nproc)${COLOR_RESET}"
}

prepare_vm() {
  . /etc/os-release
  if [ "${ID:-}" = "centos" ] && [ "${VERSION_ID%%.*}" = "8" ]; then
    # EPEL Next 8 reached EOL with CentOS Stream 8; its mirrors now return 404.
    # Disable it before any package operation, including installing curl.
    local EPEL_NEXT_REPO
    for EPEL_NEXT_REPO in /etc/yum.repos.d/epel-next*.repo; do
      [ -f "$EPEL_NEXT_REPO" ] || continue
      sed -i 's/^[[:space:]]*enabled[[:space:]]*=.*/enabled=0/' "$EPEL_NEXT_REPO"
    done
  fi

  if [ "${VERSION_CODENAME:-}" = "bullseye" ]; then
    # Debian 11 reached EOL on 2026-08-31 - repoint apt to the archive mirrors
    # Add contrib only to the main archive; disable expiry checks for both archives.
    sed -Ei \
      -e 's#https?://(security|deb)\.debian\.org/debian-security#https://archive.debian.org/debian-security#g' \
      -e 's#https?://deb\.debian\.org/debian#https://archive.debian.org/debian#g' \
      -e '/archive\.debian\.org\/debian\/?[[:space:]]/ { / contrib/! s/$/ contrib/; }' \
      -e '/archive\.debian\.org\/debian(-security)?\/?[[:space:]]/ { /check-valid-until=no/! s|^(deb(-src)?) \[|\1 [check-valid-until=no |; }' \
      -e '/archive\.debian\.org\/debian(-security)?\/?[[:space:]]/ { /check-valid-until=no/! s|^(deb(-src)?) |\1 [check-valid-until=no] |; }' \
      /etc/apt/sources.list
  fi

  if ! command -v curl >/dev/null 2>&1; then
    (command -v apt-get >/dev/null 2>&1 && apt-get update -y && apt-get install -y curl) || (command -v dnf >/dev/null 2>&1 && dnf install -y curl)
  fi

  if grep -qi 'debian\|ubuntu' /etc/os-release; then
    if [ "${TEST_REPO_ENABLE:-}" = 'true' ]; then
      echo "deb [trusted=yes] https://s3.eu-west-1.amazonaws.com/repo-doc-onlyoffice-com/repo/debian stable ${VER}" | sudo tee /etc/apt/sources.list.d/onlyoffice-dev.list
    fi

    if grep -qi '^ID=debian' /etc/os-release && dpkg -s postfix &>/dev/null; then
      apt-get remove postfix -y && echo "${COLOR_GREEN}[OK] PREPARE_VM: Postfix was removed${COLOR_RESET}"
    fi
  fi

  if [ -f /etc/redhat-release ] || [ -f /etc/amazon-linux-release ]; then
    local REV
    if [ -f /etc/redhat-release ]; then
      REV=$(sed -E 's/[^0-9]+([0-9]+).*/\1/' /etc/redhat-release)
    else
      REV=$(sed -E 's/[^0-9]+([0-9]+).*/\1/' /etc/amazon-linux-release)
    fi

    if [[ "$REV" =~ ^9 ]]; then
      update-crypto-policies --set LEGACY || true
      echo "${COLOR_GREEN}[OK] PREPARE_VM: sha1 gpg key check enabled${COLOR_RESET}"
      cat <<'EOF' | sudo tee /etc/yum.repos.d/centos-stream-9.repo >/dev/null
[centos9s-baseos]
name=CentOS Stream 9 - BaseOS
baseurl=https://mirror.stream.centos.org/9-stream/BaseOS/$basearch/os/
enabled=1
gpgcheck=0

[centos9s-appstream]
name=CentOS Stream 9 - AppStream
baseurl=https://mirror.stream.centos.org/9-stream/AppStream/$basearch/os/
enabled=1
gpgcheck=0
EOF
    fi

    if [ "$REV" = "7" ]; then
      if grep -qi 'centos' /etc/redhat-release 2>/dev/null; then
        sudo sed -i 's|^mirrorlist=|#&|; s|^#baseurl=http://mirror.centos.org|baseurl=http://vault.centos.org|' /etc/yum.repos.d/CentOS-* || true
      else
        cat <<'EOF' | sudo tee /etc/yum.repos.d/CentOS-Vault.repo >/dev/null
[base]
name=CentOS-7 - Base
baseurl=http://vault.centos.org/7.9.2009/os/x86_64/
gpgcheck=0
enabled=1
[updates]
name=CentOS-7 - Updates
baseurl=http://vault.centos.org/7.9.2009/updates/x86_64/
gpgcheck=0
enabled=1
[extras]
name=CentOS-7 - Extras
baseurl=http://vault.centos.org/7.9.2009/extras/x86_64/
gpgcheck=0
enabled=1
EOF
      fi
    fi

    if [ "$REV" = "8" ]; then
      if grep -qi 'centos' /etc/redhat-release 2>/dev/null; then
        sudo sed -i 's|^mirrorlist=|#&|; s|^#baseurl=http://mirror.centos.org|baseurl=https://vault.centos.org|' /etc/yum.repos.d/CentOS-*
      else
        cat <<'EOF' | sudo tee /etc/yum.repos.d/CentOS-Vault.repo >/dev/null
[BaseOS]
name=CentOS-8 - Base
baseurl=https://vault.centos.org/8.5.2111/BaseOS/x86_64/os/
gpgcheck=0
enabled=1
[AppStream]
name=CentOS-8 - AppStream
baseurl=https://vault.centos.org/8.5.2111/AppStream/x86_64/os/
gpgcheck=0
enabled=1
EOF
      fi
    fi

    # Repositories with a mirror list drop a mirror that stays below 100 kB/s for 15 seconds, the dnf default is 1 kB/s
    sed -i '/^metalink=/a minrate=100k\ntimeout=15' /etc/yum.repos.d/*.repo
    grep -Hc '^minrate=' /etc/yum.repos.d/*.repo || true

    if [ "${TEST_REPO_ENABLE:-}" = 'true' ]; then
      yum-config-manager --add-repo "https://s3.eu-west-1.amazonaws.com/repo-doc-onlyoffice-com/repo/centos/onlyoffice-dev-${VER}.repo"
    fi
  fi

  # cloud-image-derived boxes ship a policy-rc.d that blocks service autostart
  # until cloud-init runs, which never happens in a bare Vagrant VM
  if [ -f /usr/sbin/policy-rc.d ]; then
    echo "${COLOR_YELLOW}[INFO] PREPARE_VM: removing policy-rc.d (was blocking service autostart):${COLOR_RESET}"
    cat /usr/sbin/policy-rc.d
    rm -f /usr/sbin/policy-rc.d
  fi

  # Permanently disable apt's background auto-update machinery for the lifetime of this
  # disposable VM - it randomly grabs the dpkg frontend lock (via unattended-upgrades) mid-test
  # and "systemctl stop" alone doesn't kill an already-running unattended-upgrade process
  if command -v apt-get >/dev/null 2>&1; then
    systemctl disable --now apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service 2>/dev/null || true
    systemctl mask apt-daily.timer apt-daily-upgrade.timer apt-daily.service apt-daily-upgrade.service unattended-upgrades.service 2>/dev/null || true
    pkill -TERM -f '/usr/bin/unattended-upgrade' >/dev/null 2>&1 || true
    sleep 2
    pkill -KILL -f '/usr/bin/unattended-upgrade' >/dev/null 2>&1 || true
  fi

  rm -rf /home/vagrant/*
  if [ -d /tmp/docs ]; then
    mv /tmp/docs/* /home/vagrant
  fi

  echo '127.0.0.1 host4test' | sudo tee -a /etc/hosts
  echo "${COLOR_GREEN}[OK] PREPARE_VM: Hostname was setting up${COLOR_RESET}"
}

install_docs() {
  if [ "${DOWNLOAD_SCRIPTS}" == 'true' ]; then
    echo "${COLOR_BLUE}Downloading docs-install.sh...${COLOR_RESET}"
    curl -fsSLO https://download.onlyoffice.com/docs/docs-install.sh
  fi

  local IT_FLAG="${INSTALLATION_TYPE:+--installationtype ${INSTALLATION_TYPE}}"
  printf "N\nY\nY\nY" | bash docs-install.sh ${ARGUMENTS} ${IT_FLAG} || { echo "Exit code non-zero. Exit with 1."; exit 1; }
}

main() {
  get_colors

  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 1: Preparing VM environment${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  prepare_vm

  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 2: Checking hardware${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  check_hw

  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  echo "${COLOR_BLUE}STEP 3: Installing${COLOR_RESET}"
  echo "${COLOR_BLUE}${LINE_SEPARATOR}${COLOR_RESET}"
  install_docs

  install -m 755 -D /tmp/post-install.sh /home/vagrant/tests/vagrant/post-install.sh 2>/dev/null || true
}

main

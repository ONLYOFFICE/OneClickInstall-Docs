#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2026
 #
 # This program is a free software product. You can redistribute it and/or
 # modify it under the terms of the GNU Affero General Public License (AGPL)
 # version 3 as published by the Free Software Foundation, together with the
 # additional terms provided in the LICENSE file.
 #
 # This program is distributed WITHOUT ANY WARRANTY; without even the implied
 # warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. For
 # details, see the GNU AGPL at: https://www.gnu.org/licenses/agpl-3.0.html
 #
 # You can contact Ascensio System SIA by email at info@onlyoffice.com
 # or by postal mail at 20A-6 Ernesta Birznieka-Upisha Street, Riga,
 # LV-1050, Latvia, European Union.
 #
 # The interactive user interfaces in modified versions of the Program
 # are required to display Appropriate Legal Notices in accordance with
 # Section 5 of the GNU AGPL version 3.
 #
 # No trademark rights are granted under this License.
 #
 # All non-code elements of the Product, including illustrations,
 # icon sets, and technical writing content, are licensed under the
 # Creative Commons Attribution-ShareAlike 4.0 International License:
 # https://creativecommons.org/licenses/by-sa/4.0/legalcode
 #
 # This license applies only to such non-code elements and does not
 # modify or replace the licensing terms applicable to the Program's
 # source code, which remains licensed under the GNU Affero General
 # Public License v3.
 #
 # SPDX-License-Identifier: AGPL-3.0-only
 #

set -e

command_exists() { type "$1" &>/dev/null; }

check_hardware () {
    DISK_REQUIREMENTS=10240
    MEMORY_REQUIREMENTS=2048
    CORE_REQUIREMENTS=2

    AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
    TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
    CPU_CORES_NUMBER=$(nproc --all)

    REQUIREMENTS_NOT_MET=""

    if [ "${AVAILABLE_DISK_SPACE}" -lt ${DISK_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - at least $DISK_REQUIREMENTS MB of free HDD space (available: ${AVAILABLE_DISK_SPACE} MB)"
    fi

    if [ "${TOTAL_MEMORY}" -lt ${MEMORY_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - at least $MEMORY_REQUIREMENTS MB of RAM (available: ${TOTAL_MEMORY} MB)"
    fi

    if [ "${CPU_CORES_NUMBER}" -lt ${CORE_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - a CPU with at least $CORE_REQUIREMENTS cores (available: ${CPU_CORES_NUMBER})"
    fi

    if [ -n "${REQUIREMENTS_NOT_MET}" ]; then
        printf "Minimal requirements are not met, your system needs:%b\n\n" "${REQUIREMENTS_NOT_MET}"

        # Without a terminal there is nobody to ask
        if [ ! -t 0 ]; then
            echo "To skip this check, use the --skiphardwarecheck true parameter"
            exit 1
        fi

        read -r -p "Continue installation anyway? (y/N): " CONTINUE_CHOICE
        [[ "${CONTINUE_CHOICE,,}" =~ ^(y|yes)$ ]] || exit 1
    fi
}

# Sets NGINX_PKG and NGINX_INSTALL_OPTS: an installed nginx is kept only if it satisfies the Docs package (nginx-extras, or nginx 1.22+), as apt would swap an older one for nginx.org and leave it stopped
prepare_nginx_install () {
    local nginx_version
    nginx_version=$(dpkg-query -W -f='${db:Status-Status} ${Version}' nginx 2>/dev/null | sed -n 's/^installed //p')
    NGINX_PKG="nginx" NGINX_INSTALL_OPTS=() NGINX_CONF_BACKUP="" NGINX_DEFAULT_NEW=""
    if package_installed nginx-extras \
        || { [ -n "$nginx_version" ] && dpkg --compare-versions "$nginx_version" ge 1.22; }; then
        NGINX_PKG=""
        return 0
    fi
    [ -f /etc/nginx/nginx.conf ] || return 0

    # nginx.org's nginx.conf has no sites-enabled include, so the swap would drop the sites already served: keep the old file
    echo "Installing nginx.org nginx over the existing nginx${nginx_version:+ ${nginx_version}}; /etc/nginx/nginx.conf is kept, nginx.org's goes to nginx.conf.dpkg-dist"
    NGINX_INSTALL_OPTS=(-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
    rm -f /etc/nginx/nginx.conf.dpkg-dist /etc/nginx/nginx.conf.dpkg-new
    if [ ! -L /etc/nginx/nginx.conf ]; then
        NGINX_CONF_BACKUP=/etc/nginx/nginx.conf.before-docs
        cp -p /etc/nginx/nginx.conf "$NGINX_CONF_BACKUP"
    fi
    [ -e /etc/nginx/conf.d/default.conf ] || NGINX_DEFAULT_NEW="true"
}

# After nginx.org nginx replaced an existing one: put the old nginx.conf back and make the running nginx use it
finish_nginx_install () {
    [ "${#NGINX_INSTALL_OPTS[@]}" -gt 0 ] || return 0
    local old_conf
    if [ -n "$NGINX_CONF_BACKUP" ]; then
        old_conf=$NGINX_CONF_BACKUP
        # --force-confold keeps an edited nginx.conf, but dpkg replaces an unedited one without asking
        if ! cmp -s "$NGINX_CONF_BACKUP" /etc/nginx/nginx.conf; then
            mv -f /etc/nginx/nginx.conf /etc/nginx/nginx.conf.dpkg-dist
            cp -p "$NGINX_CONF_BACKUP" /etc/nginx/nginx.conf
        fi
    else
        old_conf=$(readlink -f /etc/nginx/nginx.conf)
        # dpkg keeps a symlinked nginx.conf as it is and leaves nginx.org's file next to it as .dpkg-new
        [ ! -f /etc/nginx/nginx.conf.dpkg-new ] || mv -f /etc/nginx/nginx.conf.dpkg-new /etc/nginx/nginx.conf.dpkg-dist
    fi
    # The old file may load modules of the removed nginx: if nginx -t rejects it, nginx.org's file is used
    if [ -f /etc/nginx/nginx.conf.dpkg-dist ] && ! nginx -t >/dev/null 2>&1; then
        mv -f /etc/nginx/nginx.conf.dpkg-dist /etc/nginx/nginx.conf
        echo "Warning: nginx -t fails with the old nginx.conf, so nginx.org's is used; the old one is kept in ${old_conf}" >&2
    elif [ -n "$NGINX_CONF_BACKUP" ]; then
        rm -f "$NGINX_CONF_BACKUP"
    fi
    # The kept nginx.conf includes conf.d, where nginx.org's welcome site would take unmatched requests on port 80
    if [ "$NGINX_DEFAULT_NEW" = "true" ] && [ -e /etc/nginx/conf.d/default.conf ]; then
        mv -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
    fi
    # An nginx started during the swap would still run nginx.org's files; install-app.sh reloads it only for port 80
    if systemctl is-active --quiet nginx; then
        systemctl reload nginx || echo "Warning: nginx reload failed, see: systemctl status nginx; journalctl -u nginx" >&2
    fi
}

if [ "$SKIP_HARDWARE_CHECK" != "true" ]; then
    check_hardware
fi

ARCH="$(dpkg --print-architecture)"
if [[ "$ARCH" != "amd64" && "$ARCH" != "arm64" ]]; then
    echo "ONLYOFFICE Docs doesn't support architecture '$ARCH'"
    exit 1
fi

DIST='Debian'
DISTRIB_CODENAME='bullseye'
if [ -f /etc/lsb-release ]; then
    DIST=$(grep '^DISTRIB_ID=' /etc/lsb-release | awk -F= '{print $2}')
    DISTRIB_CODENAME=$(grep '^DISTRIB_CODENAME=' /etc/lsb-release | awk -F= '{print $2}')
elif [ -f /etc/lsb_release ] || command_exists lsb_release; then
    DIST=$(lsb_release -a 2>&1 | awk -F ":" '/Distributor ID:/ {print $2}' | xargs)
    DISTRIB_CODENAME=$(lsb_release -a 2>&1 | awk -F ":" '/Codename:/ {print $2}' | xargs)
elif [ -f /etc/os-release ]; then
    DISTRIB_CODENAME=$(grep "VERSION=" /etc/os-release | awk -F= '{print $2}' | sed 's/["0-9()]//g' | tr -d '[:space:]')
fi

if grep -qi "openkylin" /etc/os-release; then
    DIST="Debian"
    DISTRIB_CODENAME="bullseye"
fi

DIST=$(echo "$DIST" | tr '[:upper:]' '[:lower:]' | xargs)
DISTRIB_CODENAME=$(echo "$DISTRIB_CODENAME" | tr '[:upper:]' '[:lower:]' | xargs)

if [ "$ARCH" = "arm64" ] && [[ "$DIST" != "ubuntu" && "$DIST" != "debian" ]]; then
    echo "ONLYOFFICE Docs on architecture '$ARCH' is supported only on Debian and Ubuntu (detected '${DIST}'). Please use a Docker installation."
    exit 1
fi

# openKylin reports its own version numbers, so the end-of-life check does not apply to it.
OS_VERSION_MAJOR=$( . /etc/os-release 2>/dev/null; echo "${VERSION_ID%%.*}" ) || true
if [[ "$OS_VERSION_MAJOR" =~ ^[0-9]+$ ]] && ! grep -qi "openkylin" /etc/os-release; then
    if [[ ( "$DIST" == "ubuntu" && "$OS_VERSION_MAJOR" -lt 20 ) || ( "$DIST" == "debian" && "$OS_VERSION_MAJOR" -lt 11 ) ]]; then
        echo "Your ${DIST} ${OS_VERSION_MAJOR} operating system has reached the end of its service life."
        echo "Please consider upgrading your operating system or using a Docker installation."
        exit 1
    fi
fi

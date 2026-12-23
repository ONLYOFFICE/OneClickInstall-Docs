#!/bin/bash

 #
 # Copyright (C) Ascensio System SIA, 2009-2027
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

cat<<EOF

#######################################
#  INSTALL PREREQUISITES
#######################################

EOF

${package_manager} clean all

if [ "$REV" = "7" ]; then
    if grep -qi 'centos' /etc/redhat-release 2>/dev/null; then
        sed -i 's|^mirrorlist=|#&|; s|^#baseurl=http://mirror.centos.org|baseurl=https://vault.centos.org|' /etc/yum.repos.d/CentOS-* || true
    elif [ "$DIST" = "redhat" ]; then
cat > /etc/yum.repos.d/centos-vault.repo <<END
[centos-vault]
name=CentOS 7 - Base (vault)
baseurl=https://vault.centos.org/7.9.2009/os/\$basearch/
gpgcheck=1
gpgkey=https://www.centos.org/keys/RPM-GPG-KEY-CentOS-7
enabled=1
END
    fi
fi

# Installs epel-release only when its signature matches the EPEL key with the pinned fingerprint
install_epel_release () {
    local EPEL_DIR EPEL_KEY_FINGERPRINT
    rpm -q epel-release >/dev/null 2>&1 && return 0
    case "$REV" in
        7) EPEL_KEY_FINGERPRINT="91E97D7C4A5E96F17F3E888F6A2FAEA2352C64E5" ;;
        8) EPEL_KEY_FINGERPRINT="94E279EB8D8F25B21810ADF121EA45AB2F86D6A1" ;;
        9) EPEL_KEY_FINGERPRINT="FF8AD1344597106ECE813B918A3872BF3228467C" ;;
        10) EPEL_KEY_FINGERPRINT="7D8D15CBFC4E62688591FB2633D98517E37ED158" ;;
        *) warn "no EPEL key is known for release ${REV}, EPEL is not added"; return 1 ;;
    esac
    EPEL_DIR=$(mktemp -d) || return 1
    # The rpm of EL7 reports a verified signature as "pgp md5 OK"
    if save_pinned_key "https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-${REV}" "${EPEL_KEY_FINGERPRINT}" "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       rpm --import "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       curl -fsSL --retry 3 "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${REV}.noarch.rpm" -o "${EPEL_DIR}/epel-release.rpm" &&
       rpmkeys --checksig "${EPEL_DIR}/epel-release.rpm" | grep -qE 'signatures OK|pgp md5 OK' &&
       ${package_manager} install -y "${EPEL_DIR}/epel-release.rpm"; then
        rm -rf "${EPEL_DIR}"
        return 0
    fi
    rm -rf "${EPEL_DIR}"
    warn "the EPEL release package could not be verified and installed"
    return 1
}

install_epel_release || true
${package_manager} -y install jq yum-utils policycoreutils-python*

if [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
    # setup RabbitMQ repo
    add_rabbitmq_repo "${REV}" || exit 1

    if rpm -q rabbitmq-server; then
        if [ "$(repoquery --installed rabbitmq-server --qf '%{ui_from_repo}' | sed 's/@//')" != "$(repoquery rabbitmq-server --qf='%{ui_from_repo}')" ]; then
            res_rabbitmq_update
            echo $RES_RABBITMQ_VERSION
            echo $RES_RABBITMQ_REMINDER
            echo $RES_RABBITMQ_INSTALLATION
            read_rabbitmq_update
        fi
    fi

    enable_rabbitmq_feature_flags

    setup_erlang "${REV}"

    ${package_manager} -y install ${REDIS_PACKAGE} postgresql postgresql-server rabbitmq-server

    # configure Redis
    REDIS_CONF="/etc/${REDIS_PACKAGE}.conf"; [ -e "$REDIS_CONF" ] || REDIS_CONF="/etc/${REDIS_PACKAGE}/${REDIS_PACKAGE}.conf"
    [ -e "$REDIS_CONF" ] && sed -E -i "s_^bind.*_bind 127.0.0.1_; /^save\s[0-9]+/d" "$REDIS_CONF"

    # configure PostgreSQL
    postgresql-setup initdb || true
    if [ "$REV" = "7" ]; then
        sed "/host\s*all\s*all\s*127\.0\.0\.1\/32\s*ident$/s|ident$|md5|" -i /var/lib/pgsql/data/pg_hba.conf
        sed "/host\s*all\s*all\s*::1\/128\s*ident$/s|ident$|md5|" -i /var/lib/pgsql/data/pg_hba.conf
    else
        configure_postgres_auth
    fi

    # Name the service that failed to start and where to look, instead of a bare systemctl error
    for SVC in ${REDIS_PACKAGE} rabbitmq-server postgresql; do
        systemctl enable --now "$SVC" || die "failed to start ${SVC}, see: systemctl status ${SVC}; journalctl -u ${SVC}"
    done
    # A PostgreSQL that was already running applies the scram-sha-256 rules above only after a reload
    systemctl reload postgresql || warn "could not reload PostgreSQL, see: systemctl status postgresql; journalctl -u postgresql"
fi

# The packages above may have upgraded OpenSSL past the installed OpenSSH; repair it before anything else can fail
repair_openssh_after_openssl_upgrade

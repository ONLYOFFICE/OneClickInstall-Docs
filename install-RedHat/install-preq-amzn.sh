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

dnf clean all
dnf -y install nano jq policycoreutils-python*

if [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
    # setup RabbitMQ repo
    add_rabbitmq_repo 9 || exit 1

    enable_rabbitmq_feature_flags

    setup_erlang 9

    PSQL_AVAILABLE_VERSION=$(dnf list postgresql\*-server --available 2>/dev/null | awk '/^postgresql[0-9]+-server/ {gsub("postgresql|-server.*","",$1); print $1}' | sort -nr | head -1)

    dnf -y install valkey \
                   postgresql${PSQL_AVAILABLE_VERSION} \
                   postgresql${PSQL_AVAILABLE_VERSION}-server \
                   rabbitmq-server

    # configure Valkey
    [ -e "/etc/valkey.conf" ] && sed -E -i "s_^bind.*_bind 127.0.0.1_; /^save\s[0-9]+/d" "/etc/valkey.conf"

    # configure PostgreSQL
    postgresql-setup initdb || true
    configure_postgres_auth

    # Name the service that failed to start and where to look, instead of a bare systemctl error
    for SVC in valkey rabbitmq-server postgresql; do
        systemctl enable --now "$SVC" || die "failed to start ${SVC}, see: systemctl status ${SVC}; journalctl -u ${SVC}"
    done
    # A PostgreSQL that was already running applies the scram-sha-256 rules above only after a reload
    systemctl reload postgresql || warn "could not reload PostgreSQL, see: systemctl status postgresql; journalctl -u postgresql"
fi

# The packages above may have upgraded OpenSSL past the installed OpenSSH; repair it before anything else can fail
repair_openssh_after_openssl_upgrade

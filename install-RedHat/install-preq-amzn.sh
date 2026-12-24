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

# Installs what the Enterprise and Developer editions need in addition
install_servers() {
    local POSTGRES_VERSION
    add_rabbitmq_repo 9 || exit 1
    enable_rabbitmq_feature_flags
    setup_erlang 9

    # The package names hold the major release, the newest one is taken
    POSTGRES_VERSION=$(dnf list postgresql\*-server --available 2>/dev/null | awk '/^postgresql[0-9]+-server/ {gsub("postgresql|-server.*","",$1); print $1}' | sort -nr | head -1)
    dnf -y install valkey "postgresql${POSTGRES_VERSION}" "postgresql${POSTGRES_VERSION}-server" rabbitmq-server

    configure_redis valkey /etc/valkey.conf /etc/valkey/valkey.conf
    postgresql-setup initdb || true
    configure_postgres_auth

    start_services valkey rabbitmq-server postgresql
    # A PostgreSQL that was already running applies the rules above only after a reload
    reload_postgresql
}

print_title "INSTALL PREREQUISITES"

dnf clean all
dnf -y install nano jq policycoreutils-python*
[ "$INSTALLATION_TYPE" = "COMMUNITY" ] || install_servers

# The packages above may have upgraded OpenSSL past the installed OpenSSH; repair it before anything else can fail
repair_openssh_after_openssl_upgrade

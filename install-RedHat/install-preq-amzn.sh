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

cat<<EOF

#######################################
#  INSTALL PREREQUISITES
#######################################

EOF

dnf clean all
dnf -y install nano jq policycoreutils-python*

if [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
    # setup RabbitMQ repo
    curl -s https://packagecloud.io/install/repositories/rabbitmq/rabbitmq-server/script.rpm.sh | os=el dist=9 bash

    enable_rabbitmq_feature_flags

    # setup Erlang repo
    if [[ "$(uname -m)" =~ (arm|aarch) ]]; then
        ERLANG_MAJOR=$(dnf repoquery --disablerepo='*' --enablerepo='rabbitmq_rabbitmq-server' --latest-limit=1 --requires rabbitmq-server | sed -n 's/^erlang >= \([0-9][0-9]*\)\..*/\1/p' | head -n1)
        [[ -n "${ERLANG_MAJOR}" ]] || { echo "Error: the Erlang version required by rabbitmq-server could not be determined" >&2; exit 1; }
        # The default page holds only 30 releases, too few to reach the last aarch64 build of an older Erlang major
        # The release list is several MB: keep it in a file so that an xtrace log does not print it
        ERLANG_RELEASES_FILE=$(mktemp) || { echo "Error: a temporary file for the Erlang release list could not be created" >&2; exit 1; }
        curl -fsS --retry 3 --connect-timeout 30 --speed-limit 1024 --speed-time 60 "https://api.github.com/repos/rabbitmq/erlang-rpm/releases?per_page=100" -o "${ERLANG_RELEASES_FILE}" || { rm -f "${ERLANG_RELEASES_FILE}"; echo "Error: the Erlang release list could not be downloaded from the GitHub API" >&2; exit 1; }
        ERLANG_LATEST_URL=$(jq -r --arg major "${ERLANG_MAJOR}" \
            '.[] | .assets[]? | select(.name | test("^erlang-" + $major + "\\.[0-9.]+-1\\.el9\\.aarch64\\.rpm$")) | .browser_download_url' "${ERLANG_RELEASES_FILE}" | head -n1)
        rm -f "${ERLANG_RELEASES_FILE}"
        # An empty or unexpected result must not reach dnf, which would install whatever it was given
        [[ "${ERLANG_LATEST_URL}" == https://github.com/rabbitmq/erlang-rpm/releases/download/* ]] || { echo "Error: no Erlang package for el9 aarch64 was found" >&2; exit 1; }
        dnf install -y "${ERLANG_LATEST_URL}"
    else
        curl -s https://packagecloud.io/install/repositories/rabbitmq/erlang/script.rpm.sh | os=el dist=9 bash
    fi

    PSQL_AVAILABLE_VERSION=$(dnf list postgresql\*-server --available 2>/dev/null | awk '/^postgresql[0-9]+-server/ {gsub("postgresql|-server.*","",$1); print $1}' | sort -nr | head -1)
    PSQL_AVAILABLE_VERSION=${PSQL_AVAILABLE_VERSION:-""}

    dnf -y install valkey \
                   postgresql${PSQL_AVAILABLE_VERSION} \
                   postgresql${PSQL_AVAILABLE_VERSION}-server \
                   rabbitmq-server

    # configure Valkey
    [ -e "/etc/valkey.conf" ] && sed -E -i "s_^bind.*_bind 127.0.0.1_; /^save\s[0-9]+/d" "/etc/valkey.conf"

    # configure PostgreSQL
    postgresql-setup initdb || true
    sed -E -i "s/(host\s+(all|replication)\s+all\s+(127\.0\.0\.1\/32|\:\:1\/128)\s+)(ident|trust|md5)/\1scram-sha-256/" /var/lib/pgsql/data/pg_hba.conf
    sed -i "s/^#\?password_encryption = .*/password_encryption = 'scram-sha-256'/" /var/lib/pgsql/data/postgresql.conf

    # Name the service that failed to start and where to look, instead of a bare systemctl error
    for SVC in valkey rabbitmq-server postgresql; do
        systemctl enable --now "$SVC" || { echo "Failed to start ${SVC}, see: systemctl status ${SVC}; journalctl -u ${SVC}" >&2; exit 1; }
    done
    # A PostgreSQL that was already running applies the scram-sha-256 rules above only after a reload
    systemctl reload postgresql || echo "Warning: could not reload PostgreSQL, see: systemctl status postgresql; journalctl -u postgresql" >&2
fi

# The packages above may have upgraded OpenSSL past the installed OpenSSH; repair it before anything else can fail
repair_openssh_after_openssl_upgrade

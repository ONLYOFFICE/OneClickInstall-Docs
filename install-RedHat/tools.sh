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

# The entry scripts of earlier releases do not load the shared helpers
declare -F die >/dev/null || { echo "Error: a new version of the installer was released, download it again and start it" >&2; exit 1; }

check_hardware 10240 2048 2

ARCH="$(rpm --eval '%{_arch}')"
if [[ "$ARCH" != "x86_64" && "$ARCH" != "aarch64" ]]; then
    echo "ONLYOFFICE Docs doesn't support architecture '$ARCH'"
    exit 1
fi

read_rabbitmq_update () {
    # A closed stdin would repeat the question forever
    read -r -p "$RES_CHOICE_RABBITMQ " CHOICE_INSTALLATION || [ -n "$CHOICE_INSTALLATION" ] || { echo; die "no answer on stdin to the RabbitMQ question"; }
    case "$CHOICE_INSTALLATION" in
        y|Y )
            # Stop the broker before wiping its data: a running node writes to mnesia on shutdown, and the node is named after the host, not localhost
            systemctl stop rabbitmq-server || true
            ${package_manager} -y remove rabbitmq-server 'erlang*'
            rm -rf /var/lib/rabbitmq/mnesia
        ;;

        n|N )
            rm -f /etc/yum.repos.d/rabbitmq_*
        ;;

        * )
            echo "$RES_CHOICE"
            read_rabbitmq_update
        ;;
    esac
}

DIST=$(rpm -qa --queryformat '%{NAME}\n' | grep -E 'centos-release|redhat-release|fedora-release' | awk -F '-' '{print $1}' | head -n 1)
REV=$(sed -n 's/.*release\ \([0-9]*\).*/\1/p' /etc/redhat-release) || true
DIST=${DIST:-$(awk -F= '/^ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
REV=${REV:-$(awk -F= '/^VERSION_ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
REDIS_PACKAGE=$( [[ "$REV" == "10" ]] && echo "valkey" || echo "redis" )

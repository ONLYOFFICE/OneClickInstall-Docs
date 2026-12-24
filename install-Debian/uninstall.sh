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

print_title "UNINSTALL"

read -r -p "Uninstall all dependencies (PostgreSQL, RabbitMQ, Redis and others)? (y/N): " DEP_CHOICE
DEP_CHOICE=${DEP_CHOICE,,}

# All of them: after a change of the edition the package of the old one is still listed with its config files
mapfile -t DOCS_PACKAGES < <(dpkg-query -W -f='${Package}\n' | grep -E '^onlyoffice-documentserver(-ee|-de)?$' || true)

if [[ "$DEP_CHOICE" =~ ^(y|yes)$ ]]; then
    mapfile -t DEP_PACKAGES < <(dpkg-query -W -f='${Package}\n' | grep -E '^(redis-server|rabbitmq-server|postgresql|postgresql-[0-9]+(-.*)?)$' || true)
fi

# One by one with nginx started again: the removal scripts of earlier releases fail when it does not run, and nginx of Ubuntu 20.04 crashes on repeated reloads
for DOCS_PACKAGE in "${DOCS_PACKAGES[@]}"; do
    systemctl start nginx >/dev/null 2>&1 || true
    apt_get purge -yq "${DOCS_PACKAGE}"
done

if [[ "$DEP_CHOICE" =~ ^(y|yes)$ ]]; then
    for svc in redis-server rabbitmq-server postgresql; do
        systemctl stop "$svc" >/dev/null 2>&1 || true
    done
    [ ${#DEP_PACKAGES[@]} -gt 0 ] && apt_get remove -yq "${DEP_PACKAGES[@]}"
    apt_get autoremove -yq
    apt-get clean
fi

echo -e "\nUninstallation of ONLYOFFICE Docs \e[32mcompleted.\e[0m\n"


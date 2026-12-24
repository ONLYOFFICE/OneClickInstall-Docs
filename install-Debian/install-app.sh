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

update_docs() {
    local INSTALLED_PACKAGE
    INSTALLED_PACKAGE=$(installed_docs_package)
    if [ "$INSTALLED_PACKAGE" != "$DOCS_PACKAGE" ]; then
        # The other edition is a new installation
        apt_get remove -yq "$INSTALLED_PACKAGE"
        install_docs
    elif [ -n "${DS_PACKAGE_PATH}" ]; then
        apt_get install -yq "$DS_PACKAGE_PATH"
    else
        apt_get install -y --only-upgrade "$DOCS_PACKAGE"
    fi
}

install_docs() {
    DS_JWT_ENABLED=${DS_JWT_ENABLED:-true}
    DS_JWT_SECRET=$(docs_jwt_secret "$DS_JWT_SECRET")
    DS_JWT_HEADER=$(docs_jwt_header "$DS_JWT_HEADER")

    set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/listenaddress" string "0.0.0.0:${DS_PORT}"
    preseed_docs_jwt "$DOCS_PACKAGE"
    [ -z "${WOPI_ENABLED}" ] || set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/wopi-enabled" boolean "${WOPI_ENABLED}"
    if [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
        # The package answers leave the database host at localhost
        setup_docs_db localhost
        preseed_docs_db "$DOCS_PACKAGE"
        set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/redis-host" string "${DS_REDIS_HOST:-localhost}"
        set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/rabbitmq-host" string "${DS_RABBITMQ_HOST:-localhost}"
        set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/rabbitmq-user" string "${DS_RABBITMQ_USER:-guest}"
        set_debconf "$DOCS_PACKAGE" "${DS_COMMON_NAME}/rabbitmq-pwd" password "${DS_RABBITMQ_PWD:-guest}"
    fi

    [ "${DS_PORT}" != "80" ] || disable_nginx_default_sites "$DOCS_PACKAGE"
    apt_get install -yq "${DS_PACKAGE_PATH:-$DOCS_PACKAGE}"
}

install_license() {
    local LICENSE_FILE="/var/www/${package_sysname}/Data/license.lic"
    install -m 640 "$DS_LICENSE_PATH" "$LICENSE_FILE"
    chown --reference="/var/www/${package_sysname}/Data" "$LICENSE_FILE"
    echo "[OK] License installed at ${LICENSE_FILE}"
}

print_title "INSTALL APP"

DOCS_PACKAGE=$(docs_package_name "$INSTALLATION_TYPE")
if [ "$DOCUMENT_SERVER_INSTALLED" = "true" ]; then update_docs; else install_docs; fi
[ -z "${DS_LICENSE_PATH}" ] || install_license

echo ""
echo "$RES_INSTALL_SUCCESS"
echo "$RES_QUESTIONS"
echo ""

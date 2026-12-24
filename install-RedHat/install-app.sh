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

# Packages before 10.0.3 needed httpd_t to be permissive; later ones label their ports and nginx logs, and those before Bug 85420 miss only the boolean that lets nginx connect to them
configure_selinux() {
    local DS_PACKAGE DS_PACKAGE_SCRIPTS
    command -v selinuxenabled >/dev/null 2>&1 && selinuxenabled || return 0
    DS_PACKAGE=$(installed_docs_package) || return 0
    DS_PACKAGE_SCRIPTS=$(rpm -q --scripts "${DS_PACKAGE}")
    if ! grep -q httpd_log_t <<< "${DS_PACKAGE_SCRIPTS}"; then
        semanage permissive -l | grep -qw httpd_t || semanage permissive -a httpd_t
    elif ! grep -q httpd_graceful_shutdown <<< "${DS_PACKAGE_SCRIPTS}" && ! getsebool httpd_graceful_shutdown 2>/dev/null | grep -q -- '--> on$'; then
        # The state file of the package records the boolean, so a package that knows it turns it off on uninstall
        if setsebool -P httpd_graceful_shutdown on; then
            echo "boolean httpd_graceful_shutdown" >> "/var/lib/${package_sysname}/documentserver.selinux-labels"
        else
            warn "could not enable the SELinux boolean httpd_graceful_shutdown, nginx may fail to reach ONLYOFFICE Docs (502)"
        fi
    fi
}

update_docs() {
    local INSTALLED_PACKAGE
    INSTALLED_PACKAGE=$(installed_docs_package)
    if [ "$INSTALLED_PACKAGE" != "$DOCS_PACKAGE" ]; then
        # The other edition is a new installation
        ${package_manager} -y remove "$INSTALLED_PACKAGE"
        install_docs
        return 0
    fi
    if [ -n "${DS_PACKAGE_PATH}" ]; then
        ${package_manager} -y install "$DS_PACKAGE_PATH" "${DNF_OPTIONS[@]}"
    else
        ${package_manager} -y update "$DOCS_PACKAGE" "${DNF_OPTIONS[@]}"
    fi
    configure_selinux
}

# Disables the default server of nginx, which takes port 80 from Docs; documentserver-configure starts nginx again
disable_nginx_default_server() {
    if [ -e /etc/nginx/nginx.conf ]; then
        sed -i "s/ default_server//" /etc/nginx/nginx.conf
        echo "Note: removed default_server from /etc/nginx/nginx.conf to avoid conflict with ${DOCS_PACKAGE}."
    fi
    if [ -e /etc/nginx/conf.d/default.conf ]; then
        mv -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
        echo "Note: nginx default site disabled to avoid conflict with ${DOCS_PACKAGE}."
    fi
    systemctl stop nginx || true
}

# Opens the port of a new installation, on which the package serves plain HTTP
open_firewall() {
    if systemctl is-active --quiet firewalld; then
        ! firewall-cmd --permanent --zone=public --query-port="${DS_PORT}/tcp" >/dev/null 2>&1 || return 0
        firewall-cmd --permanent --zone=public --add-port="${DS_PORT}/tcp"
        firewall-cmd --reload
    elif package_installed firewalld; then
        warn "firewalld is not running: allow the port ${DS_PORT}/tcp in it before you start it"
    fi
}

install_docs() {
    JWT_SECRET=$(docs_jwt_secret "$JWT_SECRET")
    JWT_HEADER=$(docs_jwt_header "$JWT_HEADER")
    # The scripts of the package read these settings
    export LISTEN_ADDRESS="0.0.0.0:${DS_PORT}" JWT_ENABLED="${JWT_ENABLED:-true}" JWT_SECRET JWT_HEADER
    [ -z "${WOPI_ENABLED}" ] || export WOPI_ENABLED

    [ "$INSTALLATION_TYPE" = "COMMUNITY" ] || setup_docs_db "${DS_DB_HOST:-localhost}"
    ${package_manager} -y install "${DS_PACKAGE_PATH:-$DOCS_PACKAGE}" "${DNF_OPTIONS[@]}"
    configure_selinux
    [ "${DS_PORT}" != "80" ] || disable_nginx_default_server
    configure_docs "$DOCS_PACKAGE"
    open_firewall
}

install_license() {
    local LICENSE_FILE="/var/www/${package_sysname}/Data/license.lic"
    install -m 640 "$DS_LICENSE_PATH" "$LICENSE_FILE"
    chown --reference="/var/www/${package_sysname}/Data" "$LICENSE_FILE"
    echo "[OK] License installed at ${LICENSE_FILE}"
}

print_title "INSTALL APP"

DOCS_PACKAGE=$(docs_package_name "$INSTALLATION_TYPE")
# RHEL 8 cannot always install the newest dependencies
DNF_OPTIONS=()
[ "$package_manager" != "dnf" ] || DNF_OPTIONS=(--nobest)

[ "$INSTALLATION_TYPE" = "COMMUNITY" ] || repair_docs_db_login
if [ "$DOCUMENT_SERVER_INSTALLED" = "true" ]; then update_docs; else install_docs; fi
[ -z "${DS_LICENSE_PATH}" ] || install_license
repair_openssh_after_openssl_upgrade

echo ""
echo "$RES_INSTALL_SUCCESS"
echo "$RES_QUESTIONS"
echo ""

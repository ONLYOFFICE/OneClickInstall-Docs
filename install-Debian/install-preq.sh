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

add_nginx_repo() {
    install_repo_key https://nginx.org/keys/nginx_signing.key /usr/share/keyrings/nginx.gpg
    echo "deb [signed-by=/usr/share/keyrings/nginx.gpg] https://nginx.org/packages/$DIST/ $DISTRIB_CODENAME nginx" | tee /etc/apt/sources.list.d/nginx.list
}

# Installs what the Enterprise and Developer editions need in addition
install_servers() {
    apt_get install -yq redis-server postgresql rabbitmq-server
    configure_redis redis-server /etc/redis/redis.conf
    start_services redis-server postgresql rabbitmq-server
}

print_title "INSTALL PREREQUISITES"

# install-Debian.sh has just updated the package index and installed dirmngr
apt_get install -yq locales curl jq
locale-gen en_US.UTF-8
set_debconf ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true

add_nginx_repo
prepare_nginx_install
apt_get -y update --allow-releaseinfo-change
[ -z "$NGINX_PKG" ] || apt_get install -yq "${NGINX_INSTALL_OPTS[@]}" "$NGINX_PKG"
finish_nginx_install

[ "$INSTALLATION_TYPE" = "COMMUNITY" ] || install_servers

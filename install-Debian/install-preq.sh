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

apt-get -y update --allow-releaseinfo-change -o DPkg::Lock::Timeout=60
apt-get install -yq -o DPkg::Lock::Timeout=60 locales dirmngr curl jq

locale-gen en_US.UTF-8

# setup msttcorefonts
echo ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true | debconf-set-selections
if [ "$DIST" = "debian" ] && ! apt-cache show ttf-mscorefonts-installer &>/dev/null; then
    # contrib is added to the Debian archive entries of the default source files, so the mirrors, security and updates sources stay as they are
    CONTRIB_FOUND="false"
    for SOURCE_FILE in /etc/apt/sources.list /etc/apt/sources.list.d/debian.sources; do
        [ -f "${SOURCE_FILE}" ] || continue
        if [[ "${SOURCE_FILE}" == *.sources ]]; then
            # deb822: a stanza of the archive for this release gets contrib in its Components field
            CONTRIB_PROGRAM='
                function flush(line_index) {
                    if (archive && release && components && !contrib) { lines[components] = lines[components] " contrib" }
                    if (archive && release) found = 1
                    for (line_index = 1; line_index <= count; line_index++) print lines[line_index]
                    count = archive = release = components = contrib = 0
                }
                /^[[:space:]]*$/ { flush(); print; next }
                {
                    lines[++count] = $0
                    key = tolower($1)
                    for (field = 2; field <= NF; field++) {
                        if (key == "uris:" && $field ~ /\/debian\/?$/) archive = 1
                        if (key == "suites:" && $field == suite) release = 1
                        if (key == "components:" && $field == "contrib") contrib = 1
                    }
                    if (key == "components:") components = count
                }
                END { flush(); exit !found }'
        else
            # one-line format: a deb or deb-src line of the archive for this release gets contrib at its end
            CONTRIB_PROGRAM='
                $0 ~ "^[[:space:]]*deb(-src)?([[:space:]]+\\[[^]]*\\])?[[:space:]]+[^[:space:]]+/debian/?[[:space:]]+" suite "([[:space:]]|$)" {
                    found = 1
                    if ($0 !~ /[[:space:]]contrib([[:space:]]|$)/) $0 = $0 " contrib"
                }
                { print }
                END { exit !found }'
        fi
        if awk -v suite="${DISTRIB_CODENAME}" "${CONTRIB_PROGRAM}" "${SOURCE_FILE}" > "${SOURCE_FILE}.tmp"; then
            CONTRIB_FOUND="true"
            cmp -s "${SOURCE_FILE}" "${SOURCE_FILE}.tmp" || cat "${SOURCE_FILE}.tmp" > "${SOURCE_FILE}"
        fi
        rm -f "${SOURCE_FILE}.tmp"
    done
    # Without an archive entry for this release only contrib is added, in a file of its own
    [ "${CONTRIB_FOUND}" = "true" ] || \
        printf 'deb http://deb.debian.org/debian/ %s contrib\n' "${DISTRIB_CODENAME}" > /etc/apt/sources.list.d/debian-contrib.list
fi

#add nginx repo
curl -fsSL https://nginx.org/keys/nginx_signing.key | gpg --batch --yes --dearmor -o /usr/share/keyrings/nginx.gpg
echo "deb [signed-by=/usr/share/keyrings/nginx.gpg] https://nginx.org/packages/$DIST/ $DISTRIB_CODENAME nginx" | tee /etc/apt/sources.list.d/nginx.list
# Keep an installed nginx only if it satisfies the Docs package (nginx-extras, or nginx 1.22+): apt would swap an older one for nginx.org during the Docs install and leave it stopped
_nginx_version=$(dpkg-query -W -f='${db:Status-Status} ${Version}' nginx 2>/dev/null | sed -n 's/^installed //p')
if package_installed nginx-extras \
    || { [ -n "$_nginx_version" ] && dpkg --compare-versions "$_nginx_version" ge 1.22; }; then
    _nginx_pkg=""
else
    _nginx_pkg="nginx"
fi

[ "$INSTALLATION_TYPE" != "COMMUNITY" ] && _ee_pkgs="redis-server postgresql rabbitmq-server" || _ee_pkgs=

apt-get -y update --allow-releaseinfo-change -o DPkg::Lock::Timeout=60
apt-get install -yq -o DPkg::Lock::Timeout=60 ${_nginx_pkg} ${_ee_pkgs}

if [ "$INSTALLATION_TYPE" != "COMMUNITY" ] && [ -e /etc/redis/redis.conf ]; then
    sed -E -i "s_^bind.*_bind 127.0.0.1_; /^save\s[0-9]+/d" /etc/redis/redis.conf
    systemctl restart redis-server
fi

# Name the service that failed to start and where to look, instead of a bare systemctl error
for SVC in ${_ee_pkgs}; do
    systemctl enable --now "$SVC" || { echo "Failed to start ${SVC}, see: systemctl status ${SVC}; journalctl -u ${SVC}" >&2; exit 1; }
done

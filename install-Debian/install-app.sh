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
#  INSTALL APP
#######################################

EOF

ds_pkg_name="${package_sysname}-documentserver"
case "${INSTALLATION_TYPE}" in
    "DEVELOPER") ds_pkg_name+="-de" ;;
    "ENTERPRISE") ds_pkg_name+="-ee" ;;
esac
ds_pkg_source="${DS_PACKAGE_PATH:-$ds_pkg_name}"

DS_COMMON_NAME=${DS_COMMON_NAME:-ds}

# Runs the SQL given on stdin as the postgres superuser, so no password shows up in a command line
run_postgres_sql () {
    su - postgres -s /bin/bash -c "psql -q -v ON_ERROR_STOP=1"
}

# Prints a value (jq path) from the config of a Docs installed on this host before; apt-get remove leaves it in place as local.json
get_saved_config_value () {
    local CONFIG_FILE="/etc/${package_sysname}/documentserver/local.json"
    [ -f "${CONFIG_FILE}" ] || return 0
    jq -r "${1} // empty" "${CONFIG_FILE}" 2>/dev/null || true
}

# PostgreSQL lowercases the unquoted names it creates, so the names of the Docs database and user are taken from it. DS_DB_FOUND and DS_DB_ROLE are empty when there are none yet
resolve_docs_db_names () {
    find_name () { su - postgres -s /bin/bash -c "psql -XtAc \"SELECT $1 FROM $2 WHERE $1 IN ('$3', lower('$3')) ORDER BY $1 = '$3' DESC LIMIT 1\"" || true; }
    DS_DB_FOUND=$(find_name datname pg_database "${DS_DB_NAME}")
    DS_DB_ROLE=$(find_name rolname pg_roles "${DS_DB_USER}")
    DS_DB_NAME=${DS_DB_FOUND:-${DS_DB_NAME,,}}
    DS_DB_USER=${DS_DB_ROLE:-${DS_DB_USER,,}}
}

# A role without the Docs database is left from an interrupted installation; a superuser or one with objects, grants or memberships is in use, so its password must not change
check_docs_db_role () {
    local UNUSED_ROLE
    [ -n "${DS_DB_ROLE}" ] || return 0
    UNUSED_ROLE=$(su - postgres -s /bin/bash -c "psql -XtAc \"SELECT 1 FROM pg_roles r WHERE rolname = '${DS_DB_ROLE}' AND NOT rolsuper AND NOT EXISTS (SELECT 1 FROM pg_shdepend WHERE refclassid = 'pg_authid'::regclass AND refobjid = r.oid) AND NOT EXISTS (SELECT 1 FROM pg_auth_members WHERE r.oid IN (roleid, member))\"")
    if [ "${UNUSED_ROLE}" != "1" ]; then
        echo "Error: the PostgreSQL role ${DS_DB_ROLE} is already in use, set DS_DB_USER to another name" >&2
        exit 1
    fi
}

setup_postgres_db () {
    local SQL_PASSWORD ROLE_ACTION=CREATE
    DS_DB_NAME=${DS_DB_NAME:-$DS_COMMON_NAME}
    DS_DB_USER=${DS_DB_USER:-$DS_COMMON_NAME}

    resolve_docs_db_names
    if [ -z "${DS_DB_FOUND}" ]; then
        # A new Docs database gets its own password instead of the well-known default
        DS_DB_PWD=${DS_DB_PWD:-$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 24)}
        SQL_PASSWORD=${DS_DB_PWD//"'"/"''"}
        check_docs_db_role
        [ -z "${DS_DB_ROLE}" ] || ROLE_ACTION=ALTER
        printf "%s USER \"%s\" WITH LOGIN PASSWORD '%s';\nCREATE DATABASE \"%s\" OWNER \"%s\";\n" "${ROLE_ACTION}" "${DS_DB_USER}" "${SQL_PASSWORD}" "${DS_DB_NAME}" "${DS_DB_USER}" | run_postgres_sql
    elif [ -z "${DS_DB_PWD}" ]; then
        # A kept database keeps the password of the Docs that used it, so reinstalling or switching the edition does not rotate it
        DS_DB_PWD=$(get_saved_config_value '.services.CoAuthoring.sql.dbPass')
        if [ -z "${DS_DB_PWD}" ] || ! PGPASSWORD="${DS_DB_PWD}" psql -h localhost -U "${DS_DB_USER}" -d "${DS_DB_NAME}" -w -c ';' >/dev/null 2>&1; then
            # Nothing else knows the password of a kept database without a working config, so the Docs installed now sets a new one
            DS_DB_PWD=$(tr -dc A-Za-z0-9 < /dev/urandom | head -c 24)
            printf "ALTER USER \"%s\" WITH PASSWORD '%s';\n" "${DS_DB_USER}" "${DS_DB_PWD}" | run_postgres_sql
        fi
    fi
}

if [ "$UPDATE" = "true" ] && [ "$DOCUMENT_SERVER_INSTALLED" = "true" ]; then
    ds_pkg_installed_name=$(dpkg -l | awk -v pkg="${package_sysname}-documentserver" '$1=="ii" && index($2,pkg)==1{print $2}' | tail -n1)
    if [ -z "${ds_pkg_installed_name}" ]; then
        DOCUMENT_SERVER_INSTALLED="false"
    elif [ -n "${ds_pkg_installed_name}" ] && [ "${ds_pkg_installed_name}" != "${ds_pkg_name}" ]; then
        apt-get remove -yq -o DPkg::Lock::Timeout=60 "${ds_pkg_installed_name}"
        DOCUMENT_SERVER_INSTALLED="false"
    else
        if [ -n "${DS_PACKAGE_PATH}" ]; then
            apt-get install -yq -o DPkg::Lock::Timeout=60 "${ds_pkg_source}"
        else
            apt-get install -y --only-upgrade -o DPkg::Lock::Timeout=60 "${ds_pkg_name}"
        fi
    fi
fi

if [ "$DOCUMENT_SERVER_INSTALLED" = "false" ]; then
    DS_PORT=${DS_PORT:-80}
    DS_JWT_ENABLED=${DS_JWT_ENABLED:-true}
    # Reinstalling or switching the edition keeps the JWT secret and header of the Docs installed before, so integrations keep working
    DS_JWT_SECRET=${DS_JWT_SECRET:-$(get_saved_config_value '.services.CoAuthoring.secret.inbox.string')}
    DS_JWT_SECRET=${DS_JWT_SECRET:-$(cat /dev/urandom | tr -dc A-Za-z0-9 | head -c 32)}
    DS_JWT_HEADER=${DS_JWT_HEADER:-$(get_saved_config_value '.services.CoAuthoring.token.inbox.header')}
    DS_JWT_HEADER=${DS_JWT_HEADER:-AuthorizationJwt}

    echo ${ds_pkg_name} $DS_COMMON_NAME/listenaddress string 0.0.0.0:${DS_PORT} | sudo debconf-set-selections
    echo ${ds_pkg_name} $DS_COMMON_NAME/jwt-enabled boolean ${DS_JWT_ENABLED} | sudo debconf-set-selections
    echo ${ds_pkg_name} $DS_COMMON_NAME/jwt-secret password ${DS_JWT_SECRET} | sudo debconf-set-selections
    echo ${ds_pkg_name} $DS_COMMON_NAME/jwt-header string ${DS_JWT_HEADER} | sudo debconf-set-selections
    [ -n "${WOPI_ENABLED}" ] && echo ${ds_pkg_name} $DS_COMMON_NAME/wopi-enabled boolean ${WOPI_ENABLED} | sudo debconf-set-selections

    if [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
        setup_postgres_db
        echo ${ds_pkg_name} $DS_COMMON_NAME/db-pwd password "${DS_DB_PWD}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/db-user string "${DS_DB_USER}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/db-name string "${DS_DB_NAME}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/redis-host string "${DS_REDIS_HOST:-localhost}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/rabbitmq-host string "${DS_RABBITMQ_HOST:-localhost}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/rabbitmq-user string "${DS_RABBITMQ_USER:-guest}" | sudo debconf-set-selections
        echo ${ds_pkg_name} $DS_COMMON_NAME/rabbitmq-pwd password "${DS_RABBITMQ_PWD:-guest}" | sudo debconf-set-selections
    fi

    if [ "${DS_PORT}" = "80" ]; then
        [ -e /etc/nginx/sites-enabled/default ] && \
            mv -f /etc/nginx/sites-enabled/default /etc/nginx/sites-available/default.disabled
        [ -e /etc/nginx/conf.d/default.conf ] && \
            mv -f /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
        echo "Note: nginx default sites disabled to avoid conflict with ${ds_pkg_name}."
        systemctl is-active --quiet nginx && systemctl reload nginx || systemctl start nginx
    fi

    apt-get install -yq -o DPkg::Lock::Timeout=60 "${ds_pkg_source}"
fi

if [ -n "${DS_LICENSE_PATH:-}" ]; then
    install -m 644 "$DS_LICENSE_PATH" "/var/www/${package_sysname}/Data/license.lic"
    chown --reference="/var/www/${package_sysname}/Data" "/var/www/${package_sysname}/Data/license.lic"
    chmod 640 "/var/www/${package_sysname}/Data/license.lic"
    echo "[OK] License installed at /var/www/${package_sysname}/Data/license.lic"
fi

echo ""
echo "$RES_INSTALL_SUCCESS"
echo "$RES_QUESTIONS"
echo ""

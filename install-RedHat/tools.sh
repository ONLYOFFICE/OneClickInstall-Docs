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

check_hardware () {
    DISK_REQUIREMENTS=10240
    MEMORY_REQUIREMENTS=2048
    CORE_REQUIREMENTS=2

    AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
    TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
    CPU_CORES_NUMBER=$(nproc --all)

    REQUIREMENTS_NOT_MET=""

    if [ ${AVAILABLE_DISK_SPACE} -lt ${DISK_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - at least $DISK_REQUIREMENTS MB of free HDD space (available: ${AVAILABLE_DISK_SPACE} MB)"
    fi

    if [ ${TOTAL_MEMORY} -lt ${MEMORY_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - at least $MEMORY_REQUIREMENTS MB of RAM (available: ${TOTAL_MEMORY} MB)"
    fi

    if [ ${CPU_CORES_NUMBER} -lt ${CORE_REQUIREMENTS} ]; then
        REQUIREMENTS_NOT_MET="${REQUIREMENTS_NOT_MET}\n  - a CPU with at least $CORE_REQUIREMENTS cores (available: ${CPU_CORES_NUMBER})"
    fi

    if [ -n "${REQUIREMENTS_NOT_MET}" ]; then
        printf "Minimal requirements are not met, your system needs:%b\n\n" "${REQUIREMENTS_NOT_MET}"

        # Without a terminal there is nobody to ask
        if [ ! -t 0 ]; then
            echo "To skip this check, use the --skiphardwarecheck true parameter"
            exit 1
        fi

        read -r -p "Continue installation anyway? (y/N): " CONTINUE_CHOICE
        [[ "${CONTINUE_CHOICE,,}" =~ ^(y|yes)$ ]] || exit 1
    fi
}

if [ "$SKIP_HARDWARE_CHECK" != "true" ]; then
    check_hardware
fi

ARCH="$(rpm --eval '%{_arch}')"
if [[ "$ARCH" != "x86_64" && "$ARCH" != "aarch64" ]]; then
    echo "ONLYOFFICE Docs doesn't support architecture '$ARCH'"
    exit 1
fi

read_rabbitmq_update () {
    # A closed stdin would repeat the question forever
    read -r -p "$RES_CHOICE_RABBITMQ " CHOICE_INSTALLATION || [ -n "$CHOICE_INSTALLATION" ] || { echo; echo "Error: no answer on stdin to the RabbitMQ question" >&2; exit 1; }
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

# A dependency can upgrade openssl-libs past the version the installed OpenSSH was built for; sshd then drops every new connection
openssh_openssl_mismatch () {
    rpm -q openssh >/dev/null 2>&1 && { /usr/sbin/sshd -t 2>&1; ssh -V 2>&1; } | grep -q "OpenSSL version mismatch"
}

# Upgrades OpenSSH to match; a failure only warns, since the installation itself has succeeded
repair_openssh_after_openssl_upgrade () {
    openssh_openssl_mismatch || return 0
    echo "OpenSSH does not match the upgraded OpenSSL, upgrading OpenSSH"
    ${package_manager} -y upgrade "openssh*" || true
    if openssh_openssl_mismatch; then
        echo "WARNING: OpenSSH still does not match OpenSSL, new SSH connections will fail until OpenSSH is upgraded"
    fi
}

# A newer RabbitMQ refuses to boot on data whose required feature flags are off (nodes upgraded from older releases keep new flags off), so a broker about to be upgraded turns them all on first
enable_rabbitmq_feature_flags () {
    local update_code
    rpm -q rabbitmq-server >/dev/null 2>&1 || return 0
    { ${package_manager} -q check-update rabbitmq-server >/dev/null 2>&1; update_code=$?; } || true
    [ "${update_code}" -ne 0 ] || return 0
    # Exit code 100 means an update is pending; any other one is a failed check, and the install that follows may still upgrade the broker
    [ "${update_code}" -eq 100 ] || echo "Warning: could not check for a RabbitMQ update (exit code ${update_code}), enabling its feature flags in case it is upgraded" >&2
    if systemctl is-active --quiet rabbitmq-server; then
        timeout 120 rabbitmqctl enable_feature_flag all >/dev/null || echo "Warning: could not enable all RabbitMQ feature flags; if RabbitMQ fails to start after the update, see /var/log/rabbitmq" >&2
    else
        echo "Warning: RabbitMQ is not running, so its feature flags cannot be enabled before the upgrade; if it fails to start after the update, see /var/log/rabbitmq" >&2
    fi
}

# install-preq.sh moves the localhost rules of PostgreSQL to scram-sha-256, which refuses a role created earlier with an md5 hash, so the Docs password is set again and stored as SCRAM
repair_docs_db_login () {
    local DS_CONFIG="/etc/${package_sysname}/documentserver/local.json" DB_HOST DB_PORT DB_NAME DB_USER DB_PASS HASH_TYPE
    [ -f "${DS_CONFIG}" ] && systemctl is-active --quiet postgresql || return 0
    [ -r /var/lib/pgsql/data/pg_hba.conf ] || { echo "Warning: /var/lib/pgsql/data/pg_hba.conf is missing or unreadable, so the Docs database password is not checked; if Docs cannot log in after a restart, set it again" >&2; return 0; }
    # Only the scram-sha-256 rules refuse an md5 hash, other rules still accept it; CentOS 7 keeps md5 rules and a PostgreSQL without SCRAM
    grep -Eq '^host\s+all\s+all\s+(127\.0\.0\.1/32|::1/128)\s+scram-sha-256' /var/lib/pgsql/data/pg_hba.conf 2>/dev/null || return 0
    DB_HOST=$(jq -r '.services.CoAuthoring.sql.dbHost // empty' "${DS_CONFIG}" 2>/dev/null) || true
    DB_PORT=$(jq -r '.services.CoAuthoring.sql.dbPort // empty' "${DS_CONFIG}" 2>/dev/null) || true
    DB_NAME=$(jq -r '.services.CoAuthoring.sql.dbName // empty' "${DS_CONFIG}" 2>/dev/null) || true
    DB_USER=$(jq -r '.services.CoAuthoring.sql.dbUser // empty' "${DS_CONFIG}" 2>/dev/null) || true
    DB_PASS=$(jq -r '.services.CoAuthoring.sql.dbPass // empty' "${DS_CONFIG}" 2>/dev/null) || true
    # Without dbHost and dbPort Docs uses its defaults, localhost:5432
    case "${DB_HOST:-localhost}" in localhost|127.0.0.1|::1) ;; *) return 0 ;; esac
    [[ "${DB_PORT}" =~ ^[0-9]+$ ]] || DB_PORT=5432
    [ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || return 0
    # The role name goes into SQL unquoted, as the Docs install created it, so only a plain identifier is used
    [[ "${DB_USER}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "Warning: the Docs database user name ${DB_USER} is not a plain identifier, its password is left as it is" >&2; return 0; }
    # A working login is not enough: a server that has not applied the scram-sha-256 rules yet still accepts the md5 hash, which fails after the next restart
    if PGPASSWORD="${DB_PASS}" psql -h localhost -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -w -c ';' >/dev/null 2>&1; then
        HASH_TYPE=$(printf "SELECT left(rolpassword, 3) FROM pg_authid WHERE rolname = lower('%s');\n" "${DB_USER}" | su - postgres -s /bin/bash -c "psql -p ${DB_PORT} -tAq" 2>/dev/null) || { echo "Warning: could not check how PostgreSQL stores the password of ${DB_USER}; if Docs cannot log in after a restart, set it again" >&2; return 0; }
        [ "${HASH_TYPE}" = "md5" ] || return 0
    fi

    echo "Storing the Docs database password of ${DB_USER} as SCRAM, the hash it had is refused by the scram-sha-256 rules"
    # The session asks for SCRAM itself, as password_encryption in postgresql.conf also waits for a reload; a failure must not stop the update half-way, the check below reports it
    printf "SET password_encryption = 'scram-sha-256';\nALTER USER %s WITH PASSWORD '%s';\n" "${DB_USER}" "${DB_PASS//"'"/"''"}" | su - postgres -s /bin/bash -c "psql -p ${DB_PORT} -q -v ON_ERROR_STOP=1" || true
    PGPASSWORD="${DB_PASS}" psql -h localhost -p "${DB_PORT}" -U "${DB_USER}" -d "${DB_NAME}" -w -c ';' >/dev/null 2>&1 || echo "Warning: Docs still cannot log in to PostgreSQL as ${DB_USER}, check /var/lib/pgsql/data/pg_hba.conf" >&2
}

DIST=$(rpm -qa --queryformat '%{NAME}\n' | grep -E 'centos-release|redhat-release|fedora-release' | awk -F '-' '{print $1}' | head -n 1)
REV=$(sed -n 's/.*release\ \([0-9]*\).*/\1/p' /etc/redhat-release) || true
DIST=${DIST:-$(awk -F= '/^ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
REV=${REV:-$(awk -F= '/^VERSION_ID=/ {gsub(/"/, "", $2); print tolower($2)}' /etc/os-release)}
REDIS_PACKAGE=$( [[ "$REV" == "10" ]] && echo "valkey" || echo "redis" )

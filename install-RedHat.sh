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

package_sysname="onlyoffice"
command -v dnf >/dev/null 2>&1 && package_manager="dnf" || package_manager="yum"

DS_COMMON_NAME="onlyoffice"
RES_APP_INSTALLED="is already installed"
RES_INSTALL_SUCCESS="Thank you for installing ONLYOFFICE Docs."
RES_QUESTIONS="In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"


res_rabbitmq_update () {
    RES_RABBITMQ_VERSION="You have an old version of RabbitMQ installed. The update will cause the RabbitMQ database to be deleted."
    RES_RABBITMQ_REMINDER="If you use the database only in the ONLYOFFICE configuration, then the update will be safe for you."
    RES_RABBITMQ_INSTALLATION="Select 'Y' to install the new version of RabbitMQ (recommended). Select 'N' to keep the current version of RabbitMQ."
    RES_CHOICE_RABBITMQ="Install a new version of RabbitMQ [Y/N]?"
    RES_CHOICE="Please, enter Y or N"
}

require_value() {
    [ -n "${2-}" ] && return 0
    case "$1" in
        --packagepath | --licensepath ) echo "Error: ${1} requires a file path" >&2 ;;
        * ) echo "Error: Missing value for ${1}" >&2 ;;
    esac
    exit 1
}

while [ "$1" != "" ]; do
    case $1 in
        -h | "-?" | --help ) ;;
        -* ) require_value "$1" "$2" ;;
    esac

    case $1 in

        -it | --installationtype | --installation_type )
            if [ "$2" != "" ]; then
                INSTALLATION_TYPE=$(echo "$2" | awk '{print toupper($0)}')
                shift
            fi
        ;;

        -skiphc | --skiphardwarecheck )
            if [ "$2" != "" ]; then
                SKIP_HARDWARE_CHECK=$2
                shift
            fi
        ;;

        -u | --update )
            if [ "$2" != "" ]; then
                UPDATE=$2
                shift
            fi
        ;;

        -uni | --uninstall )
            if [ "$2" != "" ]; then
                UNINSTALL=$2
                shift
            fi
        ;;

        -je | --jwtenabled )
            if [ "$2" != "" ]; then
                JWT_ENABLED=$2
                shift
            fi
        ;;

        -jh | --jwtheader )
            if [ "$2" != "" ]; then
                JWT_HEADER=$2
                shift
            fi
        ;;

        -js | --jwtsecret )
            if [ "$2" != "" ]; then
                JWT_SECRET=$2
                shift
            fi
        ;;

        -we | --wopienabled )
            if [ "$2" != "" ]; then
                WOPI_ENABLED=$2
                shift
            fi
        ;;

        -gb | --gitbranch )
            if [ "$2" != "" ]; then
                GIT_BRANCH=$2
                shift
            fi
        ;;

        -ls | --localscripts )
            if [ "$2" != "" ]; then
                LOCAL_SCRIPTS=$2
                shift
            fi
        ;;

        -dp | --docsport )
            if [ "$2" != "" ]; then
                DS_PORT=$2
                shift
            fi
        ;;

        --packagepath )
            DS_PACKAGE_PATH=$2
            shift
        ;;

        --licensepath )
            DS_LICENSE_PATH=$2
            shift
        ;;

        '-?' | -h | --help )
            echo "  Usage $0 [PARAMETER] [[PARAMETER], ...]"
            echo "    Parameters:"
            echo "      -it, --installationtype           installation type (COMMUNITY|ENTERPRISE|DEVELOPER)"
            echo "      -u, --update                      use to update existing components (true|false)"
            echo "      -uni, --uninstall                 uninstall ONLYOFFICE Docs (true|false)"
            echo "      -skiphc, --skiphardwarecheck      use to skip hardware check (true|false)"
            echo "      -je, --jwtenabled                 specifies whether JWT validation is enabled (true|false)"
            echo "      -jh, --jwtheader                  defines the HTTP header that will be used to send the JWT"
            echo "      -js, --jwtsecret                  defines the secret key to validate the JWT in the request"
            echo "      -we, --wopienabled                specifies whether WOPI protocol is enabled (true|false)"
            echo "      -ls, --localscripts               use 'true' to run local scripts (true|false)"
            echo "      -dp, --docsport                   docs port (default value 80)"
            echo "      --packagepath                     path to a local .rpm package"
            echo "      --licensepath                     path to an Enterprise or Developer license file"
            echo "      -?, -h, --help                    this help"
            echo
            exit 0
        ;;

    esac
    shift
done

if [ -z "${INSTALLATION_TYPE}" ]; then
    INSTALLATION_TYPE=${INSTALLATION_TYPE:-ENTERPRISE}
fi

# docs-install.sh passes the secret in the environment, the command line parameter still wins; it stays out of the xtrace output
XTRACE_STATE=""
[[ $- == *x* ]] && XTRACE_STATE="on"
set +x
JWT_SECRET=${JWT_SECRET:-${OCI_JWT_SECRET:-}}
if [ -n "${XTRACE_STATE}" ]; then set -x; fi
unset OCI_JWT_SECRET XTRACE_STATE

if [ -z "${UPDATE}" ]; then
    UPDATE="false"
fi

if [ -z "${SKIP_HARDWARE_CHECK}" ]; then
    SKIP_HARDWARE_CHECK="false"
fi

if [ -z "${LOCAL_SCRIPTS}" ]; then
    LOCAL_SCRIPTS="false"
fi

validate_bool() {
    case "$2" in
        true | false ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false." >&2; exit 1 ;;
    esac
}

case "${INSTALLATION_TYPE}" in
    COMMUNITY | ENTERPRISE | DEVELOPER ) ;;
    * ) echo "Error: Invalid --installationtype '${INSTALLATION_TYPE}'. Valid values: COMMUNITY, ENTERPRISE, DEVELOPER." >&2; exit 1 ;;
esac

validate_bool --update "$UPDATE"
validate_bool --skiphardwarecheck "$SKIP_HARDWARE_CHECK"
validate_bool --localscripts "$LOCAL_SCRIPTS"
[ -n "$UNINSTALL" ] && validate_bool --uninstall "$UNINSTALL"
[ -n "$JWT_ENABLED" ] && validate_bool --jwtenabled "$JWT_ENABLED"
[ -n "$WOPI_ENABLED" ] && validate_bool --wopienabled "$WOPI_ENABLED"

if [ -n "${DS_PACKAGE_PATH}" ]; then
    [ -f "${DS_PACKAGE_PATH}" ] || { echo "Error: package not found: ${DS_PACKAGE_PATH}" >&2; exit 1; }
    [[ "${DS_PACKAGE_PATH}" = *.rpm ]] || { echo "Error: expected an .rpm package: ${DS_PACKAGE_PATH}" >&2; exit 1; }
    DS_PACKAGE_PATH=$(readlink -f "${DS_PACKAGE_PATH}")
fi

[ -z "${DS_LICENSE_PATH:-}" ] || [ -f "$DS_LICENSE_PATH" ] || { echo "Error: license file not found: $DS_LICENSE_PATH" >&2; exit 1; }

DOWNLOAD_BASE_URL="https://download.onlyoffice.com/docs"
[ -n "${GIT_BRANCH}" ] && DOWNLOAD_BASE_URL="https://raw.githubusercontent.com/ONLYOFFICE/OneClickInstall-Docs/${GIT_BRANCH}"

# Downloads a script into REMOTE_SCRIPT and exits on errors; the caller sources it, because a source inside a function makes its declare variables local
fetch_remote_script() {
    REMOTE_SCRIPT=$(curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_BASE_URL}/$1") || { echo "Error: failed to download $1" >&2; exit 1; }
    [ -n "${REMOTE_SCRIPT}" ] || { echo "Error: downloaded $1 is empty" >&2; exit 1; }
    bash -n <<< "${REMOTE_SCRIPT}" || { echo "Error: downloaded $1 is not a valid script" >&2; exit 1; }
}

if [ "${UNINSTALL}" = "true" ]; then
    if [ "${LOCAL_SCRIPTS}" == "true" ]; then
        source install-RedHat/uninstall.sh
    else
        fetch_remote_script install-RedHat/uninstall.sh
        source <(printf '%s\n' "${REMOTE_SCRIPT}")
    fi
    exit 0
fi

if [ -z "${DS_PACKAGE_PATH:-}" ] && grep -qE 'release 7([.]|[[:space:]]|$)' /etc/redhat-release 2>/dev/null; then
    echo "EL7 requires a compatible package built on request. Contact support and install it with --packagepath." >&2
    exit 1
fi

cat > /etc/yum.repos.d/onlyoffice.repo <<END
[onlyoffice]
name=onlyoffice repo
baseurl=https://download.onlyoffice.com/repo/centos/main/noarch/
gpgcheck=1
gpgkey=https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE
enabled=1
END

if [ "$LOCAL_SCRIPTS" == "true" ]; then
    source install-RedHat/tools.sh
    source "$(dirname -- "${BASH_SOURCE[0]}")/common/check-ports.sh"
else
    fetch_remote_script install-RedHat/tools.sh
    source <(printf '%s\n' "${REMOTE_SCRIPT}")
    fetch_remote_script common/check-ports.sh
    source <(printf '%s\n' "${REMOTE_SCRIPT}")
fi
[ "$DOCUMENT_SERVER_INSTALLED" != true ] || [ "$UPDATE" = true ] || exit 0

# Not an && || list: set -e is off for everything sourced inside one
PREQ_SCRIPT="install-RedHat/install-preq.sh"
[ ! -f /etc/amazon-linux-release ] || PREQ_SCRIPT="install-RedHat/install-preq-amzn.sh"
if [ "$LOCAL_SCRIPTS" == "true" ]; then
    source "${PREQ_SCRIPT}"
    source install-RedHat/install-app.sh
else
    fetch_remote_script "${PREQ_SCRIPT}"
    source <(printf '%s\n' "${REMOTE_SCRIPT}")
    fetch_remote_script install-RedHat/install-app.sh
    source <(printf '%s\n' "${REMOTE_SCRIPT}")
fi

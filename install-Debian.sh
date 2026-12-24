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

package_sysname="onlyoffice"
DS_COMMON_NAME="onlyoffice"
RES_APP_INSTALLED="is already installed"
RES_INSTALL_SUCCESS="Thank you for installing ONLYOFFICE Docs."
RES_QUESTIONS="In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"

while [ "$1" != "" ]; do
    case $1 in
        -h | '-?' | --help ) ;;
        # Only whether a value is present goes to the check, a secret value would show in the xtrace output
        -* ) [ -n "${2:+set}" ] || { echo "Error: Missing value for ${1%%=*}" >&2; exit 1; } ;;
    esac

    case $1 in
        -it | --installationtype | --installation_type ) INSTALLATION_TYPE=${2^^}; shift ;;
        -skiphc | --skiphardwarecheck ) SKIP_HARDWARE_CHECK=$2; shift ;;
        -u | --update ) UPDATE=$2; shift ;;
        -uni | --uninstall ) UNINSTALL=$2; shift ;;
        -je | --jwtenabled ) DS_JWT_ENABLED=$2; shift ;;
        -jh | --jwtheader ) DS_JWT_HEADER=$2; shift ;;
        -js | --jwtsecret ) DS_JWT_SECRET=$2; shift ;;
        -we | --wopienabled ) WOPI_ENABLED=$2; shift ;;
        -gb | --gitbranch ) GIT_BRANCH=$2; shift ;;
        -ls | --localscripts ) LOCAL_SCRIPTS=$2; shift ;;
        -dp | --docsport ) DS_PORT=$2; shift ;;
        --packagepath ) DS_PACKAGE_PATH=$2; shift ;;
        --licensepath ) DS_LICENSE_PATH=$2; shift ;;
        -h | '-?' | --help )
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
            echo "      --packagepath                     path to a local .deb package"
            echo "      --licensepath                     path to an Enterprise or Developer license file"
            echo "      -?, -h, --help                    this help"
            echo
            exit 0
        ;;
        # An unknown parameter becomes an error in the next release
        -*=* ) echo "Warning: unknown parameter ${1%%=*} is ignored" >&2 ;;
        # Its value is skipped too, or a secret that starts with - would be printed as one more parameter. The name of the next parameter is not a value
        -* ) echo "Warning: unknown parameter $1 is ignored" >&2; case $2 in '-?' ) ;; [!-]* | *[!a-z_-]* ) shift ;; esac ;;
    esac
    shift
done

# docs-install.sh passes the secret in the environment, the command line parameter still wins; it stays out of the xtrace output
XTRACE_STATE=""
[[ $- == *x* ]] && XTRACE_STATE="on"
set +x
DS_JWT_SECRET=${DS_JWT_SECRET:-${OCI_JWT_SECRET:-}}
if [ -n "${XTRACE_STATE}" ]; then set -x; fi
unset OCI_JWT_SECRET XTRACE_STATE

INSTALLATION_TYPE="${INSTALLATION_TYPE:-ENTERPRISE}"
UPDATE="${UPDATE:-false}"
SKIP_HARDWARE_CHECK="${SKIP_HARDWARE_CHECK:-false}"
LOCAL_SCRIPTS="${LOCAL_SCRIPTS:-false}"

DOWNLOAD_URL_PREFIX="https://download.onlyoffice.com/docs"
[ -n "${GIT_BRANCH}" ] && DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/ONLYOFFICE/OneClickInstall-Docs/${GIT_BRANCH}"

# Sources a part of the installer. Exits itself on errors: a call inside || or an if condition would switch off set -e for the whole part
load_part() {
    local PART_BODY

    if [ "${LOCAL_SCRIPTS}" = "true" ]; then
        source "$1"
        return 0
    fi
    PART_BODY=$(curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL_PREFIX}/$1") || { echo "Error: failed to download $1" >&2; exit 1; }
    [ -n "${PART_BODY}" ] || { echo "Error: downloaded $1 is empty" >&2; exit 1; }
    bash -n <<< "${PART_BODY}" || { echo "Error: downloaded $1 is not a valid script" >&2; exit 1; }
    source <(printf '%s\n' "${PART_BODY}")
}

# Suppress interactive apt/needrestart prompts during automated installs
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

# The parts of the installer and the repository key are downloaded with curl
if ! command -v curl >/dev/null 2>&1; then
    # The timeout does not cover the lock of the package lists, which apt-daily can hold on a new host
    until apt-get -y update --allow-releaseinfo-change; do
        [ "${SECONDS}" -lt 60 ] || { echo "Error: the package lists could not be updated" >&2; exit 1; }
        sleep 5
    done
    apt-get -o DPkg::Lock::Timeout=60 install -yq curl
fi

load_part common/lib.sh
load_part common/deb.sh

validate_choice --installationtype "${INSTALLATION_TYPE}" COMMUNITY ENTERPRISE DEVELOPER
validate_bool --update "${UPDATE}"
validate_bool --uninstall "${UNINSTALL:-false}"
validate_bool --skiphardwarecheck "${SKIP_HARDWARE_CHECK}"
validate_bool --localscripts "${LOCAL_SCRIPTS}"
validate_bool --jwtenabled "${DS_JWT_ENABLED:-true}"
validate_bool --wopienabled "${WOPI_ENABLED:-false}"

if [ -n "${DS_PACKAGE_PATH}" ]; then
    [ -f "${DS_PACKAGE_PATH}" ] || die "package not found: ${DS_PACKAGE_PATH}"
    [[ "${DS_PACKAGE_PATH}" = *.deb ]] || die "expected a .deb package: ${DS_PACKAGE_PATH}"
    DS_PACKAGE_PATH=$(readlink -f "${DS_PACKAGE_PATH}")
fi
[ -z "${DS_LICENSE_PATH}" ] || [ -f "${DS_LICENSE_PATH}" ] || die "license file not found: ${DS_LICENSE_PATH}"

if [ "${UNINSTALL}" = "true" ]; then
    trap resume_apt_timers EXIT
    pause_apt_timers
    load_part install-Debian/uninstall.sh
    exit 0
fi

# Check hardware, architecture and OS support before the host is modified
load_part install-Debian/tools.sh

trap resume_apt_timers EXIT
pause_apt_timers
wait_for_dpkg_lock

apt_get -y update --allow-releaseinfo-change
apt_get install -yq sudo dirmngr

# add onlyoffice repo
echo "deb [signed-by=/usr/share/keyrings/onlyoffice.gpg] https://download.onlyoffice.com/repo/debian squeeze main" | tee /etc/apt/sources.list.d/onlyoffice.list
install_repo_key https://download.onlyoffice.com/GPG-KEY-ONLYOFFICE /usr/share/keyrings/onlyoffice.gpg

export LANG="en_US.UTF-8" LANGUAGE="en_US:en" LC_ALL="en_US.UTF-8"

load_part common/check-ports.sh
[ "${DOCUMENT_SERVER_INSTALLED}" != "true" ] || [ "${UPDATE}" = "true" ] || exit 0

load_part common/docs-db.sh
load_part install-Debian/install-preq.sh
load_part install-Debian/install-app.sh

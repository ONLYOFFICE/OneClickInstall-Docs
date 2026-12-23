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

# PARAMETERS from the environment is split into words on purpose and parsed like the arguments, so its secrets are moved to the environment too
read -r -a ENV_PARAMS <<< "$PARAMETERS"
PARAMS=(-it COMMUNITY)
DOCKER=""
LOCAL_SCRIPTS="false"
HELP="false"
ENABLE_LOGGING="true"

parse_arguments () {
    while [ "$1" != "" ]; do
        case $1 in
            -log | --logging )
                if [ "$2" == "true" ] || [ "$2" == "false" ]; then
                    ENABLE_LOGGING=$2
                    shift 2
                    continue
                fi
            ;;

            -ls | --localscripts )
                if [ "$2" == "true" ] || [ "$2" == "false" ]; then
                    PARAMS+=("$1")
                    LOCAL_SCRIPTS=$2
                    shift
                fi
            ;;

            -uni | --uninstall )
                if [ "$2" == "true" ] || [ "$2" == "false" ]; then
                    PARAMS+=("$1")
                    UNINSTALL=$2
                    shift
                fi
            ;;

            -gb | --gitbranch )
                if [ "$2" != "" ]; then
                    export GIT_BRANCH=$2
                    shift 2
                    continue
                fi
            ;;

            --packagepath )
                [ -n "$2" ] || { echo "Error: --packagepath requires a file path" >&2; exit 1; }
                export DS_PACKAGE_PATH="$2"
                DOCKER="false"
                shift 2
                continue
            ;;

            --licensepath )
                [ -n "$2" ] || { echo "Error: --licensepath requires a file path" >&2; exit 1; }
                export DS_LICENSE_PATH="$2"
                shift 2
                continue
            ;;

            # Secrets reach the installer through the environment, so they are not in its command line
            -p | --password )
                if [ -n "$2" ]; then
                    export OCI_REGISTRY_PASSWORD="$2"
                    shift 2
                    continue
                fi
            ;;

            -js | --jwtsecret )
                if [ -n "$2" ]; then
                    export OCI_JWT_SECRET="$2"
                    shift 2
                    continue
                fi
            ;;

            "-?" | -h | --help )
                HELP="true"
                DOCKER="true"
                PARAMS+=(-ht "$(basename "$0")")
            ;;
        esac
        PARAMS+=("$1")
        shift
    done
}

# Parsed apart, so a flag without its value at the end of PARAMETERS cannot take the first argument as the value
# Untraced: the calls and the -p/-js branches would print the secrets in the xtrace output
XTRACE_STATE=""
[[ $- == *x* ]] && XTRACE_STATE="on"
set +x
parse_arguments "${ENV_PARAMS[@]}"
parse_arguments "$@"
if [ -n "${XTRACE_STATE}" ]; then set -x; fi
unset XTRACE_STATE

root_checking () {
	# Docker Desktop runs per user, root is refused by the macOS block at the top
	[[ "$OSTYPE" == darwin* ]] && return 0
	[[ $EUID -eq 0 ]] || { echo "To perform this action you must be logged in with root rights"; exit 1; }
}

is_command_exists () {
    type "$1" &> /dev/null
}

install_curl () {
	if is_command_exists apt-get; then
		apt-get -y update
		apt-get -y -q install curl
	elif is_command_exists yum; then
		yum -y install curl
	fi

	is_command_exists curl || { echo "Command curl not found."; exit 1; }
}

read_installation_method() {
    echo "Select 'Y' to install ONLYOFFICE Docs using Docker (recommended)."
    echo "Select 'N' to install it using RPM/DEB packages."
    while true; do
        # A closed stdin would repeat the question forever
        read -r -p "Install with Docker [Y/N/C]? " choice || [ -n "$choice" ] || { echo; echo "Error: no answer on stdin, run in a terminal or pipe the answer (echo N | bash docs-install.sh ...)" >&2; exit 1; }
        case "$choice" in
            [yY]) DOCKER="true"; break ;;
            [nN]) DOCKER="false"; break ;;
            [cC]) exit 0 ;;
            *) echo "Please, enter Y, N, or C to cancel." ;;
        esac
    done
}

root_checking

is_command_exists curl || install_curl

if [ "$UNINSTALL" = "true" ] && is_command_exists docker && docker ps -a --format '{{.Names}}' | grep -qx 'onlyoffice-document-server'; then
    DOCKER="true"
fi

# Only the Docker installation is available on macOS
[[ "$OSTYPE" == darwin* ]] && DOCKER="true"

[ "$HELP" == "false" ] && [ "$UNINSTALL" != "true" ] && [ -z "$DOCKER" ] && read_installation_method

if [ "$DOCKER" = "true" ]; then
    SCRIPT="install.sh"
elif [ -f /etc/redhat-release ] || [ -f /etc/amazon-linux-release ]; then
    SCRIPT="install-RedHat.sh"
elif [ -f /etc/debian_version ] || grep -qsi "openkylin" /etc/os-release; then
    SCRIPT="install-Debian.sh"
else
    echo "Not supported OS" >&2
    exit 1
fi

DOWNLOAD_URL_PREFIX="https://download.onlyoffice.com/docs"
[ -n "$GIT_BRANCH" ] && DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/ONLYOFFICE/OneClickInstall-Docs/${GIT_BRANCH}"
if [ "$LOCAL_SCRIPTS" != "true" ]; then
    curl -fsSL --retry 3 -O "${DOWNLOAD_URL_PREFIX}/${SCRIPT}" || { echo "Error: failed to download ${SCRIPT}" >&2; exit 1; }
fi

# The values of these parameters are masked in the log
LOG_SECRET_PARAMETERS="-p --password -js --jwtsecret"

# The log is optional: when the logging helpers cannot be loaded, the installation runs without it
if [ "$ENABLE_LOGGING" = "true" ]; then
    LOGGING_SCRIPT="common/logging.sh"
    if [ "$LOCAL_SCRIPTS" = "true" ]; then
        source "${LOGGING_SCRIPT}" || ENABLE_LOGGING="false"
    else
        # A temporary file instead of source <(...): bash 3.2 on macOS reads nothing from process substitution in source
        LOGGING_SCRIPT_TMP=$(mktemp)
        if curl -fsSL --retry 3 "${DOWNLOAD_URL_PREFIX}/${LOGGING_SCRIPT}" -o "${LOGGING_SCRIPT_TMP}" && bash -n "${LOGGING_SCRIPT_TMP}"; then
            source "${LOGGING_SCRIPT_TMP}"
        else
            echo "Warning: failed to load ${LOGGING_SCRIPT}, the installation runs without a log" >&2
            ENABLE_LOGGING="false"
        fi
        rm -f "${LOGGING_SCRIPT_TMP}"
    fi
fi

if [ "$ENABLE_LOGGING" = "true" ]; then
    run_with_log "${SCRIPT}" "${PARAMS[@]}"
else
    bash "${SCRIPT}" "${PARAMS[@]}" || EXIT_CODE=$?
fi
[ "${LOCAL_SCRIPTS}" != "true" ] && rm -f "${SCRIPT}"
[ "$ENABLE_LOGGING" = "true" ] && finish_log
exit ${EXIT_CODE:-0}

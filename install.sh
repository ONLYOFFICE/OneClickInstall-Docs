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

# Installs ONLYOFFICE Docs with Docker: this file loads its parts from the folder install-Docker and starts them.
# The environment can have OCI_REGISTRY_PASSWORD and OCI_JWT_SECRET, the values of --password and --jwtsecret, which every user sees in a command line, and GIT_BRANCH, the value of --gitbranch

# The usage text needs no GNU tools, so --help must not install anything on macOS
MACOS_BOOTSTRAP="true"
for ARG in "$@"; do
    case "$ARG" in
        -h | --help | -\? ) MACOS_BOOTSTRAP="false" ;;
    esac
done

# macOS: refuse sudo, get bash 4+ and GNU tools from Homebrew, re-run under Homebrew bash (keep this block bash 3.2 compatible)
if [[ "$OSTYPE" == darwin* && "$MACOS_BOOTSTRAP" == "true" ]]; then
    [ "$EUID" -eq 0 ] && { echo "On macOS, run this script without sudo" >&2; exit 1; }
    BREW_BIN=$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v brew)
    if [ -z "$BREW_BIN" ]; then
        echo "Homebrew is required on macOS, see https://brew.sh" >&2
        # Rosetta also reports x86_64, so the hardware is asked about Apple Silicon
        if [ "$(uname -m)" = "x86_64" ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != "1" ]; then
            echo "On Intel Macs the Homebrew installer refuses to run, because Homebrew no longer supports Intel: install it manually" >&2
        fi
        exit 1
    fi
    BREW_PREFIX=$("$BREW_BIN" --prefix)
    [ -n "$BREW_PREFIX" ] || { echo "Could not resolve the Homebrew prefix" >&2; exit 1; }
    MISSING_FORMULAE=()
    for FORMULA in bash coreutils findutils gnu-sed grep gnu-tar jq; do
        [ -d "$BREW_PREFIX/opt/$FORMULA" ] || MISSING_FORMULAE+=("$FORMULA")
    done
    [ ${#MISSING_FORMULAE[@]} -eq 0 ] || "$BREW_BIN" install "${MISSING_FORMULAE[@]}" || exit 1
    # Each directory is checked on its own: the user may already have some of them in PATH
    GNU_PATHS=""
    for FORMULA in coreutils findutils gnu-sed grep gnu-tar; do
        case ":$PATH:" in
            *":$BREW_PREFIX/opt/$FORMULA/libexec/gnubin:"*) ;;
            *) GNU_PATHS="$GNU_PATHS$BREW_PREFIX/opt/$FORMULA/libexec/gnubin:" ;;
        esac
    done
    case "$PATH" in
        "$BREW_PREFIX/bin:"*) ;;
        *) GNU_PATHS="$GNU_PATHS$BREW_PREFIX/bin:" ;;
    esac
    export PATH="$GNU_PATHS$PATH"
    if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
        # The new bash does not inherit xtrace anyway, and the traced exec line would show the -p and -js values
        set +x
        exec "$BREW_PREFIX/bin/bash" "$0" "$@"
    fi
fi

DOWNLOAD_URL_PREFIX="https://download.onlyoffice.com/docs"
LOCAL_SCRIPTS="false"

# These two choose where the parts come from, so they are read before the parts parse all the arguments. Other values are not assigned, a password would show in the xtrace output
for ((ARGUMENT_INDEX = 1; ARGUMENT_INDEX < $#; ARGUMENT_INDEX++)); do
    VALUE_INDEX=$((ARGUMENT_INDEX + 1))
    case "${!ARGUMENT_INDEX}" in
        -gb | --gitbranch ) GIT_BRANCH="${!VALUE_INDEX}" ;;
        -ls | --localscripts ) LOCAL_SCRIPTS="${!VALUE_INDEX}" ;;
    esac
done
[ -z "${GIT_BRANCH}" ] || DOWNLOAD_URL_PREFIX="https://raw.githubusercontent.com/ONLYOFFICE/OneClickInstall-Docs/${GIT_BRANCH}"

# Loads a part from the folder of this script or from the download server: load_part <path>
load_part() {
    local PART_FILE
    if [ "${LOCAL_SCRIPTS}" = "true" ]; then
        source "$(dirname "${BASH_SOURCE[0]}")/$1" || { echo "Error: failed to load $1, --localscripts true needs the folders common and install-Docker next to this script" >&2; exit 1; }
        return
    fi
    # A temporary file instead of source <(...): bash 3.2 on macOS reads nothing from process substitution in source
    PART_FILE=$(mktemp) || exit 1
    if ! curl -fsSL --retry 3 --retry-delay 2 "${DOWNLOAD_URL_PREFIX}/$1" -o "${PART_FILE}" || [ ! -s "${PART_FILE}" ] || ! bash -n "${PART_FILE}"; then
        rm -f "${PART_FILE}"
        echo "Error: failed to download ${DOWNLOAD_URL_PREFIX}/$1" >&2
        exit 1
    fi
    source "${PART_FILE}"
    rm -f "${PART_FILE}"
}

if [ "${LOCAL_SCRIPTS}" != "true" ] && ! command -v curl >/dev/null 2>&1; then
    if command -v apt-get >/dev/null 2>&1; then
        apt-get -y update
        apt-get -y -q install curl
    elif command -v yum >/dev/null 2>&1; then
        yum -y install curl
    fi
fi

load_part install-Docker/main.sh

# The call would print the secrets among the arguments in the xtrace output, main turns it on again when they are parsed
XTRACE_STATE=""
[[ $- != *x* ]] || XTRACE_STATE="on"
set +x
main "$@"

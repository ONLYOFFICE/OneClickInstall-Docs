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

# The usage text only needs echo, so --help must not install anything on macOS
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

DISK_REQUIREMENTS=10240
MEMORY_REQUIREMENTS=4096
CORE_REQUIREMENTS=2

PRODUCT="onlyoffice"
BASE_DIR="/app/$PRODUCT"
# The root volume is read-only on macOS and Docker Desktop shares /Users by default
[[ "$OSTYPE" == darwin* ]] && BASE_DIR="$HOME/$PRODUCT"
NETWORK="$PRODUCT"

DOCUMENT_CONTAINER_NAME="onlyoffice-document-server"
DOCUMENT_IMAGE_NAME=""
DOCUMENT_VERSION=""

DIST=""
REV=""
KERNEL=""

UPDATE="false"

USERNAME=""
# docs-install.sh passes the secrets in the environment, a command line parameter still wins; they stay out of the xtrace output
XTRACE_STATE=""
[[ $- == *x* ]] && XTRACE_STATE="on"
set +x
PASSWORD="${OCI_REGISTRY_PASSWORD:-}"
JWT_SECRET="${OCI_JWT_SECRET:-}"
if [ -n "${XTRACE_STATE}" ]; then set -x; fi
unset OCI_REGISTRY_PASSWORD OCI_JWT_SECRET XTRACE_STATE

INSTALL_DOCUMENT_SERVER="true"

USE_AS_EXTERNAL_SERVER="true"

INSTALLATION_TYPE="ENTERPRISE"

HELP_TARGET="install.sh"

JWT_ENABLED=""

SKIP_HARDWARE_CHECK="false"
SKIP_VERSION_CHECK="false"

DOCS_PORT=80;

require_value() {
    [ -n "${2-}" ] && return 0
    case "$1" in
        --licensepath ) echo "Error: ${1} requires a file path" >&2 ;;
        * ) echo "Error: Missing value for ${1}" >&2 ;;
    esac
    exit 1
}

while [ "$1" != "" ]; do
    case $1 in
        -h | "-?" | --help ) ;;
        # Only whether a value is present goes to the check, a secret value would show in the xtrace output
        -* ) require_value "$1" "${2:+set}" ;;
    esac

    case $1 in

        -di | --documentimage )
            if [ "$2" != "" ]; then
                DOCUMENT_IMAGE_NAME=$2
                shift
            fi
        ;;

        -dv | --documentversion )
            if [ "$2" != "" ]; then
                DOCUMENT_VERSION=$2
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

        -reg | --registry )
            if [ "$2" != "" ]; then
                REGISTRY_URL=$2
                shift
            fi
        ;;

        -un | --username )
            if [ "$2" != "" ]; then
                USERNAME=$2
                shift
            fi
        ;;

        -p | --password )
            # Both the check and the assignment would print the secret in the xtrace output
            XTRACE_STATE=""
            [[ $- == *x* ]] && XTRACE_STATE="on"
            set +x
            if [ "$2" != "" ]; then
                PASSWORD=$2
                shift
            fi
            if [ -n "${XTRACE_STATE}" ]; then set -x; fi
            unset XTRACE_STATE
        ;;

        -es | --externalserver | --useasexternalserver )
            if [ "$2" != "" ]; then
                USE_AS_EXTERNAL_SERVER=$2
                shift
            fi
        ;;

        -it | --installationtype | --installation_type )
            if [ "$2" != "" ]; then
                INSTALLATION_TYPE=$(echo "$2" | awk '{print toupper($0)}');
                shift
            fi
        ;;

        --licensepath )
            DS_LICENSE_PATH=$2
            shift
        ;;

        -ht | --helptarget )
            if [ "$2" != "" ]; then
                HELP_TARGET=$2
                shift
            fi
        ;;

        -skiphc | --skiphardwarecheck )
            if [ "$2" != "" ]; then
                SKIP_HARDWARE_CHECK=$2
                shift
            fi
        ;;

        -skipvc | --skipversioncheck )
            if [ "$2" != "" ]; then
                SKIP_VERSION_CHECK=$2
                shift
            fi
        ;;

        -dp | --docsport )
            if [ "$2" != "" ]; then
                DOCS_PORT=$2
                shift
            fi
        ;;

        -ls | --localscripts )
            if [ "$2" != "" ]; then
                LOCAL_SCRIPTS=$2
                shift
            fi
        ;;

        -ids | --installdocs | --installdocumentserver )
            if [ "$2" != "" ]; then
                INSTALL_DOCUMENT_SERVER=$2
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
            # Both the check and the assignment would print the secret in the xtrace output
            XTRACE_STATE=""
            [[ $- == *x* ]] && XTRACE_STATE="on"
            set +x
            if [ "$2" != "" ]; then
                JWT_SECRET=$2
                shift
            fi
            if [ -n "${XTRACE_STATE}" ]; then set -x; fi
            unset XTRACE_STATE
        ;;

        -we | --wopienabled )
            if [ "$2" != "" ]; then
                WOPI_ENABLED=$2
                shift
            fi
        ;;

        -led | --letsencryptdomain )
            if [ "$2" != "" ]; then
                LETS_ENCRYPT_DOMAIN=$2
                shift
            fi
        ;;

        -lem | --letsencryptmail )
            if [ "$2" != "" ]; then
                LETS_ENCRYPT_MAIL=$2
                shift
            fi
        ;;

        '-?' | -h | --help )
            echo
            echo "  Usage: bash $HELP_TARGET [PARAMETER] [[PARAMETER], ...]"
            echo

            echo "DOCKER REGISTRY AUTH:"
            echo "--registry               <URL>              Docker registry URL (e.g., https://myregistry.com:5000)"
            echo "--username               <USERNAME>         Docker registry login"
            echo "--password               <PASSWORD>         Docker registry password"
            echo
            echo "INSTALLATION MODE:"
            echo "--installationtype       <EDITION>          Installation type: COMMUNITY | ENTERPRISE | DEVELOPER"
            echo "--update                 <true|false>       Update existing components"
            echo "--uninstall              <true|false>       Uninstall ONLYOFFICE Docs"
            echo "--localscripts           <true|false>       Use local scripts"
            # Only the entry script parses --logging, so install.sh run directly does not offer it
            [ "${HELP_TARGET}" != "install.sh" ] && echo "--logging                <true|false>       Keep a compacted log if the installation fails (default: true)"
            echo
            echo "DOCUMENT SERVER OPTIONS:"
            echo "--documentimage          <name|path>        Document image name or .tar.gz file path"
            echo "--documentversion        <VERSION_TAG>      Document version tag"
            echo "--installdocs            <true|false|pull>  Install or update Document Server"
            echo "--docsport               <PORT>             Port for ONLYOFFICE Docs (default: $DOCS_PORT)"
            echo "--licensepath            <FILE>             Enterprise or Developer license file"
            echo "--externalserver         <true|false>       Expose Docs externally (default: true)"
            echo "--wopienabled            <true|false>       Enable WOPI protocol"
            echo
            echo "JWT AUTHENTICATION:"
            echo "--jwtenabled             <true|false>       Enable JWT validation"
            echo "--jwtheader              <HEADER_NAME>      HTTP header for JWT (default: AuthorizationJwt)"
            echo "--jwtsecret              <JWT_SECRET>       Secret key to validate JWT"
            echo
            echo "ADVANCED OPTIONS:"
            echo "--skiphardwarecheck      <true|false>       Skip hardware check"
            echo "--skipversioncheck       <true|false>       Skip version check during update"
            echo "--letsencryptdomain      <DOMAIN>           Domain for Let's Encrypt certificate (e.g., docs.example.com)"
            echo "--letsencryptmail        <EMAIL>            Admin email for Let's Encrypt (e.g., admin@example.com)"
            echo
            echo "EXAMPLES:"
            echo "  # 1. Quick install on non-default port 8080 (default is 80)"
            echo "  sudo bash $HELP_TARGET --docsport 8080"
            echo
            echo "  # 2. Update and skipping hardware checks"
            echo "  sudo bash $HELP_TARGET --update true --skiphardwarecheck true"
            echo
            echo "  # 3. Install from private registry"
            echo "  sudo bash $HELP_TARGET --registry https://reg.example.com:5000 --username USER --password PASS"
            echo
            echo "  # 4. Install specific Document Server image & version"
            echo "  sudo bash $HELP_TARGET --documentimage onlyoffice/documentserver --documentversion 8.3.3"
            echo
            echo "  # 5. Enable JWT with custom header/secret"
            echo "  sudo bash $HELP_TARGET --jwtenabled true --jwtheader \"AuthorizationJwt\" --jwtsecret \"SecretString\""
            echo
            echo "  # 6. Pull images only"
            echo "  sudo bash $HELP_TARGET --installdocs pull --documentimage onlyoffice/documentserver --documentversion 8.0.0"
            echo
            echo "  # 7. Install with free HTTPS via Let's Encrypt"
            echo "  sudo bash $HELP_TARGET --letsencryptdomain docs.example.com --letsencryptmail admin@example.com"
            echo
            exit 0
        ;;

        * )
            echo "Unknown parameter $1" 1>&2
            exit 1
        ;;
    esac
    shift
done

validate_bool() {
    case "$2" in
        true | false ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false." >&2; exit 1 ;;
    esac
}

validate_bool_or_pull() {
    case "$2" in
        true | false | pull ) ;;
        * ) echo "Error: Invalid ${1} '${2}'. Valid values: true, false, pull." >&2; exit 1 ;;
    esac
}

case "${INSTALLATION_TYPE}" in
    COMMUNITY | ENTERPRISE | DEVELOPER ) ;;
    * ) echo "Error: Invalid --installationtype '${INSTALLATION_TYPE}'. Valid values: COMMUNITY, ENTERPRISE, DEVELOPER." >&2; exit 1 ;;
esac

validate_bool --update "$UPDATE"
validate_bool --externalserver "$USE_AS_EXTERNAL_SERVER"
validate_bool --skiphardwarecheck "$SKIP_HARDWARE_CHECK"
validate_bool --skipversioncheck "$SKIP_VERSION_CHECK"
validate_bool_or_pull --installdocs "$INSTALL_DOCUMENT_SERVER"
[ -n "$UNINSTALL" ] && validate_bool --uninstall "$UNINSTALL"
[ -n "$JWT_ENABLED" ] && validate_bool --jwtenabled "$JWT_ENABLED"
[ -n "$WOPI_ENABLED" ] && validate_bool --wopienabled "$WOPI_ENABLED"
[ -n "$LOCAL_SCRIPTS" ] && validate_bool --localscripts "$LOCAL_SCRIPTS"

[ -z "${DS_LICENSE_PATH:-}" ] || [ -f "$DS_LICENSE_PATH" ] || { echo "Error: license file not found: $DS_LICENSE_PATH" >&2; exit 1; }

is_macos () {
    [[ "$OSTYPE" == darwin* ]]
}

root_checking () {
    # Docker Desktop runs per user, root is refused by the macOS block at the top
    is_macos && return 0
    [[ ${EUID} -eq 0 ]] || { echo "To perform this action you must be logged in with root rights"; exit 1; }
}

command_exists () {
    type "$1" &> /dev/null
}

file_exists () {
    [[ -z "$1" ]] && { echo "file path is empty"; exit 1; }
    [[ -f "$1" ]]
}

install_curl () {
    if command_exists apt-get; then
        apt-get -y update
        apt-get -y -q install curl
    elif command_exists yum; then
        yum -y install curl
    fi

    if ! command_exists curl; then
        echo "command curl not found"
        exit 1
    fi
}

# Installs epel-release only when its signature matches the EPEL key with the pinned fingerprint
install_epel_release () {
    local EPEL_DIR EPEL_KEY_FINGERPRINT
    rpm -q epel-release >/dev/null 2>&1 && return 0
    case "$REV" in
        7) EPEL_KEY_FINGERPRINT="91E97D7C4A5E96F17F3E888F6A2FAEA2352C64E5" ;;
        8) EPEL_KEY_FINGERPRINT="94E279EB8D8F25B21810ADF121EA45AB2F86D6A1" ;;
        9) EPEL_KEY_FINGERPRINT="FF8AD1344597106ECE813B918A3872BF3228467C" ;;
        10) EPEL_KEY_FINGERPRINT="7D8D15CBFC4E62688591FB2633D98517E37ED158" ;;
        *) echo "Warning: no EPEL key is known for release ${REV}, EPEL is not added" >&2; return 1 ;;
    esac
    # Minimal EL10 images ship no gpg, which reads the key fingerprint below; check it again in case the package gives no gpg command
    { command -v gpg >/dev/null 2>&1 || { yum -y install gnupg2 && command -v gpg >/dev/null 2>&1; }; } || { echo "Error: gpg is required to verify the EPEL key and could not be installed" >&2; return 1; }
    EPEL_DIR=$(mktemp -d) || return 1
    # A private GNUPGHOME keeps the key check from creating a keyring of root; the rpm of EL7 reports a verified signature as "pgp md5 OK"
    if curl -fsSL --retry 3 "https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-${REV}" -o "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       [ "$(GNUPGHOME="${EPEL_DIR}" gpg --with-colons --with-fingerprint "${EPEL_DIR}/RPM-GPG-KEY-EPEL" 2>/dev/null | awk -F: '$1 == "fpr" {print $10; exit}')" = "${EPEL_KEY_FINGERPRINT}" ] &&
       rpm --import "${EPEL_DIR}/RPM-GPG-KEY-EPEL" &&
       curl -fsSL --retry 3 "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${REV}.noarch.rpm" -o "${EPEL_DIR}/epel-release.rpm" &&
       rpmkeys --checksig "${EPEL_DIR}/epel-release.rpm" | grep -qE 'signatures OK|pgp md5 OK' &&
       yum install -y "${EPEL_DIR}/epel-release.rpm"; then
        rm -rf "${EPEL_DIR}"
        return 0
    fi
    rm -rf "${EPEL_DIR}"
    echo "Warning: the EPEL release package could not be verified and installed" >&2
    return 1
}

install_jq () {
    if command_exists apt-get; then
        apt-get -y update
        apt-get -y -q install jq
    elif command_exists yum; then
        # EPEL is needed only where the distribution has no jq
        yum -y install jq || { install_epel_release && yum -y install jq; }
    fi

    if ! command_exists jq; then
        echo "command jq not found"
        exit 1
    fi
}

install_netstat () {
    if command_exists apt-get; then
        apt-get -y -q install net-tools
    elif command_exists yum; then
        yum -y install net-tools
    fi

    if ! command_exists netstat; then
        echo "command netstat not found"
        exit 1
    fi
}

get_os_info () {
    OS=$(uname | tr '[:upper:]' '[:lower:]')

    case "${OS}" in
        windowsnt|sunos|aix)
            echo "Not supported OS"
            exit 1
            ;;
        darwin)
            MACH=$(uname -m)

            if [[ "${MACH}" != "x86_64" && "${MACH}" != "arm64" ]]; then
                echo "Currently only supports 64bit OS's"
                exit 1
            fi

            KERNEL=$(uname -r)
            DIST=$(sw_vers -productName)
            REV=$(sw_vers -productVersion)
            ;;
        linux)
            MACH=$(uname -m)

            if [[ "${MACH}" != "x86_64" && "${MACH}" != "aarch64" && "${MACH}" != "arm64" ]]; then
                echo "Currently only supports 64bit OS's"
                exit 1
            fi

            KERNEL=$(uname -r)

            if [ -f /etc/redhat-release ]; then
                DIST=$(sed 's/ release.*//' /etc/redhat-release)
                REV=$(grep -oP '(?<=release )\d+' /etc/redhat-release || awk -F= '/VERSION_ID/{gsub(/"/,"");print $2}' /etc/os-release)
            elif [ -f /etc/SuSE-release ]; then
                DIST="SuSe"
                REV=$(awk -F= '/^VERSION_ID/{gsub(/"/,"");print $2}' /etc/os-release)
            elif [ -f /etc/debian_version ]; then
                DIST="Debian"
                REV=$(cat /etc/debian_version)
                [ -f /etc/lsb-release ] && {
                    DIST=$(awk -F= '/^DISTRIB_ID/{print $2}' /etc/lsb-release)
                    REV=$(awk -F= '/^DISTRIB_RELEASE/{print $2}' /etc/lsb-release)
                }
            elif [ -f /etc/os-release ]; then
                DIST=$(awk -F= '/^ID/{gsub(/"/,"");print $2}' /etc/os-release)
                REV=$(awk -F= '/^VERSION_ID/{gsub(/"/,"");print $2}' /etc/os-release)
            fi
            ;;
    esac

    DIST=$(echo "${DIST}" | xargs)
    REV=$(echo "${REV}" | xargs)
}

check_os_info () {
    if [[ -z ${KERNEL} || -z ${DIST} || -z ${REV} ]]; then
        echo "$KERNEL, $DIST, $REV"
        echo "Not supported OS"
        exit 1
    fi
}

check_kernel () {
    MIN_NUM_ARR=(3 10 0)
    CUR_NUM_ARR=()

    CUR_STR_ARR=$(echo $KERNEL | grep -Po "[0-9]+\.[0-9]+\.[0-9]+" | tr "." " ")
    for CUR_STR_ITEM in $CUR_STR_ARR
    do
        CUR_NUM_ARR+=("$CUR_STR_ITEM")
    done

    INDEX=0

    while [[ $INDEX -lt 3 ]]; do
        if [ ${CUR_NUM_ARR[INDEX]} -lt ${MIN_NUM_ARR[INDEX]} ]; then
            echo "Not supported OS Kernel"
            exit 1
        elif [ ${CUR_NUM_ARR[INDEX]} -gt ${MIN_NUM_ARR[INDEX]} ]; then
            INDEX=3
        fi
        (( INDEX++ ))
    done
}

check_hardware () {
    if is_macos; then
        # Containers get only the CPU and memory of the Docker Desktop VM
        AVAILABLE_DISK_SPACE=$(df -m "$HOME" | tail -1 | awk '{ print $4 }')
        TOTAL_MEMORY=$(( $(docker info --format '{{.MemTotal}}') / 1000000 ))
        CPU_CORES_NUMBER=$(docker info --format '{{.NCPU}}')
    else
        AVAILABLE_DISK_SPACE=$(df -Pm / | awk 'NR == 2 { print $4 }')
        TOTAL_MEMORY=$(free --mega | awk '/^Mem:/ { print $2 }')
        CPU_CORES_NUMBER=$(nproc --all)
    fi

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
        # Disk space is the host disk, only CPU and memory are limited by Docker Desktop
        is_macos && [[ "${REQUIREMENTS_NOT_MET}" == *"of RAM"* || "${REQUIREMENTS_NOT_MET}" == *"CPU"* ]] && echo -e "CPU and memory limits can be raised in Docker Desktop: Settings > Resources\n"

        # Without a terminal there is nobody to ask
        if [ ! -t 0 ]; then
            echo "To skip this check, use the --skiphardwarecheck true parameter"
            exit 1
        fi

        read -r -p "Continue installation anyway? (y/N): " CONTINUE_CHOICE
        [[ "${CONTINUE_CHOICE,,}" =~ ^(y|yes)$ ]] || exit 1
    fi
}

check_ports () {
    RESERVED_PORTS=()
    ARRAY_PORTS=()
    USED_PORTS=""

    if ! command_exists netstat; then
        install_netstat
    fi

    if [ "${USE_AS_EXTERNAL_SERVER}" == "true" ]; then
        ARRAY_PORTS+=("$DOCS_PORT")
        RESERVED_PORTS+=(443) ARRAY_PORTS+=(443)
    fi

    if [ "${DOCS_PORT//[0-9]}" = "" ]; then
        for RESERVED_PORT in "${RESERVED_PORTS[@]}"
        do
            if [ "$RESERVED_PORT" -eq "$DOCS_PORT" ] ; then
                echo "Docs port $DOCS_PORT is reserved. Select another port"
                exit 1
            fi
        done
    else
        echo "Invalid Docs port $DOCS_PORT"
        exit 1
    fi

    for PORT in "${ARRAY_PORTS[@]}"
    do
        if is_macos; then
            # BSD netstat prints listening addresses as *.80 or 127.0.0.1.80
            CHECK_RESULT=$(netstat -an | awk '$1 ~ /^tcp/ && $6 == "LISTEN" {print $4}' | { grep "\.$PORT$" || true; })
        else
            REGEXP=":$PORT$"
            CHECK_RESULT=$(netstat -lnt | awk '{print $4}' | { grep $REGEXP || true; })
        fi

        if [[ $CHECK_RESULT != "" ]]; then
            if [[ $USED_PORTS != "" ]]; then
                USED_PORTS="$USED_PORTS, $PORT"
            else
                USED_PORTS="$PORT"
            fi
        fi
    done

    if [[ $USED_PORTS != "" ]]; then
        echo "The following TCP Ports must be available: $USED_PORTS"
        exit 1
    fi
}

check_docker_version () {
    CUR_FULL_VERSION=$(docker -v | cut -d ' ' -f3 | cut -d ',' -f1)
    CUR_VERSION=$(echo $CUR_FULL_VERSION | cut -d '-' -f1)
    CUR_EDITION=$(echo $CUR_FULL_VERSION | cut -d '-' -f2)

    if [ "${CUR_EDITION}" == "ce" ] || [ "${CUR_EDITION}" == "ee" ]; then
        return 0
    fi

    if [ "${CUR_VERSION}" != "${CUR_EDITION}" ]; then
        echo "Unspecific docker version"
        exit 1
    fi

    # --stop-timeout of docker run needs Docker 1.13
    MIN_NUM_ARR=(1 13 0)
    CUR_NUM_ARR=()

    CUR_STR_ARR=$(echo $CUR_VERSION | grep -Po "[0-9]+\.[0-9]+\.[0-9]+" | tr "." " ")

    for CUR_STR_ITEM in $CUR_STR_ARR
    do
        CUR_NUM_ARR+=("$CUR_STR_ITEM")
    done

    INDEX=0

    while [[ $INDEX -lt 3 ]]; do
        if [ ${CUR_NUM_ARR[INDEX]} -lt ${MIN_NUM_ARR[INDEX]} ]; then
            echo "The outdated Docker version has been found. Please update to the latest version."
            exit 1
        elif [ ${CUR_NUM_ARR[INDEX]} -gt ${MIN_NUM_ARR[INDEX]} ]; then
            return 0
        fi
        (( INDEX++ ))
    done
}

install_docker_using_script () {
    if ! command_exists curl ; then
        install_curl
    fi

    curl -fsSL https://get.docker.com | sh
}

install_docker () {

    if [ "${DIST}" == "Ubuntu" ] || [ "${DIST}" == "Debian" ] || [[ "${DIST}" == CentOS* ]] || [ "${DIST}" == "Fedora" ]; then

        install_docker_using_script
        systemctl start docker
        systemctl enable docker

	elif [[ "${DIST}" == Red\ Hat\ Enterprise\ Linux* ]]; then

		if [[ "${REV}" -gt "7" ]]; then
			yum remove -y docker docker-client docker-client-latest docker-common docker-latest docker-latest-logrotate docker-logrotate docker-engine podman runc > /dev/null
			yum install -y yum-utils
			yum-config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
			yum install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin
			systemctl start docker
			systemctl enable docker
		else
			echo ""
			echo "Your operating system does not allow Docker CE installation."
			echo "You can install Docker EE using the manual here - https://docs.docker.com/engine/installation/linux/rhel/"
			echo ""
			exit 1
		fi

    elif [ "${DIST}" == "SuSe" ]; then

        echo ""
        echo "Your operating system does not allow Docker CE installation."
        echo "You can install Docker EE using the manual here - https://docs.docker.com/engine/installation/linux/suse/"
        echo ""
        exit 1

    elif [ "${DIST}" == "altlinux" ]; then

        apt-get -y install docker-io
        chkconfig docker on
        service docker start
        systemctl enable docker

    elif [ "${DIST}" == "openkylin" ]; then

        apt-get -y install docker.io
        systemctl start docker
        systemctl enable docker

    else

        echo ""
        echo "Docker could not be installed automatically."
        echo "Please use this official instruction https://docs.docker.com/engine/installation/linux/other/ for its manual installation."
        echo ""
        exit 1

    fi

    if ! command_exists docker ; then
        echo "error while installing docker"
        exit 1
    fi
}

install_docker_desktop () {
    echo "Docker Desktop is not installed, installing it with Homebrew..."
    "${BREW_BIN}" install --cask docker || { echo "Failed to install Docker Desktop, see https://docs.docker.com/desktop/setup/install/mac-install/"; exit 1; }
    # The cask links the CLI into the Homebrew prefix, otherwise take it from the application
    command_exists docker || export PATH="$PATH:/Applications/Docker.app/Contents/Resources/bin"
    command_exists docker || { echo "docker was not found after the installation of Docker Desktop"; exit 1; }
}

prepare_docker_desktop () {
    local DOCKER_DESKTOP_BIN="/Applications/Docker.app/Contents/Resources/bin"

    # Docker Desktop may be installed without its CLI linked into PATH
    if ! command_exists docker && [ -x "$DOCKER_DESKTOP_BIN/docker" ]; then
        export PATH="$PATH:$DOCKER_DESKTOP_BIN"
    fi

    local START_TIMEOUT=180

    if ! command_exists docker; then
        # The uninstall must not install Docker Desktop, it has nothing to do with Docker then
        [ "${1:-}" != "--no-install" ] || return 1
        install_docker_desktop
        # A fresh Docker Desktop waits for the user to accept its license and to allow its helper
        START_TIMEOUT=600
    fi

    check_docker_version

    if ! docker info >/dev/null 2>&1; then
        echo "Starting Docker Desktop..."
        [ "${START_TIMEOUT}" -le 180 ] || echo "Accept the license agreement and allow the helper in the Docker Desktop window, waiting up to ${START_TIMEOUT} seconds."
        # By path first: right after the installation Launch Services does not know the application by name yet
        { open /Applications/Docker.app || open -a Docker; } || { echo "Failed to start Docker Desktop"; exit 1; }
        timeout "${START_TIMEOUT}" bash -c 'until docker info >/dev/null 2>&1; do sleep 3; done' || { echo "Docker Desktop did not start within ${START_TIMEOUT} seconds"; exit 1; }
    fi
}

docker_login () {
    # Keep the password out of the xtrace output
    local XTRACE_STATE=""
    [[ $- == *x* ]] && XTRACE_STATE="on"
    set +x
    if [[ -n ${USERNAME} && -n ${PASSWORD}  ]]; then
        echo "$PASSWORD" | docker login ${REGISTRY_URL} --username ${USERNAME} --password-stdin || { echo "Docker authentication failed"; exit 1; }
    fi
    if [ -n "${XTRACE_STATE}" ]; then set -x; fi
}

make_directories () {
    mkdir -p "$BASE_DIR/DocumentServer/data/certs" "$BASE_DIR/DocumentServer/logs" "$BASE_DIR/DocumentServer/fonts" "$BASE_DIR/DocumentServer/forgotten" "$BASE_DIR/DocumentServer/letsencrypt" || { echo "Failed to create directories in $BASE_DIR"; exit 1; }
}

# Prints a quoted curl config line, so a credential reaches curl on stdin instead of its command line
curl_config_line () {
    local VALUE="${2//\\/\\\\}"
    printf '%s = "%s"\n' "$1" "${VALUE//\"/\\\"}"
}

get_tag_from_registry() {
    # Keep the credentials and the registry token out of the xtrace output
    local XTRACE_STATE=""
    [[ $- == *x* ]] && XTRACE_STATE="on"
    set +x

    if [[ -n ${REGISTRY_URL} ]]; then
        if [[ -n ${USERNAME} && -n ${PASSWORD} ]]; then
            CREDENTIALS=$(echo -n "$USERNAME:$PASSWORD" | base64)
        elif [[ -f "$HOME/.docker/config.json" ]]; then
            CREDENTIALS=$(jq -r --arg registry "${REGISTRY_URL}" '.auths | to_entries[] | select(.key | contains($registry)).value.auth // empty' "$HOME/.docker/config.json")
        fi
        AUTH_HEADER=${CREDENTIALS:+Authorization: Basic $CREDENTIALS}
        REGISTRY_TAGS_URL="${REGISTRY_URL%/}/v2/${IMAGE}/tags/list"
        JQ_FILTER='.tags[]?'
    else
        TOKEN=$({ [[ -z ${USERNAME} || -z ${PASSWORD} ]] || curl_config_line user "${USERNAME}:${PASSWORD}"; } \
            | curl -fs -K - "https://auth.docker.io/token?service=registry.docker.io&scope=repository:${IMAGE}:pull" | jq -r .token)
        AUTH_HEADER="Authorization: Bearer $TOKEN"
        REGISTRY_TAGS_URL="https://registry-1.docker.io/v2/${IMAGE}/tags/list"
        JQ_FILTER='.tags | map(select( test("^99\\.") | not )) | .[]'
    fi

    mapfile -t TAGS_RESP < <({ [ -z "$AUTH_HEADER" ] || curl_config_line header "$AUTH_HEADER"; } | curl -s -K - "$REGISTRY_TAGS_URL" | jq -r "$JQ_FILTER")

    if [ -n "${XTRACE_STATE}" ]; then set -x; fi
}

get_available_version() {
    local IMAGE="$1"
    if [[ -z "$1" ]]; then
        echo "image name is empty"
        exit 1
    fi

    # The caller installs the tools: an exit inside the command substitution that calls this would be swallowed
    command_exists curl && command_exists jq || { echo "curl and jq are required" >&2; return 1; }

    get_tag_from_registry "$IMAGE"

    VERSION_REGEX='^[0-9]+(\.[0-9]+){2,3}$'
    echo $(printf "%s\n" "${TAGS_RESP[@]}" | grep -E "$VERSION_REGEX" | sort -V | tail -n 1)

}

get_current_image_name () {
    if [[ -z "$1" ]]; then
        echo "container name is empty"
        exit 1
    fi

    # Only the last colon starts the tag, a registry may have a port
    docker inspect --format='{{.Config.Image}}' "$1" | sed -E 's/:[^:/]+$//'
}

get_current_image_version () {
    if [[ -z "$1" ]]; then
        echo "container name is empty"
        exit 1
    fi

    docker inspect --format='{{.Config.Image}}' "$1" | sed -nE 's/^.+:([^:/]+)$/\1/p'
}

# It compares only the first volume; the repaired check comes with the split of this file
# shellcheck disable=SC2068,SC2128,SC2206,SC2207
check_bindings () {
    if [[ -z "$1" ]]; then
        echo "container id is empty"
        exit 1
    fi

    binds=$(docker inspect --format='{{range $p,$conf:=.HostConfig.Binds}}{{$conf}};{{end}}' $1)
    volumes=$(docker inspect --format='{{range $p,$conf:=.Config.Volumes}}{{$p}};{{end}}' $1)
    arrBinds=$(echo $binds | tr ";" "\n")
    arrVolumes=$(echo $volumes | tr ";" "\n")
    bindsCorrect=1

    if [[ -n "$2" ]]; then
        exceptions=$(echo $2 | tr "," "\n")
        for ex in ${exceptions[@]}
        do
            arrVolumes=(${arrVolumes[@]/$ex})
        done
    fi

    for volume in $arrVolumes
    do
        bindExist=0
        for bind in $arrBinds
        do
            bind=($(echo $bind | tr ":" " "))
            if [ "${bind[1]}" == "${volume}" ]; then
                bindExist=1
            fi
        done
        if [ "$bindExist" == "0" ]; then
            bindsCorrect=0
            echo "${volume} not binded"
        fi
    done

    if [ "$bindsCorrect" == "0" ]; then
        exit 1
    fi
}

install_document_server () {
    DOCUMENT_SERVER_ID=$(get_container_id "$DOCUMENT_CONTAINER_NAME")

    RUN_DOCUMENT_SERVER="true"

    if [[ -n ${DOCUMENT_SERVER_ID} ]]; then
        if [ "$UPDATE" == "true" ]; then
            CURRENT_IMAGE_NAME=$(get_current_image_name "$DOCUMENT_CONTAINER_NAME")
            CURRENT_IMAGE_VERSION=$(get_current_image_version "$DOCUMENT_CONTAINER_NAME")
            CURRENT_IMAGE_ID=$(docker inspect --format='{{.Image}}' "$DOCUMENT_SERVER_ID") || exit 1
            TARGET_IMAGE_ID=$(docker inspect --type=image --format='{{.Id}}' "$DOCUMENT_IMAGE_NAME:$DOCUMENT_VERSION") || exit 1

            if [ "$CURRENT_IMAGE_NAME" != "$DOCUMENT_IMAGE_NAME" ] || [ "$CURRENT_IMAGE_VERSION" != "$DOCUMENT_VERSION" ] ||
               [ "$CURRENT_IMAGE_ID" != "$TARGET_IMAGE_ID" ] || [ "$SKIP_VERSION_CHECK" == "true" ]; then
                PARAMETER_VALUE=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "LETS_ENCRYPT_DOMAIN")
                if [[ -n ${PARAMETER_VALUE} ]]; then
                    LETS_ENCRYPT_DOMAIN="${LETS_ENCRYPT_DOMAIN:-$PARAMETER_VALUE}"
                fi

                PARAMETER_VALUE=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "LETS_ENCRYPT_MAIL")
                if [[ -n ${PARAMETER_VALUE} ]]; then
                    LETS_ENCRYPT_MAIL="${LETS_ENCRYPT_MAIL:-$PARAMETER_VALUE}"
                fi

                PARAMETER_VALUE=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "WOPI_ENABLED")
                if [[ -n ${PARAMETER_VALUE} ]]; then
                    WOPI_ENABLED="${WOPI_ENABLED:-$PARAMETER_VALUE}"
                fi

                # Community does not use PostgreSQL, RabbitMQ and Redis since 10.0, but older images still declare their volumes; earlier versions of this script did not mount /etc/letsencrypt, a new certificate is requested then
                _embedded_bindings=",/var/lib/postgresql,/var/lib/rabbitmq,/var/lib/redis"
                check_bindings $DOCUMENT_SERVER_ID "/etc/$PRODUCT,/etc/letsencrypt,/var/lib/$PRODUCT,/usr/share/fonts/truetype/custom${_embedded_bindings}";
                if docker exec ${DOCUMENT_CONTAINER_NAME} test -x /usr/bin/documentserver-prepare4shutdown; then
                    docker exec ${DOCUMENT_CONTAINER_NAME} /usr/bin/documentserver-prepare4shutdown
                else
                    docker exec ${DOCUMENT_CONTAINER_NAME} bash /usr/bin/documentserver-prepare4shutdown.sh
                fi
                remove_container ${DOCUMENT_CONTAINER_NAME}
            else
                RUN_DOCUMENT_SERVER="false"
                echo "The latest version of ONLYOFFICE DOCUMENT SERVER is already installed."
                install_license "$CURRENT_IMAGE_ID" || exit 1
                docker start ${DOCUMENT_SERVER_ID} || { echo "Failed to start ONLYOFFICE DOCUMENT SERVER" >&2; exit 1; }
            fi
        else
            RUN_DOCUMENT_SERVER="false"
            echo "ONLYOFFICE DOCUMENT SERVER is already installed."
            install_license "$(docker inspect --format='{{.Image}}' "$DOCUMENT_SERVER_ID")" || exit 1
            docker start ${DOCUMENT_SERVER_ID} || { echo "Failed to start ONLYOFFICE DOCUMENT SERVER" >&2; exit 1; }
        fi
    fi

    if [ "$RUN_DOCUMENT_SERVER" == "true" ]; then
        args=()
        args+=(--name "$DOCUMENT_CONTAINER_NAME")
        # On a stop the container saves the open documents first; Docker kills it after 10 s by default
        args+=(--stop-timeout 60)

        if [ "${USE_AS_EXTERNAL_SERVER}" == "true" ]; then
            args+=(-p "$DOCS_PORT:80")
            args+=(-p 443:443)
        fi

        args+=(-e "JWT_ENABLED=$JWT_ENABLED")
        args+=(-e "JWT_HEADER=$JWT_HEADER")
        # The secret reaches docker through a private env file, so it does not show up in the process list
        local SECRET_ENV_FILE="" XTRACE_STATE=""
        [[ $- == *x* ]] && XTRACE_STATE="on"
        set +x
        if [[ -n ${JWT_SECRET} ]]; then
            SECRET_ENV_FILE=$(umask 077; mktemp) || { echo "Failed to create a temporary file"; exit 1; }
            printf 'JWT_SECRET=%s\n' "$JWT_SECRET" > "$SECRET_ENV_FILE"
            args+=(--env-file "$SECRET_ENV_FILE")
        fi
        if [ -n "${XTRACE_STATE}" ]; then set -x; fi

        if [[ -n ${LETS_ENCRYPT_DOMAIN} ]]; then
            args+=(-e "LETS_ENCRYPT_DOMAIN=$LETS_ENCRYPT_DOMAIN")
        fi

        if [[ -n ${LETS_ENCRYPT_MAIL} ]]; then
            args+=(-e "LETS_ENCRYPT_MAIL=$LETS_ENCRYPT_MAIL")
        fi

        if [[ -n ${WOPI_ENABLED} ]]; then
            args+=(-e "WOPI_ENABLED=$WOPI_ENABLED")
        fi

        args+=(-v "$BASE_DIR/DocumentServer/data:/var/www/$PRODUCT/Data")
        args+=(-v "$BASE_DIR/DocumentServer/logs:/var/log/$PRODUCT")
        args+=(-v "$BASE_DIR/DocumentServer/fonts:/usr/share/fonts/truetype/custom")
        args+=(-v "$BASE_DIR/DocumentServer/forgotten:/var/lib/$PRODUCT/documentserver/App_Data/cache/files/forgotten")
        # Keeps the issued certificate; nginx is not reloaded after the renewal of one from Docs before 10.0, so that one must not outlive its container
        if [ "$(printf '%s\n' 10 "$DOCUMENT_VERSION" | sort -V | head -n 1)" = "10" ]; then
            args+=(-v "$BASE_DIR/DocumentServer/letsencrypt:/etc/letsencrypt")
        fi

        if [ "$INSTALLATION_TYPE" != "COMMUNITY" ] && is_macos; then
            # PostgreSQL and RabbitMQ need real file ownership, which Docker Desktop bind mounts do not provide
            args+=(-v "${PRODUCT}_docs_db:/var/lib/postgresql")
            args+=(-v "${PRODUCT}_docs_rabbitmq:/var/lib/rabbitmq")
            args+=(-v "${PRODUCT}_docs_redis:/var/lib/redis")
        elif [ "$INSTALLATION_TYPE" != "COMMUNITY" ]; then
            args+=(-v "$BASE_DIR/DocumentServer/db:/var/lib/postgresql")
            args+=(-v "$BASE_DIR/DocumentServer/rabbitmq:/var/lib/rabbitmq")
            args+=(-v "$BASE_DIR/DocumentServer/redis:/var/lib/redis")
        fi

        args+=("$DOCUMENT_IMAGE_NAME:$DOCUMENT_VERSION")

        local RUN_STATUS=0
        install_license "$DOCUMENT_IMAGE_NAME:$DOCUMENT_VERSION" && docker run --net ${NETWORK} -i -t -d --restart=always "${args[@]}" || RUN_STATUS=$?
        [ -z "$SECRET_ENV_FILE" ] || rm -f "$SECRET_ENV_FILE"
        if [ "$RUN_STATUS" -ne 0 ]; then
            # The next run takes a created container for an installed one; one that replaced another (DOCUMENT_SERVER_ID still holds the old ID) stays, as it holds the only copy of the JWT secret
            [ -n "$DOCUMENT_SERVER_ID" ] || docker rm -f "$DOCUMENT_CONTAINER_NAME" >/dev/null 2>&1
            echo "Failed to start ONLYOFFICE DOCUMENT SERVER" >&2
            exit 1
        fi

        DOCUMENT_SERVER_ID=$(get_container_id "$DOCUMENT_CONTAINER_NAME")

        if [[ -z ${DOCUMENT_SERVER_ID} ]]; then
            echo "ONLYOFFICE DOCUMENT SERVER not installed."
            exit 1
        fi
    fi
}

get_container_id () {
    CONTAINER_NAME=$1

    if [[ -z ${CONTAINER_NAME} ]]; then
        echo "Empty container name"
        exit 1
    fi

    CONTAINER_ID=""

    CONTAINER_EXIST=$(docker ps -aqf "name=$CONTAINER_NAME")

    if [[ -n ${CONTAINER_EXIST} ]]; then
        CONTAINER_ID=$(docker inspect --format='{{.Id}}' ${CONTAINER_NAME})
    fi

    echo "$CONTAINER_ID"
}

get_random_str () {
    LENGTH=$1

    if [[ -z ${LENGTH} ]]; then
        LENGTH=12
    fi

    VALUE=""
    # Filter finite chunks: cutting the endless stream with head makes tr fail with a broken pipe
    while [ "${#VALUE}" -lt "$LENGTH" ]; do
        VALUE+=$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc A-Za-z0-9)
    done
    echo "${VALUE:0:LENGTH}"
}

set_jwt_secret () {
    # Keep the secret out of the xtrace output
    local XTRACE_STATE=""
    [[ $- == *x* ]] && XTRACE_STATE="on"
    set +x
    CURRENT_JWT_SECRET=""

    if [[ -z ${JWT_SECRET} ]]; then
        CURRENT_JWT_SECRET=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "JWT_SECRET")

        if [[ -n ${CURRENT_JWT_SECRET} ]]; then
            JWT_SECRET="$CURRENT_JWT_SECRET"
        fi
    fi

    # Images since 10.0.3 keep the secret they generated in the Data volume, so an update reuses it even without the old container
    local SAVED_JWT_SECRET_FILE="$BASE_DIR/DocumentServer/data/.private/jwt_secret"
    if [[ -z ${JWT_SECRET} ]] && [ -s "$SAVED_JWT_SECRET_FILE" ]; then
        JWT_SECRET=$(cat "$SAVED_JWT_SECRET_FILE")
    fi

    # A secret is generated only when none exists yet, an update without one would otherwise start with JWT disabled
    if [[ -z ${JWT_SECRET} ]] && [ "$JWT_ENABLED" = "true" ]; then
        JWT_SECRET=$(get_random_str 32)
        if [ "$UPDATE" = "true" ]; then
            JWT_MESSAGE='No JWT secret of the previous installation was found, a new random secret is generated: set it in the applications that use ONLYOFFICE Docs. Run the command "docker exec $(sudo docker ps -q) sudo documentserver-jwt-status" to get information about JWT.'
        else
            JWT_MESSAGE='JWT is enabled by default. A random secret is generated automatically. Run the command "docker exec $(sudo docker ps -q) sudo documentserver-jwt-status" to get information about JWT.'
        fi
    fi
    if [ -n "${XTRACE_STATE}" ]; then set -x; fi
}

set_jwt_enabled () {
    CURRENT_JWT_ENABLED=""

    if [[ -z ${JWT_ENABLED} ]]; then
        CURRENT_JWT_ENABLED=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "JWT_ENABLED")

        if [[ -n ${CURRENT_JWT_ENABLED} ]]; then
            JWT_ENABLED="$CURRENT_JWT_ENABLED"
        fi
    fi

    if [[ -z ${JWT_ENABLED} ]]; then
        JWT_ENABLED="true"
    fi
}

set_jwt_header () {
    CURRENT_JWT_HEADER=""

    if [[ -z ${JWT_HEADER} ]]; then
        CURRENT_JWT_HEADER=$(get_container_env_parameter "$DOCUMENT_CONTAINER_NAME" "JWT_HEADER")

        if [[ -n ${CURRENT_JWT_HEADER} ]]; then
            JWT_HEADER="$CURRENT_JWT_HEADER"
        fi
    fi

    if [[ -z ${JWT_HEADER} ]]; then
        JWT_HEADER="AuthorizationJwt"
    fi
}

get_container_env_parameter () {
    CONTAINER_NAME=$1
    PARAMETER_NAME=$2
    VALUE=""

    if [[ -z ${CONTAINER_NAME} ]]; then
        echo "Empty container name"
        exit 1
    fi

    if [[ -z ${PARAMETER_NAME} ]]; then
        echo "Empty parameter name"
        exit 1
    fi

    if command_exists docker ; then
        CONTAINER_EXIST=$(docker ps -aqf "name=$CONTAINER_NAME")

        if [[ -n ${CONTAINER_EXIST} ]]; then
            VALUE=$(docker inspect --format='{{range .Config.Env}}{{println .}}{{end}}' ${CONTAINER_NAME} | sed -n "s/^${PARAMETER_NAME}=//p")
        fi
    fi

    printf '%s\n' "$VALUE"
}

remove_container () {
    CONTAINER_NAME=$1

    if [[ -z ${CONTAINER_NAME} ]]; then
        echo "Empty container name"
        exit 1
    fi

    echo "stop container:"
    docker stop ${CONTAINER_NAME}
    echo "remove container:"
    docker rm -f ${CONTAINER_NAME}

    sleep 10 #Hack for SuSe: exception "Error response from daemon: devmapper: Unknown device xxx"

    echo "check removed container: $CONTAINER_NAME"
    CONTAINER_ID=$(get_container_id "$CONTAINER_NAME")

    if [[ -n ${CONTAINER_ID} ]]; then
        echo "try again remove ${CONTAINER_NAME}"
        remove_container ${CONTAINER_NAME}
    fi
}

uninstall () {
    root_checking
    read -r -p "Are you sure you want to uninstall ONLYOFFICE Docs? [y/N]: " DEP_CHOICE
    DEP_CHOICE=${DEP_CHOICE,,}
    [[ "$DEP_CHOICE" =~ ^(y|yes)$ ]] || { echo "Uninstall canceled."; exit 0; }
    local DOCKER_AVAILABLE=true
    # Without Docker Desktop on macOS there is no container, only the local files are left to remove
    if is_macos && ! prepare_docker_desktop --no-install; then
        DOCKER_AVAILABLE=false
        echo "Docker is not installed, only the local files in ${BASE_DIR} are removed."
    fi
    if [ "${DOCKER_AVAILABLE}" = true ]; then
        [ -n "$(get_container_id "$DOCUMENT_CONTAINER_NAME")" ] && remove_container "$DOCUMENT_CONTAINER_NAME"
        docker network rm "$NETWORK" >/dev/null 2>&1 || echo "Failed to uninstall network ${NETWORK}."
    fi
    rm -rf "$BASE_DIR/DocumentServer"
    is_macos && [ "${DOCKER_AVAILABLE}" = true ] && docker volume rm "${PRODUCT}_docs_db" "${PRODUCT}_docs_rabbitmq" "${PRODUCT}_docs_redis" >/dev/null 2>&1
    echo -e "\nUninstallation of ONLYOFFICE Docs \e[32mcompleted.\e[0m\n"
}

# Loads an image archive and prints the name and the version of one image in it. $2 is a part of the expected name, $3 the required tag
load_image_archive () {
    local LOAD_OUTPUT IMAGE
    LOAD_OUTPUT=$(docker load -i "$1") || { echo "Failed to load the image archive $1" >&2; exit 1; }
    echo "$LOAD_OUTPUT" >&2
    # The best image is sorted last: the expected name first of all, then the newest release
    IMAGE=$(sed -n 's/^Loaded image: //p' <<< "$LOAD_OUTPUT" | awk -F: -v name="$2" -v required="${3:-}" '
        required == "" || $NF == required {
            version = ($NF ~ /^[0-9]+([.][0-9]+)+$/) ? $NF : 0
            release = version != 0 && $NF !~ /^99[.]/
            named = index($0, name) > 0
            print named, release, version, $0
        }' | sort -k1,1n -k2,2n -k3,3V | tail -n 1 | cut -d ' ' -f 4)
    [ -n "$IMAGE" ] || { echo "The image archive $1 holds no image with the tag ${3:-<any>}" >&2; exit 1; }
    echo "${IMAGE%:*} ${IMAGE##*:}"
}

pull_document_server () {
    if file_exists "${DOCUMENT_IMAGE_NAME}"; then
        LOADED_IMAGE=$(load_image_archive "$DOCUMENT_IMAGE_NAME" documentserver "$DOCUMENT_VERSION") || exit 1
        read -r DOCUMENT_IMAGE_NAME DOCUMENT_VERSION <<< "$LOADED_IMAGE"
        # The edition decides which data volumes are mounted, so it follows the loaded image
        case "$DOCUMENT_IMAGE_NAME" in
            *-ee ) INSTALLATION_TYPE="ENTERPRISE" ;;
            *-de ) INSTALLATION_TYPE="DEVELOPER" ;;
        esac
    else
        if [[ -z ${DOCUMENT_VERSION} ]]; then
            # Install the tools here: an exit inside the command substitution below would be swallowed
            command_exists curl || (install_curl >/dev/null 2>&1) || { echo "Failed to install curl" >&2; exit 1; }
            command_exists jq || (install_jq >/dev/null 2>&1) || { echo "Failed to install jq" >&2; exit 1; }
            DOCUMENT_VERSION=$(get_available_version "$DOCUMENT_IMAGE_NAME") || exit 1
        fi

        pull_image ${DOCUMENT_IMAGE_NAME} ${DOCUMENT_VERSION}
    fi
}

pull_image () {
    IMAGE_NAME=$1
    IMAGE_VERSION=$2

    if [[ -z ${IMAGE_NAME} || -z ${IMAGE_VERSION} ]]; then
        echo "Docker pull argument exception: repository=$IMAGE_NAME, tag=$IMAGE_VERSION"
        exit 1
    fi

    if [ "$UPDATE" != "true" ] &&
       docker images --format "{{.Repository}}:{{.Tag}}" | grep -qx "${IMAGE_NAME}:${IMAGE_VERSION}"; then
        return 0
    fi
    COUNT=1

    while [[ $COUNT -le 3 ]]; do
        docker pull ${IMAGE_NAME}:${IMAGE_VERSION} && return 0
        (( COUNT++ ))
    done

    echo "Failed to pull Docker image $IMAGE_NAME:$IMAGE_VERSION"
    exit 1
}

# Copies the license given with --licensepath and lets only the ds user of the image that runs read it
install_license () {
    local LICENSE_FILE="$BASE_DIR/DocumentServer/data/license.lic" DS_PASSWD_ENTRY DS_USER_NAME DS_USER_PASSWORD DS_UID DS_GID DS_USER_REST
    if [ -n "${DS_LICENSE_PATH:-}" ]; then
        install -m 600 "$DS_LICENSE_PATH" "$LICENSE_FILE" || return 1
    fi
    [ -f "$LICENSE_FILE" ] || return 0
    # The macOS home directory is private already and Docker Desktop does not keep the file owners
    if is_macos; then
        chmod 644 "$LICENSE_FILE"
        return
    fi
    # The uid of ds differs between images, so the owner is set again for the image that runs
    DS_PASSWD_ENTRY=$(docker run --rm --network none --entrypoint getent "$1" passwd ds 2>/dev/null)
    IFS=: read -r DS_USER_NAME DS_USER_PASSWORD DS_UID DS_GID DS_USER_REST <<< "$DS_PASSWD_ENTRY"
    if [[ "$DS_UID" =~ ^[0-9]+$ && "$DS_GID" =~ ^[0-9]+$ ]]; then
        chown "$DS_UID:$DS_GID" "$LICENSE_FILE" && chmod 640 "$LICENSE_FILE"
    else
        echo "Warning: the ds user of the image was not found, the license file stays readable by all users" >&2
        chmod 644 "$LICENSE_FILE"
    fi
}

create_network () {
    docker network inspect "${NETWORK}" &>/dev/null || docker network create --driver bridge "${NETWORK}" >/dev/null
}

set_installation_type_data () {
    if [ -n "$DOCUMENT_IMAGE_NAME" ]; then
        return
    fi

    if [ "$INSTALLATION_TYPE" == "COMMUNITY" ]; then
        DOCUMENT_IMAGE_NAME="onlyoffice/documentserver"
    elif [ "$INSTALLATION_TYPE" == "ENTERPRISE" ]; then
        DOCUMENT_IMAGE_NAME="onlyoffice/documentserver-ee"
    elif [ "$INSTALLATION_TYPE" == "DEVELOPER" ]; then
        DOCUMENT_IMAGE_NAME="onlyoffice/documentserver-de"
    fi
}

start_installation () {
    root_checking

    # Suppress interactive apt/needrestart prompts during automated installs (Debian/Ubuntu only; no effect on RedHat/Amazon Linux)
    export DEBIAN_FRONTEND=noninteractive
    export NEEDRESTART_MODE=a

    set_installation_type_data

    set_jwt_enabled
    set_jwt_header
    set_jwt_secret

    get_os_info

    check_os_info

    if is_macos; then
        # The hardware check reads the Docker Desktop VM limits, so Docker must be running first
        prepare_docker_desktop
    else
        check_kernel
    fi

    if [ "$SKIP_HARDWARE_CHECK" != "true" ]; then
        check_hardware
    fi

    if [ "$UPDATE" != "true" ]; then
        check_ports
    fi

    if ! is_macos; then
        if command_exists docker ; then
            check_docker_version
            service docker start
        else
            install_docker
        fi
    fi

    docker_login

    make_directories

    create_network

    if [ "$INSTALL_DOCUMENT_SERVER" == "true" ]; then
        pull_document_server
        install_document_server
    elif [ "$INSTALL_DOCUMENT_SERVER" == "pull" ]; then
        pull_document_server
    fi

    [ -n "$JWT_MESSAGE" ] && [ -n "$DOCUMENT_SERVER_ID" ] && JWT_MESSAGE=$(echo "$JWT_MESSAGE" | sed 's/$(sudo docker ps -q)/'"${DOCUMENT_SERVER_ID::12}"'/') && echo -e "\n$JWT_MESSAGE"
    echo ""
    echo "Thank you for installing ONLYOFFICE Docs."
    echo "In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"
    echo ""

    exit 0;
}

[[ $UNINSTALL != true ]] && start_installation || uninstall

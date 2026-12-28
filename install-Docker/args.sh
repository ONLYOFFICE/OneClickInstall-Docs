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

# Default settings and command line parameters of install.sh

PRODUCT="onlyoffice"
BASE_DIR="/app/${PRODUCT}"
# The root volume is read-only on macOS and Docker Desktop shares /Users by default
! is_macos || BASE_DIR="${HOME}/${PRODUCT}"
DATA_DIR="${BASE_DIR}/DocumentServer"
NETWORK="${PRODUCT}"

DOCUMENT_CONTAINER_NAME="onlyoffice-document-server"
DOCUMENT_IMAGE_NAME=""
DOCUMENT_VERSION=""
# Stays empty without the parameter: an update then keeps the published ports of the installed container
DOCS_PORT=""
HTTPS_PORT=443
DS_LICENSE_PATH="${DS_LICENSE_PATH:-}"
LETS_ENCRYPT_DOMAIN=""
LETS_ENCRYPT_MAIL=""
WOPI_ENABLED=""
JWT_ENABLED=""
JWT_HEADER=""

INSTALLATION_TYPE="ENTERPRISE"
INSTALL_DOCUMENT_SERVER="true"
USE_AS_EXTERNAL_SERVER=""
UPDATE="false"
UNINSTALL="false"
SKIP_HARDWARE_CHECK="false"
SKIP_VERSION_CHECK="false"
# Without a value the installer asks in a terminal
UPDATE_DOCKER=""
HELP_TARGET="install.sh"

REGISTRY_URL=""
USERNAME=""
# docs-install.sh passes the secrets in the environment, a command line parameter still wins
pause_xtrace
PASSWORD="${OCI_REGISTRY_PASSWORD:-}"
JWT_SECRET="${OCI_JWT_SECRET:-}"
resume_xtrace
unset OCI_REGISTRY_PASSWORD OCI_JWT_SECRET

# The caller keeps the values out of the xtrace output
parse_arguments() {
    local PARAMETER VARIABLE
    while [ "$1" != "" ]; do
        PARAMETER="$1"
        case "${PARAMETER}" in
            -di | --documentimage ) VARIABLE="DOCUMENT_IMAGE_NAME" ;;
            -dv | --documentversion ) VARIABLE="DOCUMENT_VERSION" ;;
            -dp | --docsport ) VARIABLE="DOCS_PORT" ;;
            -u | --update ) VARIABLE="UPDATE" ;;
            -uni | --uninstall ) VARIABLE="UNINSTALL" ;;
            -reg | --registry ) VARIABLE="REGISTRY_URL" ;;
            -un | --username ) VARIABLE="USERNAME" ;;
            -p | --password ) VARIABLE="PASSWORD" ;;
            -es | --externalserver | --useasexternalserver ) VARIABLE="USE_AS_EXTERNAL_SERVER" ;;
            -it | --installationtype | --installation_type ) VARIABLE="INSTALLATION_TYPE" ;;
            -ids | --installdocs | --installdocumentserver ) VARIABLE="INSTALL_DOCUMENT_SERVER" ;;
            -je | --jwtenabled ) VARIABLE="JWT_ENABLED" ;;
            -jh | --jwtheader ) VARIABLE="JWT_HEADER" ;;
            -js | --jwtsecret ) VARIABLE="JWT_SECRET" ;;
            -we | --wopienabled ) VARIABLE="WOPI_ENABLED" ;;
            -led | --letsencryptdomain ) VARIABLE="LETS_ENCRYPT_DOMAIN" ;;
            -lem | --letsencryptmail ) VARIABLE="LETS_ENCRYPT_MAIL" ;;
            --licensepath ) VARIABLE="DS_LICENSE_PATH" ;;
            -skiphc | --skiphardwarecheck ) VARIABLE="SKIP_HARDWARE_CHECK" ;;
            -skipvc | --skipversioncheck ) VARIABLE="SKIP_VERSION_CHECK" ;;
            -ud | --updatedocker ) VARIABLE="UPDATE_DOCKER" ;;
            -ht | --helptarget ) VARIABLE="HELP_TARGET" ;;
            # install.sh has read these two already, to load the parts
            -ls | --localscripts ) VARIABLE="LOCAL_SCRIPTS" ;;
            -gb | --gitbranch ) VARIABLE="GIT_BRANCH" ;;
            -h | "-?" | --help ) print_help; exit 0 ;;
            * ) die "Unknown parameter ${PARAMETER%%=*}" ;;
        esac
        require_value "${PARAMETER}" "$2"
        printf -v "${VARIABLE}" '%s' "$2"
        shift 2
    done
    INSTALLATION_TYPE="${INSTALLATION_TYPE^^}"
}

validate_arguments() {
    validate_choice --installationtype "${INSTALLATION_TYPE}" COMMUNITY ENTERPRISE DEVELOPER
    validate_choice --installdocs "${INSTALL_DOCUMENT_SERVER}" true false pull
    validate_bool --update "${UPDATE}"
    validate_bool --uninstall "${UNINSTALL}"
    validate_bool --skiphardwarecheck "${SKIP_HARDWARE_CHECK}"
    validate_bool --skipversioncheck "${SKIP_VERSION_CHECK}"
    validate_bool --localscripts "${LOCAL_SCRIPTS}"
    [ -z "${UPDATE_DOCKER}" ] || validate_bool --updatedocker "${UPDATE_DOCKER}"
    # Without these an update keeps the settings of the installed container
    if [ -n "${DOCS_PORT}" ]; then
        [[ "${DOCS_PORT}" =~ ^(0|[1-9][0-9]{0,4})$ ]] && [ "${DOCS_PORT}" -le 65535 ] || die "Invalid Docs port ${DOCS_PORT}"
        [ "${DOCS_PORT}" -ne "${HTTPS_PORT}" ] || die "Docs port ${DOCS_PORT} is reserved. Select another port"
    fi
    [ -z "${USE_AS_EXTERNAL_SERVER}" ] || validate_bool --externalserver "${USE_AS_EXTERNAL_SERVER}"
    [ -z "${JWT_ENABLED}" ] || validate_bool --jwtenabled "${JWT_ENABLED}"
    [ -z "${WOPI_ENABLED}" ] || validate_bool --wopienabled "${WOPI_ENABLED}"
    [ -z "${DS_LICENSE_PATH}" ] || [ -f "${DS_LICENSE_PATH}" ] || die "license file not found: ${DS_LICENSE_PATH}"
}

print_help() {
    local LOGGING_HELP=""
    # Only docs-install.sh parses --logging, so install.sh run directly does not offer it
    [ "${HELP_TARGET}" = "install.sh" ] || LOGGING_HELP=$'\n--logging                <true|false>       Keep a compacted log if the installation fails (default: true)'
    cat <<HELP

  Usage: bash ${HELP_TARGET} [PARAMETER] [[PARAMETER], ...]

DOCKER REGISTRY AUTH:
--registry               <URL>              Docker registry URL (e.g., https://myregistry.com:5000)
--username               <USERNAME>         Docker registry login
--password               <PASSWORD>         Docker registry password

INSTALLATION MODE:
--installationtype       <EDITION>          Installation type: COMMUNITY | ENTERPRISE | DEVELOPER
--update                 <true|false>       Update existing components
--uninstall              <true|false>       Uninstall ONLYOFFICE Docs
--localscripts           <true|false>       Use local scripts
--gitbranch              <BRANCH>           Download scripts from the given git branch (ignored with --localscripts true)${LOGGING_HELP}

DOCUMENT SERVER OPTIONS:
--documentimage          <name|path>        Document image name or .tar.gz file path
--documentversion        <VERSION_TAG>      Document version tag
--installdocs            <true|false|pull>  Install or update Document Server
--docsport               <PORT>             Port for ONLYOFFICE Docs (default: 80, an update keeps the current one)
--licensepath            <FILE>             Enterprise or Developer license file
--externalserver         <true|false>       Expose Docs externally (default: true, an update keeps the current setting)
--wopienabled            <true|false>       Enable WOPI protocol

JWT AUTHENTICATION:
--jwtenabled             <true|false>       Enable JWT validation
--jwtheader              <HEADER_NAME>      HTTP header for JWT (default: AuthorizationJwt)
--jwtsecret              <JWT_SECRET>       Secret key to validate JWT

ADVANCED OPTIONS:
--skiphardwarecheck      <true|false>       Skip hardware check
--skipversioncheck       <true|false>       Skip version check during update
--updatedocker           <true|false>       Update Docker when the image needs a newer one, this restarts all containers of the host (default: ask in a terminal)
--letsencryptdomain      <DOMAIN>           Domain for Let's Encrypt certificate (e.g., docs.example.com)
--letsencryptmail        <EMAIL>            Admin email for Let's Encrypt (e.g., admin@example.com)

EXAMPLES:
  # 1. Quick install on non-default port 8080 (default is 80)
  sudo bash ${HELP_TARGET} --docsport 8080

  # 2. Update and skipping hardware checks
  sudo bash ${HELP_TARGET} --update true --skiphardwarecheck true

  # 3. Install from private registry
  sudo bash ${HELP_TARGET} --registry https://reg.example.com:5000 --username USER --password PASS

  # 4. Install specific Document Server image & version
  sudo bash ${HELP_TARGET} --documentimage onlyoffice/documentserver --documentversion 8.3.3

  # 5. Enable JWT with custom header/secret
  sudo bash ${HELP_TARGET} --jwtenabled true --jwtheader "AuthorizationJwt" --jwtsecret "SecretString"

  # 6. Pull images only
  sudo bash ${HELP_TARGET} --installdocs pull --documentimage onlyoffice/documentserver --documentversion 8.0.0

  # 7. Install with free HTTPS via Let's Encrypt
  sudo bash ${HELP_TARGET} --letsencryptdomain docs.example.com --letsencryptmail admin@example.com

HELP
}

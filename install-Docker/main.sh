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

# The Docker installation of ONLYOFFICE Docs. install.sh loads this file and calls main with its arguments; images of cloud marketplaces keep an install.sh of an earlier release, so it must go on working with the current parts

main() {
    local PART
    for PART in common/lib.sh common/docker.sh common/containers.sh \
        install-Docker/args.sh install-Docker/registry.sh install-Docker/document-server.sh; do
        load_part "${PART}"
    done

    parse_arguments "$@"
    [ -z "${XTRACE_STATE}" ] || set -x
    validate_arguments

    if [ "${UNINSTALL}" = "true" ]; then
        uninstall
    else
        start_installation
    fi
}

check_ports() {
    [[ "${DOCS_PORT}" =~ ^[0-9]+$ ]] || die "Invalid Docs port ${DOCS_PORT}"
    [ "${USE_AS_EXTERNAL_SERVER}" = "true" ] || return 0
    [ "${DOCS_PORT}" -ne "${HTTPS_PORT}" ] || die "Docs port ${DOCS_PORT} is reserved. Select another port"
    check_free_ports "${DOCS_PORT}" "${HTTPS_PORT}"
}

start_installation() {
    root_checking

    # Suppress interactive apt/needrestart prompts during automated installs (Debian/Ubuntu only; no effect on RedHat/Amazon Linux)
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a

    get_os_info x86_64 aarch64 arm64
    if is_macos; then
        # The hardware check reads the limits of the Docker Desktop VM, so Docker must be running first
        prepare_docker_desktop
        check_docker_version
    fi
    check_hardware 10240 4096 2
    [ "${UPDATE}" = "true" ] || check_ports
    is_macos || prepare_docker

    docker_login "${REGISTRY_URL}"
    create_network "${NETWORK}"
    make_directories

    case "${INSTALL_DOCUMENT_SERVER}" in
        true ) pull_document_server; install_document_server ;;
        pull ) pull_document_server ;;
    esac

    print_jwt_message
    echo ""
    echo "Thank you for installing ONLYOFFICE Docs."
    echo "In case you have any questions contact us via http://support.onlyoffice.com or visit our forum at http://community.onlyoffice.com"
    echo ""
}

uninstall() {
    local ANSWER
    root_checking
    read -r -p "Are you sure you want to uninstall ONLYOFFICE Docs? [y/N]: " ANSWER
    [[ "${ANSWER,,}" =~ ^(y|yes)$ ]] || { echo "Uninstall canceled."; exit 0; }

    # Without Docker Desktop on macOS there is no container, only the local files are left to remove
    if is_macos && ! prepare_docker_desktop --no-install; then
        echo "Docker is not installed, only the local files in ${BASE_DIR} are removed."
    else
        # The container would stay without its data
        ! is_command_exists docker || docker info >/dev/null 2>&1 || die "Docker does not answer, start it and run the uninstall again"
        [ -z "$(get_container_id "${DOCUMENT_CONTAINER_NAME}")" ] || remove_container "${DOCUMENT_CONTAINER_NAME}"
        docker network rm "${NETWORK}" >/dev/null 2>&1 || echo "Failed to uninstall network ${NETWORK}."
        ! is_macos || docker volume rm "${PRODUCT}_docs_db" "${PRODUCT}_docs_rabbitmq" "${PRODUCT}_docs_redis" >/dev/null 2>&1
    fi
    rm -rf "${DATA_DIR}"
    echo -e "\nUninstallation of ONLYOFFICE Docs \e[32mcompleted.\e[0m\n"
}

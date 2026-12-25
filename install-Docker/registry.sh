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

# The image of ONLYOFFICE Docs: its name, its newest version and its download

# Prints the name of the image of the chosen edition
edition_image_name() {
    case "${INSTALLATION_TYPE}" in
        ENTERPRISE ) echo "onlyoffice/documentserver-ee" ;;
        DEVELOPER ) echo "onlyoffice/documentserver-de" ;;
        * ) echo "onlyoffice/documentserver" ;;
    esac
}

# Prints the newest release of an image in the registry: get_available_version <image name>
get_available_version() {
    local CREDENTIALS=""
    # The credentials stay out of the xtrace output; the command substitution of the caller ends this
    set +x
    if [ -z "${REGISTRY_URL}" ]; then
        # Test builds have the version 99
        list_tags "https://registry-1.docker.io/v2/$1" "$(docker_hub_authorization "$1")" | grep -v '^99[.]'
    else
        if [ -n "${USERNAME}" ] && [ -n "${PASSWORD}" ]; then
            CREDENTIALS=$(printf '%s:%s' "${USERNAME}" "${PASSWORD}" | base64 | tr -d '\n')
        elif [ -f "${HOME}/.docker/config.json" ]; then
            CREDENTIALS=$(jq -r --arg registry "${REGISTRY_URL}" '.auths | to_entries[] | select(.key | contains($registry)).value.auth // empty' "${HOME}/.docker/config.json")
        fi
        list_tags "${REGISTRY_URL%/}/v2/$1" "${CREDENTIALS:+Authorization: Basic ${CREDENTIALS}}"
    fi | grep -E '^[0-9]+([.][0-9]+){2,3}$' | sort -V | tail -n 1
}

# Loads the image from an archive or pulls it, the newest version when none is given; DOCUMENT_IMAGE_NAME and DOCUMENT_VERSION name the result
pull_document_server() {
    local EDITION_IMAGE
    EDITION_IMAGE=$(edition_image_name)
    DOCUMENT_IMAGE_NAME="${DOCUMENT_IMAGE_NAME:-${EDITION_IMAGE}}"

    if [ -f "${DOCUMENT_IMAGE_NAME}" ]; then
        load_component_image DOCUMENT documentserver "${DOCUMENT_VERSION}" "" "${EDITION_IMAGE##*/}"
        # The edition decides which data volumes are mounted, so it follows the loaded image
        case "${DOCUMENT_IMAGE_NAME}" in
            *-ee ) INSTALLATION_TYPE="ENTERPRISE" ;;
            *-de ) INSTALLATION_TYPE="DEVELOPER" ;;
        esac
        return
    fi

    [ "${INSTALL_DOCUMENT_SERVER}" = "pull" ] || ! keeps_installed_container "${DOCUMENT_CONTAINER_NAME}" || return 0
    resolve_version DOCUMENT_VERSION "${DOCUMENT_IMAGE_NAME}"
    # An update pulls also a version that the host has, its tag may have moved
    pull_image "${DOCUMENT_IMAGE_NAME}" "${DOCUMENT_VERSION}" "${UPDATE}"
}

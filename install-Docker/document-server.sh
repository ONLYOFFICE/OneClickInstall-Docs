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

# The container of ONLYOFFICE Docs

make_directories() {
    mkdir -p "${DATA_DIR}"/{data/certs,logs,fonts,forgotten,letsencrypt} || die "Failed to create directories in ${BASE_DIR}"
}

install_document_server() {
    local INSTALLED_ID SETTING
    INSTALLED_ID=$(get_container_id "${DOCUMENT_CONTAINER_NAME}")
    if [ -n "${INSTALLED_ID}" ] && ! document_server_is_outdated; then
        start_document_server "${INSTALLED_ID}"
        return
    fi
    # The new container takes over the settings of the installed one that the command line does not set
    for SETTING in JWT_ENABLED JWT_HEADER JWT_SECRET LETS_ENCRYPT_DOMAIN LETS_ENCRYPT_MAIL WOPI_ENABLED; do
        inherit_setting "${SETTING}" "${DOCUMENT_CONTAINER_NAME}" "${SETTING}"
    done
    set_default_jwt_parameters
    set_published_ports "${INSTALLED_ID}"
    [ -z "${INSTALLED_ID}" ] || remove_document_server
    run_document_server "${INSTALLED_ID}"
}

# Succeeds when an update has to replace the installed container
document_server_is_outdated() {
    local INSTALLED_IMAGE_ID IMAGE_ID
    [ "${UPDATE}" = "true" ] || return 1
    ! needs_replacement "${DOCUMENT_CONTAINER_NAME}" "${DOCUMENT_IMAGE_NAME}" "${DOCUMENT_VERSION}" || return 0
    # The tag is the same, but it may have moved to another image
    INSTALLED_IMAGE_ID=$(docker inspect --type=container --format='{{.Image}}' "${DOCUMENT_CONTAINER_NAME}") || exit 1
    IMAGE_ID=$(docker inspect --type=image --format='{{.Id}}' "${DOCUMENT_IMAGE_NAME}:${DOCUMENT_VERSION}") || exit 1
    [ "${INSTALLED_IMAGE_ID}" != "${IMAGE_ID}" ]
}

# Starts the installed container; it gets the license that came with this run too: start_document_server <container ID>
start_document_server() {
    if [ "${UPDATE}" = "true" ]; then
        echo "The latest version of ONLYOFFICE DOCUMENT SERVER is already installed."
    else
        echo "ONLYOFFICE DOCUMENT SERVER is already installed."
    fi
    install_license "$(docker inspect --type=container --format='{{.Image}}' "$1")" || exit 1
    docker start "$1" || die "Failed to start ONLYOFFICE DOCUMENT SERVER"
}

# Lets update_docker stop Docs with the open documents saved, Docker itself gives them only a few seconds
stop_for_docker_update() {
    stop_prepared_container "${DOCUMENT_CONTAINER_NAME}" save_open_documents
}

remove_document_server() {
    # Community does not use PostgreSQL, RabbitMQ and Redis since 10.0, but older images still declare their volumes; earlier versions of this script did not mount /etc/letsencrypt, a new certificate is requested then
    check_data_folder "${DOCUMENT_CONTAINER_NAME}" "${DATA_DIR}/data:/var/www/${PRODUCT}/Data"
    warn_about_lost_data "${DOCUMENT_CONTAINER_NAME}" "/etc/${PRODUCT}" /etc/letsencrypt "/var/lib/${PRODUCT}" /usr/share/fonts/truetype/custom \
        /var/lib/postgresql /var/lib/rabbitmq /var/lib/redis

    check_new_ports
    ! container_is_running "${DOCUMENT_CONTAINER_NAME}" || save_open_documents
    remove_container "${DOCUMENT_CONTAINER_NAME}"
}

# Fills the JWT settings that neither the command line nor the installed container has
set_default_jwt_parameters() {
    local SAVED_SECRET_FILE="${DATA_DIR}/data/.private/jwt_secret"
    JWT_ENABLED="${JWT_ENABLED:-true}"
    JWT_HEADER="${JWT_HEADER:-AuthorizationJwt}"

    pause_xtrace
    # Images since 10.0.3 keep the secret they generated in the Data volume, so an update reuses it even without the old container
    if [ -z "${JWT_SECRET}" ] && [ -s "${SAVED_SECRET_FILE}" ]; then
        JWT_SECRET=$(cat "${SAVED_SECRET_FILE}")
    fi
    # A secret is generated only when none exists yet, an update without one would otherwise start with JWT disabled
    if [ -z "${JWT_SECRET}" ] && [ "${JWT_ENABLED}" = "true" ]; then
        JWT_SECRET=$(random_string 32)
        if [ "${UPDATE}" = "true" ]; then
            JWT_MESSAGE="No JWT secret of the previous installation was found, a new random secret is generated: set it in the applications that use ONLYOFFICE Docs."
        else
            JWT_MESSAGE="JWT is enabled by default. A random secret is generated automatically."
        fi
    fi
    resume_xtrace
}

# Sets the ports that the new container publishes, an empty one stays closed, and NEW_PORTS to those that it does not take over. An update opens nothing new without --externalserver true: set_published_ports [ID of the installed container]
set_published_ports() {
    local INSTALLED_PORT INSTALLED_HTTPS_PORT INSTALLED_ADDRESS HELD_PORTS PORT
    INSTALLED_PORT=$(get_published_port "${DOCUMENT_CONTAINER_NAME}" 80)
    INSTALLED_HTTPS_PORT=$(get_published_port "${DOCUMENT_CONTAINER_NAME}" 443)
    HELD_PORTS=" ${INSTALLED_PORT} ${INSTALLED_HTTPS_PORT} "
    # Such a container, which only an administrator starts, has open ports without bindings
    if [ -z "${INSTALLED_PORT}${INSTALLED_HTTPS_PORT}" ] && [[ "$(get_network_settings)" =~ ^host\ |\ true$ ]]; then
        INSTALLED_PORT="80"
        INSTALLED_HTTPS_PORT="${HTTPS_PORT}"
    fi

    if [ "${USE_AS_EXTERNAL_SERVER}" = "false" ]; then
        DOCS_PORT=""
        HTTPS_PORT=""
    elif [ -n "$1" ] && [ "${USE_AS_EXTERNAL_SERVER}" != "true" ]; then
        [ -n "${INSTALLED_PORT}" ] || [ -z "${DOCS_PORT}" ] || warn "--docsport ${DOCS_PORT} has no effect, because the HTTP port of the installed ONLYOFFICE Docs is closed"
        INSTALLED_ADDRESS="${INSTALLED_PORT%"${INSTALLED_PORT##*:}"}"
        DOCS_PORT="${INSTALLED_PORT:+${INSTALLED_ADDRESS}${DOCS_PORT:-${INSTALLED_PORT##*:}}}"
        HTTPS_PORT="${INSTALLED_HTTPS_PORT}"
        [ -n "${DOCS_PORT}" ] && [ -n "${HTTPS_PORT}" ] ||
            echo "The closed ports of the installed ONLYOFFICE Docs stay closed. To open HTTP and HTTPS on all addresses of this host, run the update with --externalserver true --skipversioncheck true"
    else
        DOCS_PORT="${DOCS_PORT:-${INSTALLED_PORT##*:}}"
        DOCS_PORT="${DOCS_PORT:-80}"
        [ -z "${INSTALLED_HTTPS_PORT}" ] || HTTPS_PORT="${INSTALLED_HTTPS_PORT##*:}"
    fi

    # A new installation has checked its ports before; a stopped container holds none
    NEW_PORTS=()
    container_is_running "${DOCUMENT_CONTAINER_NAME}" || HELD_PORTS=""
    [ -n "$1" ] && [ "${HELD_PORTS}" != " ${DOCS_PORT} ${HTTPS_PORT} " ] || return 0
    # Docker chooses a free port for 0
    [ -z "${DOCS_PORT}" ] || [ "${DOCS_PORT##*:}" = "0" ] || [ "${DOCS_PORT##*:}" != "${HTTPS_PORT##*:}" ] || die "Docs port ${DOCS_PORT##*:} is reserved for HTTPS. Select another port"
    for PORT in "${DOCS_PORT}" "${HTTPS_PORT}"; do
        [ -z "${PORT}" ] || [ "${PORT##*:}" = "0" ] || [[ "${HELD_PORTS}" == *" ${PORT} "* ]] || NEW_PORTS+=("${PORT##*:}")
    done
}

# Prints the network of the installed container, and "true" after it when docker run -P has given it random ports
get_network_settings() {
    docker inspect --type=container --format='{{.HostConfig.NetworkMode}} {{.HostConfig.PublishAllPorts}}' "${DOCUMENT_CONTAINER_NAME}" 2>/dev/null
}

# Stops the update when another program has a port of the new container, the installed one stays as it was then
check_new_ports() {
    [ "${#NEW_PORTS[@]}" -gt 0 ] || return 0
    if running_containers true | grep -qxF -- "${DOCUMENT_CONTAINER_NAME}"; then
        # Docker removes this container when it stops, and without a stop nothing tells whether Docs or another program has a port
        ( check_free_ports "${NEW_PORTS[@]}" ) ||
            die "the update leaves ${DOCUMENT_CONTAINER_NAME} as it was: it was started with --rm, so Docker would remove it on the stop that a full check of the ports needs. Free the ports, or run the update without --externalserver and --docsport to keep the current ones. A container that has these ports itself can only be replaced by hand"
    elif container_is_running "${DOCUMENT_CONTAINER_NAME}" && [[ "$(get_network_settings)" != *" true" ]]; then
        # Without the installed container only other programs can listen on these ports
        save_open_documents
        docker stop "${DOCUMENT_CONTAINER_NAME}"
        ( check_free_ports "${NEW_PORTS[@]}" ) || { docker start "${DOCUMENT_CONTAINER_NAME}"; exit 1; }
    else
        # One started with -P does not have these ports, and a stop would give it other random ones
        check_free_ports "${NEW_PORTS[@]}"
    fi
}

print_jwt_message() {
    local DOCUMENT_SERVER_ID
    [ -n "${JWT_MESSAGE:-}" ] || return 0
    DOCUMENT_SERVER_ID=$(get_container_id "${DOCUMENT_CONTAINER_NAME}")
    printf '\n%s Run the command "docker exec %s sudo documentserver-jwt-status" to get information about JWT.\n' "${JWT_MESSAGE}" "${DOCUMENT_SERVER_ID::12}"
}

# Creates the container and starts it: run_document_server [ID of the container that it replaces]
run_document_server() {
    local IMAGE="${DOCUMENT_IMAGE_NAME}:${DOCUMENT_VERSION}" VOLUME_PREFIX="${DATA_DIR}/" SECRET_ENV_FILE="" SETTING RUN_STATUS=0
    # On a stop the container saves the open documents first; Docker kills it after 10 s by default
    local ARGS=(--name "${DOCUMENT_CONTAINER_NAME}" --stop-timeout 60)

    [ -z "${DOCS_PORT}" ] || ARGS+=(-p "${DOCS_PORT}:80")
    [ -z "${HTTPS_PORT}" ] || ARGS+=(-p "${HTTPS_PORT}:443")

    ARGS+=(-e "JWT_ENABLED=${JWT_ENABLED}" -e "JWT_HEADER=${JWT_HEADER}")
    pause_xtrace
    if [ -n "${JWT_SECRET}" ]; then
        # The secret reaches docker through a private env file, so it does not show up in the process list
        SECRET_ENV_FILE=$(umask 077; mktemp) || die "Failed to create a temporary file"
        printf 'JWT_SECRET=%s\n' "${JWT_SECRET}" > "${SECRET_ENV_FILE}"
        ARGS+=(--env-file "${SECRET_ENV_FILE}")
    fi
    resume_xtrace
    for SETTING in LETS_ENCRYPT_DOMAIN LETS_ENCRYPT_MAIL WOPI_ENABLED; do
        [ -z "${!SETTING}" ] || ARGS+=(-e "${SETTING}=${!SETTING}")
    done

    ARGS+=(-v "${DATA_DIR}/data:/var/www/${PRODUCT}/Data"
           -v "${DATA_DIR}/logs:/var/log/${PRODUCT}"
           -v "${DATA_DIR}/fonts:/usr/share/fonts/truetype/custom"
           -v "${DATA_DIR}/forgotten:/var/lib/${PRODUCT}/documentserver/App_Data/cache/files/forgotten")
    # Keeps the issued certificate; nginx is not reloaded after the renewal of one from Docs before 10.0, so that one must not outlive its container
    if version_at_least "${DOCUMENT_VERSION}" 10; then
        ARGS+=(-v "${DATA_DIR}/letsencrypt:/etc/letsencrypt")
    fi
    if [ "${INSTALLATION_TYPE}" != "COMMUNITY" ]; then
        # PostgreSQL and RabbitMQ need real file ownership, which Docker Desktop bind mounts do not provide
        ! is_macos || VOLUME_PREFIX="${PRODUCT}_docs_"
        ARGS+=(-v "${VOLUME_PREFIX}db:/var/lib/postgresql" -v "${VOLUME_PREFIX}rabbitmq:/var/lib/rabbitmq" -v "${VOLUME_PREFIX}redis:/var/lib/redis")
    fi

    install_license "${IMAGE}" && run_container "${ARGS[@]}" "${IMAGE}" || RUN_STATUS=$?
    [ -z "${SECRET_ENV_FILE}" ] || rm -f "${SECRET_ENV_FILE}"
    if [ "${RUN_STATUS}" -ne 0 ]; then
        # The next run takes a created container for an installed one; one that replaced another stays, as it holds the only copy of the JWT secret
        [ -n "${1:-}" ] || docker rm -f "${DOCUMENT_CONTAINER_NAME}" >/dev/null 2>&1
        die "Failed to start ONLYOFFICE DOCUMENT SERVER"
    fi

    [ -n "$(get_container_id "${DOCUMENT_CONTAINER_NAME}")" ] || die "ONLYOFFICE DOCUMENT SERVER not installed."
}

# Copies the license given with --licensepath and lets only the ds user of the image that runs read it: install_license <image>
install_license() {
    local LICENSE_FILE="${DATA_DIR}/data/license.lic" DS_PASSWD_ENTRY DS_USER_NAME DS_USER_PASSWORD DS_UID DS_GID DS_USER_REST
    if [ -n "${DS_LICENSE_PATH}" ]; then
        install -m 600 "${DS_LICENSE_PATH}" "${LICENSE_FILE}" || return 1
    fi
    [ -f "${LICENSE_FILE}" ] || return 0
    # The macOS home directory is private already and Docker Desktop does not keep the file owners
    if is_macos; then
        chmod 644 "${LICENSE_FILE}"
        return
    fi
    # The uid of ds differs between images, so the owner is set again for the image that runs
    DS_PASSWD_ENTRY=$(docker run --rm --network none --entrypoint getent "$1" passwd ds 2>/dev/null)
    IFS=: read -r DS_USER_NAME DS_USER_PASSWORD DS_UID DS_GID DS_USER_REST <<< "${DS_PASSWD_ENTRY}"
    if [[ "${DS_UID}" =~ ^[0-9]+$ && "${DS_GID}" =~ ^[0-9]+$ ]]; then
        chown "${DS_UID}:${DS_GID}" "${LICENSE_FILE}" && chmod 640 "${LICENSE_FILE}"
    else
        warn "the ds user of the image was not found, the license file stays readable by all users"
        chmod 644 "${LICENSE_FILE}"
    fi
}

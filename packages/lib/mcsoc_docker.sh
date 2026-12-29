# shellcheck shell=bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                 MCSOC Docker library (source only)
#
#   Shared runtime images, compose, and the Minecraft server process
#   inside the container (through mcsoc-ctl).
########################################################################

# shellcheck source=mcsoc_common.sh
source /opt/mcsoc/lib/mcsoc_common.sh

#--------------------------------------------------------------------#
# Containers
#--------------------------------------------------------------------#
# mc_compose NAME <docker compose args...>
mc_compose () {
    local name="$1" ed; shift
    ed=$(edition_key "$name") || die "Unknown edition for container: $name"
    # Variables of the environment win over the .env file (which the group can edit):
    # the data directory and the user of the container cannot be redirected there.
    CONTAINER_NAME="$name" HOST_DATA_DIR="$MCSOC_DATA_ROOT/$name" MCSOC_IMAGE="$MCSOC_IMAGE_REPO/$ed:latest" \
    MCSOC_UID="$(id -u "$MCSOC_USER")" MCSOC_GID="$(id -g "$MCSOC_USER")" \
    MCSOC_TZ="$(container_timezone "$name")" \
    docker compose -p "pj-$name" \
        -f "$MCSOC_DOCKER_DIR/compose/$ed.yaml" \
        --env-file "$(env_file "$name")" "$@"
}

# "docker container inspect": a plain "docker inspect" also matches images, volumes
# and networks of the same name (1.1.x named its volume like the container).
# On failure the output is discarded: with --format docker may print an empty line
# for a missing object.
container_state () {
    local s
    s=$(docker container inspect --format '{{.State.Status}}' "$1" 2>/dev/null) || { echo "absent"; return 0; }
    echo "$s"
}
container_image_full_id () { docker container inspect --format '{{.Image}}' "$1" 2>/dev/null; }
container_image_id () { container_image_full_id "$1" | cut -c8-19; }

# Remove container + network (no volume exists: the data is on the host)
container_down () {
    mc_compose "$1" down >/dev/null 2>&1 && return 0
    docker rm -f "$1" >/dev/null 2>&1
    docker network rm "pj-${1}_default" >/dev/null 2>&1
    return 0
}

#--------------------------------------------------------------------#
# Shared runtime images (one per edition)
#
# The image contains a user "mcsoc" whose uid/gid are those of the host service
# account, so the files in the bind-mounted data belong to the same user inside
# and outside the container. The ids are recorded as image labels.
#--------------------------------------------------------------------#
image_exists () { docker image inspect "$MCSOC_IMAGE_REPO/$1:latest" >/dev/null 2>&1; }
image_id ()     { docker image inspect --format '{{.Id}}' "$MCSOC_IMAGE_REPO/$1:latest" 2>/dev/null; }
service_ids ()  { echo "$(id -u "$MCSOC_USER"):$(id -g "$MCSOC_USER")"; }

# Is the image built for the CURRENT service account? (old images have no label)
image_ids_match () {
    local l
    l=$(docker image inspect --format '{{index .Config.Labels "mcsoc.uid"}}:{{index .Config.Labels "mcsoc.gid"}}' \
        "$MCSOC_IMAGE_REPO/$1:latest" 2>/dev/null) || return 1
    [ "$l" = "$(service_ids)" ]
}

# build_image java|be [extra docker build args, e.g. --no-cache]
build_image () {
    local ed="$1" day uid gid; shift
    day=$(date +%Y%m%d)
    uid=$(id -u "$MCSOC_USER" 2>/dev/null) || die "Service account '$MCSOC_USER' not found (reinstall the package)"
    gid=$(id -g "$MCSOC_USER")
    step IMAGE "Build $MCSOC_IMAGE_REPO/$ed (tags: latest, $day)  user: $MCSOC_USER ($uid:$gid)"
    docker build --pull "$@" \
        --build-arg "MCSOC_UID=$uid" --build-arg "MCSOC_GID=$gid" \
        -f "$MCSOC_DOCKER_DIR/image/$ed/Dockerfile" \
        -t "$MCSOC_IMAGE_REPO/$ed:latest" -t "$MCSOC_IMAGE_REPO/$ed:$day" \
        "$MCSOC_DOCKER_DIR/image"
}

ensure_image () {
    if image_exists "$1"; then
        image_ids_match "$1" && return 0
        warn "The image of '$1' was not built for the current '$MCSOC_USER' account (uid:gid changed): rebuilding"
    fi
    build_image "$1" || die "Failed to build the image for '$1'"
}

# Number of packages that the image's OS could upgrade right now (empty = unknown, e.g. no network)
image_pending_updates () {
    docker run --rm --user 0 --entrypoint /bin/sh "$MCSOC_IMAGE_REPO/$1:latest" \
        -c 'apt-get update -qq >/dev/null 2>&1 && apt-get -s upgrade | grep -c "^Inst "' 2>/dev/null
}

# Keep the newest IMAGE_KEEP dated tags (mcsoc/java:20261122 ...); Docker refuses to
# remove an image that a container uses, so those stay.
prune_images () {
    local ed tag n=0
    for ed in java be; do
        n=0
        while read -r tag; do
            [ -n "$tag" ] || continue
            n=$((n + 1))
            [ "$n" -le "$IMAGE_KEEP" ] && continue
            docker rmi "$tag" >/dev/null 2>&1 && echo "  removed: $tag"
        done < <(docker images --format '{{.Repository}}:{{.Tag}}' "$MCSOC_IMAGE_REPO/$ed" | grep -E ":[0-9]{8}$" | sort -r)
    done
    docker image prune -f >/dev/null 2>&1
    return 0
}

#--------------------------------------------------------------------#
# Permissions of container-created files
#
# The Minecraft server creates files with MODES OF ITS OWN (LevelDB: directories
# 0755, files 0644) and they belong to the service account, so the operators
# (group members) can neither change nor delete them. A throw-away container that
# runs as root fixes the whole tree. (Members of the docker group are root-equivalent
# anyway.) For root itself the local chown/chmod is enough.
#--------------------------------------------------------------------#
any_image () {
    local ed
    for ed in java be; do
        image_exists "$ed" && { echo "$MCSOC_IMAGE_REPO/$ed:latest"; return 0; }
    done
    return 1
}

fix_perms_root () { # PATH...
    local p img gid
    for p in "$@"; do
        [ -e "$p" ] || continue
        if [ "$(id -u)" -eq 0 ]; then fix_perms "$p"; continue; fi
        img=$(any_image) || { warn "No MCSOC image: cannot repair the permissions of $p (run it as root: sudo mcsoc fix-perms)"; return 1; }
        gid=$(id -g "$MCSOC_USER")
        docker run --rm --user 0 --security-opt label=disable --entrypoint /bin/sh -e "MCSOC_GID=$gid" -v "$p":/data "$img" \
            -c 'chgrp -R "$MCSOC_GID" /data && chmod -R g+rwX,o-rwx /data && find /data -type d -exec chmod g+s {} +' \
            || { warn "Could not repair the permissions of $p"; return 1; }
    done
    return 0
}

#--------------------------------------------------------------------#
# Minecraft server process (inside the container)
#--------------------------------------------------------------------#
server_running () {
    [ "$(container_state "$1")" = "running" ] && docker exec "$1" mcsoc-ctl running
}

# Stop the Minecraft server gracefully (no-op if it is not running)
server_stop () { # NAME [announce seconds]
    if server_running "$1"; then
        docker exec "$1" mcsoc-ctl stop "${2:-$BACKUP_ANNOUNCE_SECONDS}"
    fi
}
server_start () { docker exec "$1" mcsoc-ctl start; }

#--------------------------------------------------------------------#
# Re-create a container from the latest image (data is untouched)
#--------------------------------------------------------------------#
recreate_container () { # NAME
    local name="$1" ed state before after
    container_exists "$name" || die "Not exist container: $name"
    ed=$(edition_key "$name")
    [ -f "$(env_file "$name")" ] && [ -d "$MCSOC_DATA_ROOT/$name" ] \
        || die "'$name' was created by an older MCSOC. Run 'mcsoc migrate $name' first."

    ensure_image "$ed"
    state=$(container_state "$name")
    before=$(container_image_id "$name")

    if [ "$state" = "running" ]; then
        step STOP "Stop Minecraft server (announce ${STOP_ANNOUNCE_SECONDS}s)"
        server_stop "$name" "$STOP_ANNOUNCE_SECONDS" \
            || die "Minecraft server did not stop. Aborted (nothing was changed)."
    fi
    step COMPOSE "Re-create container"
    mc_compose "$name" up --no-start --force-recreate || die "Failed to re-create '$name'"
    after=$(container_image_id "$name")

    if [ "$state" = "running" ]; then
        step START "Start container"
        docker start "$name" >/dev/null
    fi
    step DONE "image: ${before:-none} -> $after   (data: $MCSOC_DATA_ROOT/$name)"
}

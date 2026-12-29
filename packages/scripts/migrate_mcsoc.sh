#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#     Migrate containers created by MCSOC <= 1.1.x to the new layout
#
#   Usage: migrate_mcsoc.sh NAME|all
#
#   OLD: per-server image (data baked in) + Docker named volume
#   NEW: shared image (mcsoc/java, mcsoc/be) + data in
#        /var/lib/mcsoc/data/NAME (bind mount, owned by the service account)
#
#   The old Docker volume is NOT deleted. Remove it yourself after you
#   have confirmed the server works:   docker volume rm NAME
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

needs_migration () { # NAME
    [ ! -d "$MCSOC_DATA_ROOT/$1" ] || ! grep -q '^HOST_DATA_DIR=' "$(env_file "$1")" 2>/dev/null
}

# Stop the server using the OLD container's tmux (it has no mcsoc-ctl)
legacy_stop () { # NAME PROCESS
    local i
    docker exec "$1" /usr/bin/tmux send-keys -t MCSV "say Server is being migrated. Stopping..." C-m
    sleep 5
    docker exec "$1" /usr/bin/tmux send-keys -t MCSV "stop" C-m
    for ((i = 0; i < 60; i++)); do
        docker exec "$1" pgrep -x "$2" >/dev/null 2>&1 || break
        sleep 2
    done
    docker exec "$1" pgrep -x "$2" >/dev/null 2>&1 && return 1
    return 0
}

migrate_one () {
    local name="$1" ed proc state port restart mem time legacy uid gid
    container_exists "$name" || die "Not exist container: $name"
    if ! needs_migration "$name"; then
        step SKIP "'$name' is already migrated"
        return 0
    fi
    lock_container "$name"
    ed=$(edition_key "$name")
    time=$(date "+%Y%m%d_%H%M%S")
    if [ "$ed" = "java" ]; then proc="java"; else proc="bedrock_server"; fi
    uid=$(id -u "$MCSOC_USER"); gid=$(id -g "$MCSOC_USER")

    docker volume inspect "$name" >/dev/null 2>&1 || die "Docker volume '$name' not found. Cannot migrate."
    [ -d "$MCSOC_ARCHIVE/$name" ] || die "Settings directory not found: $MCSOC_ARCHIVE/$name"

    echo "----- Migrate '$name' -----"
    ensure_image "$ed"

    port=$(env_get "$name" HOST_PORT);  [ -n "$port" ] || port=$(container_field "$name" "HOST PORT")
    restart=$(env_get "$name" RESTART_PARAM)
    [ "$restart" = "always" ] && restart="unless-stopped"
    [ -n "$restart" ] || restart="no"
    mem=""
    if [ "$ed" = "java" ]; then
        mem=$(env_get "$name" MS_JAVA_MEM); [ -n "$mem" ] || mem=$(container_field "$name" MEMORY)
        [ -n "$mem" ] && [ "$mem" != "NO DATA" ] || mem="1024M"
    fi

    # 1. Stop the server, then the OLD container
    state=$(container_state "$name")
    if [ "$state" = "running" ]; then
        step STOP "Stop Minecraft server (old container)"
        legacy_stop "$name" "$proc" || die "Server did not stop. Migration aborted (nothing was changed)."
        docker stop "$name" >/dev/null
    fi

    # 2. Copy volume -> host directory (owned by the service account)
    step COPY "Docker volume -> $MCSOC_DATA_ROOT/$name"
    mkdir -p "$MCSOC_DATA_ROOT/$name"
    docker run --rm --user 0 --security-opt label=disable --entrypoint /bin/sh \
        -v "$name":/from:ro -v "$MCSOC_DATA_ROOT/$name":/to \
        "$MCSOC_IMAGE_REPO/$ed:latest" \
        -c "cp -a /from/. /to/ && chown -R $uid:$gid /to && chmod -R g+rwX,o-rwx /to && find /to -type d -exec chmod g+s {} +" \
        || { rm -rf "${MCSOC_DATA_ROOT:?}/$name"; die "Copy failed. Migration aborted (old container is untouched, stopped)."; }
    [ -n "$(ls -A "$MCSOC_DATA_ROOT/$name")" ] || { rmdir "$MCSOC_DATA_ROOT/$name"; die "Volume was empty. Migration aborted."; }
    fix_perms "$MCSOC_DATA_ROOT/$name"

    # 3. Remove the OLD container, its network and its per-server image
    step REMOVE "Old container & image"
    if ! ( cd "$MCSOC_ARCHIVE/$name" && docker compose down ) >/dev/null 2>&1; then
        docker rm -f "$name" >/dev/null 2>&1
        docker network rm "pj-${name}_default" >/dev/null 2>&1
    fi
    docker rmi "pj-${name}-msjava" "pj-${name}-msbe" >/dev/null 2>&1

    # 4. Keep the old settings for reference / rollback, write the new ones
    legacy="$MCSOC_ARCHIVE/old/${name}_legacy_$time"
    mkdir -p "$legacy"
    mv "$MCSOC_ARCHIVE/$name"/{compose.yaml,mcsv,.env} "$legacy/" 2>/dev/null
    rm -rf "$legacy/mcsv/app"   # a duplicate of the data copied above
    write_env "$name" "$ed" "$port" "$restart" "$mem"
    fix_perms "$MCSOC_ARCHIVE/$name"

    # 5. Create the new container from the shared image
    step COMPOSE "Create container (shared image)"
    mc_compose "$name" up --no-start || die "Failed to create the new container (old settings: $legacy)"
    if [ "$state" = "running" ]; then
        step START "Start container"
        docker start "$name" >/dev/null
    fi

    step DONE "'$name' migrated.  Old settings: $legacy"
    echo "          After checking the server, remove the old volume:  docker volume rm $name"
}

case "$1" in
    "" ) die "Usage: mcsoc migrate NAME|all" ;;
    all )
        while read -r n; do
            [ -n "$n" ] && needs_migration "$n" && ( migrate_one "$n" )
        done < <(container_names)
        ;;
    * ) migrate_one "$1" ;;
esac

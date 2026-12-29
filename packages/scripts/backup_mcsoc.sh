#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                      Backup container
#
#   Usage: backup_mcsoc.sh {full|instant} NAME
#
#   The data lives on the host, so backups are made from the host
#   directory (no "docker cp"). Archive names:
#       minecraft_{java|be}_server_{full|instant}_backup_TIME.tar.gz
#
#   FULL     stops the Minecraft server (the container keeps running)
#   INSTANT  keeps the server running, but asks it to flush and pause
#            saving while the files are copied (consistent copy)
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

KIND="$1"
NAME="$2"
TIME=$(date "+%Y%m%d_%H%M%S")

case "$KIND" in full|instant) ;; *) die "Usage: mcsoc backup {full|instant} NAME" ;; esac
[ -n "$NAME" ] || die "Usage: mcsoc backup {full|instant} NAME"
require_container "$NAME"       # before anything is created for this name
lock_container "$NAME"

ED=$(edition_key "$NAME")
VERSION_INFO=$(container_field "$NAME" VERSION)
DATA_DIR="$MCSOC_DATA_ROOT/$NAME"
[ -d "$DATA_DIR" ] || die "Data directory not found: $DATA_DIR (run 'mcsoc migrate $NAME' if this container was created by an older MCSOC)"

#--------------------------------------------------------------------#
# Full backup
#--------------------------------------------------------------------#
full_backup () {
    local bk_dir="$MCSOC_BACKUP_ROOT/$NAME/full" was_running=0 rc
    local out_dir="minecraft_${ED}_server_full_backup_$TIME"
    local out="$bk_dir/$out_dir.tar.gz"
    echo "--- Full Backup for $NAME container ---"
    mkdir -p "$bk_dir"

    # Stop the Minecraft server (the container itself is left as it is)
    if server_running "$NAME"; then
        was_running=1
        step STOP "Stop Minecraft server"
        docker exec "$NAME" mcsoc-ctl stop "$BACKUP_ANNOUNCE_SECONDS" \
            || die "Minecraft server did not stop. Backup aborted."
    fi

    step BACKUP "Start FULL backup"
    fix_perms_root "$DATA_DIR"
    write_line "$DATA_DIR/version_info.txt" "$VERSION_INFO"
    tar -C "$MCSOC_DATA_ROOT" -czf "$out.part" \
        --exclude='bedrock-server-*.zip' \
        --transform "s,^$NAME/,$out_dir/," --transform "s,^$NAME\$,$out_dir," \
        "$NAME"
    rc=$?

    if [ $was_running -eq 1 ]; then
        step RESTART "Restart Minecraft server!"
        server_start "$NAME"
    fi
    if [ $rc -ne 0 ]; then
        rm -f "$out.part"
        die "Backup failed"
    fi
    mv "$out.part" "$out"
    step ROTATE "Backup files: $(rotate_files "$bk_dir" '*.tar.gz' "$FULL_BACKUP_ROTATE") (max $FULL_BACKUP_ROTATE)"

    echo "========================================================================="
    step DONE "Finish FULL backup: $out"
    echo "========================================================================="
}

#--------------------------------------------------------------------#
# Instant backup (the server keeps running)
#--------------------------------------------------------------------#
HELD=0
resume_world () {
    if [ "$HELD" -eq 1 ]; then
        HELD=0
        docker exec "$NAME" mcsoc-ctl save-resume
    fi
}

# Bedrock: files may have grown while copying; cut them to the lengths reported
# by "save query" (list: "path:length, path:length", relative to worlds/)
truncate_to_query () { # TMP_DIR LIST
    local item path len
    local -a items
    IFS=',' read -ra items <<< "$2"
    for item in "${items[@]}"; do
        item="${item# }"; path="${item%:*}"; len="${item##*:}"
        # the list comes from the server console: stay inside the copied worlds
        case "/$path/" in */../*) continue ;; esac
        [[ "$len" =~ ^[0-9]+$ ]] && [ -f "$1/worlds/$path" ] && [ ! -L "$1/worlds/$path" ] \
            && [[ "$(realpath "$1/worlds/$path")" = "$(realpath "$1")"/worlds/* ]] \
            && truncate -s "$len" "$1/worlds/$path"
    done
}

instant_backup () {
    local bk_dir="$MCSOC_BACKUP_ROOT/$NAME/instant" tmp files f rc list="" hold_rc=1
    local out_dir="minecraft_${ED}_server_instant_backup_$TIME"
    echo "--- Instant Backup for $NAME container ---"
    mkdir -p "$bk_dir"

    if [ "$(container_state "$NAME")" != "running" ]; then
        step SKIP "$NAME is not running"
        echo "Skip instant backup..."
        exit 0
    fi

    # Flush the world and pause saving while the files are copied
    trap resume_world EXIT INT TERM
    if server_running "$NAME"; then
        step HOLD "Flush the world and pause saving"
        list=$(docker exec "$NAME" mcsoc-ctl save-hold)
        hold_rc=$?
        HELD=1
        [ $hold_rc -eq 0 ] || warn "Could not confirm that the world is consistent (best effort backup)"
    fi

    step BACKUP "Start INSTANT backup"
    fix_perms_root "$DATA_DIR"
    if [ "$ED" = "java" ]; then
        files="whitelist.json banned-ips.json banned-players.json server.properties ops.json usercache.json world logs"
    else
        files="allowlist.json Dedicated_Server.txt packet-statistics.txt server.properties valid_known_packs.json worlds"
    fi
    tmp="$bk_dir/$out_dir"
    mkdir -p "$tmp"
    for f in $files; do
        [ -e "$DATA_DIR/$f" ] && cp -a "$DATA_DIR/$f" "$tmp/"
    done
    [ "$ED" = "be" ] && [ $hold_rc -eq 0 ] && [ -n "$list" ] && truncate_to_query "$tmp" "$list"

    resume_world
    tar -C "$bk_dir" -czf "$bk_dir/$out_dir.tar.gz" "$out_dir"
    rc=$?
    rm -rf "$tmp"
    [ $rc -eq 0 ] || die "Backup failed"
    step ROTATE "Backup files: $(rotate_files "$bk_dir" '*.tar.gz' "$INSTANT_BACKUP_ROTATE") (max $INSTANT_BACKUP_ROTATE)"

    echo "========================================================================="
    step DONE "Finish INSTANT backup"
    echo "========================================================================="
}

[ "$(container_state "$NAME")" = "absent" ] \
    && warn "'$NAME' is in the MCSOC database but has no Docker container (see: mcsoc recreate $NAME)"

mc_log INFO "backup start: $KIND $NAME"
case $KIND in
    full )    full_backup ;;
    instant ) instant_backup ;;
esac
mc_log INFO "backup finished: $KIND $NAME"

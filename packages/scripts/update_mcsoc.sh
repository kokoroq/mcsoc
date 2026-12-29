#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#
#                       MCSOC Script
#                  Update Minecraft Server
#
#   Usage: update_mcsoc.sh -o NAME             (download from Internet)
#          update_mcsoc.sh -f NAME FILE_PATH   (local file)
#
#   This updates the Minecraft SERVER APPLICATION only. The data is on the
#   host (bind mount), so no "docker cp" is needed and the container does
#   not have to be running.
#   To update the container software (OS / Java), use:
#       mcsoc image build [java|be|all]  ->  mcsoc recreate NAME|all
#
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

MODE="$1"
CONTAINER_NAME="$2"
LOCAL_PATH="$3"
NEW_DIR=$(mktemp -d /tmp/mcsoc_new_server.XXXXXX)
trap 'rm -rf "$NEW_DIR"' EXIT

[ -n "$CONTAINER_NAME" ] || die "Usage: $0 {-o NAME | -f NAME FILE_PATH}"
container_exists "$CONTAINER_NAME" || die "Not exist container: $CONTAINER_NAME"
lock_container "$CONTAINER_NAME"
ED=$(edition_key "$CONTAINER_NAME")
DATA_DIR="$MCSOC_DATA_ROOT/$CONTAINER_NAME"
[ -d "$DATA_DIR" ] || die "Data directory not found: $DATA_DIR (run 'mcsoc migrate $CONTAINER_NAME' first)"

download_failed () {
    echo "Download failed..."
    echo "Stop update"
    exit 1
}

# VERSION_NAME and the new application file are produced here:
#   java : $NEW_DIR/server.jar
#   be   : $NEW_DIR/bedrock-server-$VERSION_NAME.zip
func_online_download () {
    echo "Download application from Internet"
    local url app_file
    if [ "$ED" = "be" ]; then
        read -rp "Enter the 'URL' of the Minecraft Bedrock server application > " url
        [[ "$url" = https://* ]] || die "Only https:// URLs are accepted"
        echo "Now Downloading..."
        # minecraft.net rejects wget's default User-Agent (HTTP 403)
        wget -v -P "$NEW_DIR" --user-agent="Mozilla/5.0" -- "$url"
        app_file=$(find "$NEW_DIR" -maxdepth 1 -name 'bedrock-server-*.zip' 2>/dev/null | head -n 1)
        [ -n "$app_file" ] || download_failed
        echo "Download successfully!"
        VERSION_NAME=$(basename "$app_file" | sed -r "s/bedrock-server-(.*)\.zip$/\1/")
    else
        read -rp "Enter the version to download new minecraft server application > " VERSION_NAME
        valid_version "$VERSION_NAME" || die "Invalid version string: '$VERSION_NAME'"
        read -rp "Enter the 'URL' of the Minecraft Java server application > " url
        [[ "$url" = https://* ]] || die "Only https:// URLs are accepted"
        echo "Now Downloading..."
        wget -v -O "$NEW_DIR/server.jar" -- "$url"
        [ -s "$NEW_DIR/server.jar" ] || download_failed
        echo "Download successfully!"
    fi
    valid_version "$VERSION_NAME" || die "Invalid version string: '$VERSION_NAME'"
}

func_local_repository () {
    [ -f "$LOCAL_PATH" ] || die "File not found: $LOCAL_PATH"
    local app_name; app_name=$(basename "$LOCAL_PATH")

    # Check edition BEFORE touching anything
    if [ "$ED" = "be" ] && [[ "$app_name" = *.jar ]]; then
        die "The version to be updated does not match the existing edition (Bedrock)"
    elif [ "$ED" = "java" ] && [[ "$app_name" = bedrock-server-*.zip ]]; then
        die "The version to be updated does not match the existing edition (Java)"
    fi

    # The user's original file is only copied, never moved
    if [ "$ED" = "java" ] && [[ "$app_name" = *.jar ]]; then
        if [[ "$app_name" = minecraft_server.*.jar ]]; then
            VERSION_NAME=$(echo "$app_name" | sed -r "s/minecraft_server\.(.*)\.jar$/\1/")
        else
            echo "--- Check Java application Version ---"
            read -rp "Enter the version of new minecraft server application > " VERSION_NAME
        fi
        valid_version "$VERSION_NAME" || die "Invalid version string: '$VERSION_NAME'"
        cp "$LOCAL_PATH" "$NEW_DIR/server.jar" || exit 1
    elif [ "$ED" = "be" ] && [[ "$app_name" = bedrock-server-*.zip ]]; then
        VERSION_NAME=$(echo "$app_name" | sed -r "s/bedrock-server-(.*)\.zip$/\1/")
        valid_version "$VERSION_NAME" || die "Invalid version string: '$VERSION_NAME'"
        cp "$LOCAL_PATH" "$NEW_DIR/bedrock-server-$VERSION_NAME.zip" || exit 1
    else
        die "This file is not update file. Please check it"
    fi
}

# Replace the CONTENTS of DST with SRC. DST itself is kept on purpose: it is the
# source of the container's bind mount, and a re-created directory would leave a
# running container looking at the old (deleted) one. DST is owned by the service
# account, so its own attributes must not be touched (operators are only group
# members): copy the entries one by one instead of "cp -a SRC/. DST/".
replace_contents () { # SRC DST
    find "$2" -mindepth 1 -maxdepth 1 -exec rm -rf {} + \
        && find "$1" -mindepth 1 -maxdepth 1 -exec cp -a {} "$2"/ \;
}

# Build the new Bedrock tree in $1 from the new zip + the old data
build_bedrock_tree () { # STAGE_DIR
    local stage="$1" f packs pack pack_name
    unzip -o -q "$NEW_DIR/bedrock-server-$VERSION_NAME.zip" -d "$stage" || return 1

    echo "- Restore server data"
    for f in allowlist.json permissions.json server.properties; do
        if [ -f "$DATA_DIR/$f" ]; then
            cp -fP "$DATA_DIR/$f" "$stage/$f" || return 1
        else
            echo "[WARN] $f was not found in the old server. Using the default one."
        fi
    done
    if [ -d "$DATA_DIR/worlds" ]; then
        rm -rf "$stage/worlds"
        cp -a --reflink=auto "$DATA_DIR/worlds" "$stage/" || return 1
    else
        echo "[WARN] worlds directory was not found in the old server."
    fi

    # Custom packs: vanilla packs stay NEW, only packs missing in the new server are restored
    for packs in behavior_packs resource_packs; do
        [ -d "$DATA_DIR/$packs" ] || continue
        mkdir -p "$stage/$packs"
        for pack in "$DATA_DIR/$packs"/*; do
            [ -e "$pack" ] || continue
            pack_name=$(basename "$pack")
            if [ ! -e "$stage/$packs/$pack_name" ]; then
                cp -a "$pack" "$stage/$packs/" || return 1
                echo "  restored: $packs/$pack_name"
            fi
        done
    done
}

func_update () {
    local time backup_dir was_running=0 stage
    time=$(date "+%Y%m%d_%H%M%S")
    backup_dir="$MCSOC_BACKUP_ROOT/$CONTAINER_NAME/update/before_update_$time"
    [ -n "$VERSION_NAME" ] || die "VERSION_NAME is empty"

    echo "--- Start update ---"

    # 1. Stop the server (if running) and wait until it really stopped
    if server_running "$CONTAINER_NAME"; then
        was_running=1
        echo "- Stop Minecraft server"
        server_stop "$CONTAINER_NAME" "$BACKUP_ANNOUNCE_SECONDS" \
            || die "Minecraft server did not stop. Update aborted (nothing was changed)."
    fi

    restart_server () {
        if [ $was_running -eq 1 ]; then
            echo "- Restart Minecraft server"
            server_start "$CONTAINER_NAME"
        fi
    }

    # 2. Backup the current data on the host
    fix_perms_root "$DATA_DIR"
    echo "- Backup current server to $backup_dir"
    mkdir -p "$backup_dir"
    rotate_files "$MCSOC_BACKUP_ROOT/$CONTAINER_NAME/update" 'before_update_*' "$UPDATE_BACKUP_ROTATE" >/dev/null
    if ! cp -a --reflink=auto "$DATA_DIR/." "$backup_dir/" || [ -z "$(ls -A "$backup_dir")" ]; then
        restart_server
        die "Backup failed. Update aborted (nothing was changed)."
    fi

    fix_perms "$backup_dir"

    # 3. Replace the application
    echo "- Update server"
    if [ "$ED" = "java" ]; then
        rm -f "$DATA_DIR"/*.jar
        if ! cp "$NEW_DIR/server.jar" "$DATA_DIR/server.jar"; then
            echo "[ERROR] Failed to copy the new jar. Rolling back..."
            cp -a "$backup_dir"/*.jar "$DATA_DIR/"
            restart_server
            die "Rolled back to the previous version (backup: $backup_dir)"
        fi
    else
        stage=$(mktemp -d "$MCSOC_DATA_ROOT/.${CONTAINER_NAME}.update.XXXXXX")
        if ! build_bedrock_tree "$stage"; then
            rm -rf "$stage"
            restart_server
            die "Failed to build the new server (nothing was changed). Backup: $backup_dir"
        fi
        echo "$VERSION_NAME" > "$stage/version_info.txt"
        # swap contents: the old data is already safe in $backup_dir
        if ! replace_contents "$stage" "$DATA_DIR"; then
            echo "[ERROR] Replacing the server failed. Restoring the old data..."
            replace_contents "$backup_dir" "$DATA_DIR"
            rm -rf "$stage"
            restart_server
            die "Rolled back to the previous version (backup: $backup_dir)"
        fi
        rm -rf "$stage"
    fi

    fix_perms "$DATA_DIR"

    # 4. Version info (file + DB, only after everything succeeded)
    echo "- Add version info"
    write_line "$DATA_DIR/version_info.txt" "$VERSION_NAME"
    db "update container set VERSION = '$VERSION_NAME' where NAME = '$CONTAINER_NAME';"

    # 5. Logging updated time
    local log_dir="$MCSOC_LOG_DIR/$CONTAINER_NAME"
    mkdir -p "$log_dir"
    {
        echo "Updated application to $VERSION_NAME"
        echo "UPDATE TIME: $time"
    } > "$log_dir/app_update_$time.log"
    rotate_files "$log_dir" 'app_update_*.log' "$LOG_ROTATE" >/dev/null

    # 6. Restart Minecraft server
    restart_server

    echo "#################################"
    echo "      Update Completed !!"
    echo "  Old server backup: $backup_dir"
    echo "#################################"
}

case $MODE in
    -o ) func_online_download; func_update ;;
    -f ) func_local_repository; func_update ;;
    *  ) echo "Usage: $0 {-o NAME | -f NAME FILE_PATH}"; exit 1 ;;
esac

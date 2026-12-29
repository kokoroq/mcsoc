#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                      Create container
#
#   Usage: create_mcsoc.sh [java|be] FILE_PATH
#
#   - The container uses the SHARED runtime image (mcsoc/java, mcsoc/be)
#   - Minecraft data is placed on the HOST (/var/lib/mcsoc/data/NAME)
#     and bind-mounted, so the container can be removed / re-created
#     at any time without touching the data.
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

#--------------------------------------------------------------------#
# Arguments: edition and source file
#--------------------------------------------------------------------#
parse_args () {
    [ $# -eq 2 ] || die "Usage: mcsoc create [be|java] FILE_PATH"
    case "${1,,}" in
        java) ED="java"; EDITION_NAME="Java" ;;
        be)   ED="be";   EDITION_NAME="Bedrock" ;;
        *)    die "Invalid edition name (java / be)" ;;
    esac
    APP_PATH="$2"
    [ -f "$APP_PATH" ] || die "File not found: $APP_PATH"
    APP_NAME=$(basename "$APP_PATH")

    # A server application, or a MCSOC FULL backup?
    if   [ "$ED" = java ] && [[ $APP_NAME = *.jar ]];                   then KIND="app"
    elif [ "$ED" = be ]   && [[ $APP_NAME = bedrock-server-*.zip ]];    then KIND="app"
    elif [ "$ED" = java ] && [[ $APP_NAME = minecraft_java_*.tar.gz ]]; then KIND="backup"
    elif [ "$ED" = be ]   && [[ $APP_NAME = minecraft_be_*.tar.gz ]];   then KIND="backup"
    else die "Invalid application path for $EDITION_NAME Edition: $APP_NAME"
    fi
}

#--------------------------------------------------------------------#
# Questions
#--------------------------------------------------------------------#
ask_questions () {
    clear 2>/dev/null
    echo "========================================================================="
    echo "===                        Create container                           ==="
    echo "========================================================================="
    echo "Follow the instructions on the display"
    echo ""

    read -rp "[1] Enter container name (letters, digits, _) > " NAME
    valid_name "$NAME" || die "Invalid name. Use letters, digits and '_' only (start with a letter)."
    container_exists "$NAME" && die "Container '$NAME' already exists in MCSOC"
    [ "$(container_state "$NAME")" = "absent" ] || die "A Docker container named '$NAME' already exists"
    [ ! -e "$MCSOC_DATA_ROOT/$NAME" ] || die "Data directory already exists: $MCSOC_DATA_ROOT/$NAME"

    echo "-----"
    read -rp "[2] Enter the host port used by the server > " HOST_PORT
    [[ "$HOST_PORT" =~ ^[0-9]+$ ]] && [ "$HOST_PORT" -ge 1 ] && [ "$HOST_PORT" -le 65535 ] || die "Invalid port number"
    port_in_use "$HOST_PORT" && die "Port $HOST_PORT is already used by another MCSOC container"

    echo "-----"
    read -rp "[3] Do you want to enable the auto-start setting? [y/n] > " ans
    if [[ $ans = [yY]* ]]; then AUTOSTART="Enable"; RESTART_PARAM="unless-stopped"
    else AUTOSTART="Disable"; RESTART_PARAM="no"; fi

    echo "-----"
    read -rp "[4] Do you want to enable scheduled backup? [y/n] > " ans
    if [[ $ans = [yY]* ]]; then BACKUP="Enable"; else BACKUP="Disable"; fi

    echo "-----"
    read -rp "[5] Do you want to enable the scheduled container image update (OS / Java security updates, weekly)? [y/n] > " ans
    if [[ $ans = [yY]* ]]; then IMAGE_UPDATE="Enable"; else IMAGE_UPDATE="Disable"; fi

    JAVA_MEM=""
    if [ "$ED" = java ]; then
        echo "-----"
        read -rp "[6] Enter the amount of memory used by the server (e.g. 1024M) [1024M] > " JAVA_MEM
        JAVA_MEM="${JAVA_MEM:-1024M}"
        [[ "$JAVA_MEM" =~ ^[0-9]+[MmGg]$ ]] || die "Invalid memory size (e.g. 1024M, 2G)"
        JAVA_MEM="${JAVA_MEM^^}"
    fi

    detect_version
    confirm
}

detect_version () {
    VERSION_INFO=""
    if [ "$KIND" = "backup" ]; then
        VERSION_INFO="(read from the backup)"
        return
    fi
    if   [ "$ED" = be ];                           then VERSION_INFO=$(sed -nr 's/^bedrock-server-(.*)\.zip$/\1/p' <<<"$APP_NAME")
    elif [[ $APP_NAME = minecraft_server.*.jar ]]; then VERSION_INFO=$(sed -nr 's/^minecraft_server\.(.*)\.jar$/\1/p' <<<"$APP_NAME")
    fi
    if [ -z "$VERSION_INFO" ]; then
        echo "-----"
        read -rp "    Enter the Minecraft server version (optional) > " VERSION_INFO
    fi
    VERSION_INFO="${VERSION_INFO:-NO DATA}"
    valid_version "${VERSION_INFO// /_}" || die "Invalid version string"
}

confirm () {
    echo "-----"
    echo "Please make sure you have the correct information."
    echo ""
    echo "- Container name:   $NAME"
    echo "- Edition name:     $EDITION_NAME"
    echo "- Source:           $APP_NAME ($KIND)"
    echo "- Version:          $VERSION_INFO"
    echo "- Host port:        $HOST_PORT"
    echo "- Auto-start:       $AUTOSTART"
    echo "- Backup schedule:  $BACKUP"
    echo "- Image update:     $IMAGE_UPDATE"
    [ "$ED" = java ] && echo "- Amount memory:    $JAVA_MEM"
    echo "- Data directory:   $MCSOC_DATA_ROOT/$NAME"
    echo ""
    if [ "$ED" = java ]; then
        echo "NOTE: Creating a Java Edition server means you accept the Minecraft EULA"
        echo "      (https://aka.ms/MinecraftEULA)."
        echo ""
    fi
    read -rp "Okey? [y/n] > " ans
    [[ $ans = [yY]* ]] || { echo "Try again..."; exit 1; }
    echo "========================================================================="
}

#--------------------------------------------------------------------#
# Deploy
#--------------------------------------------------------------------#
rollback () {
    step ROLLBACK "Remove files created by this command"
    rm -rf "${MCSOC_DATA_ROOT:?}/$NAME" "${MCSOC_ARCHIVE:?}/$NAME"
    exit 1
}

deploy_data () {
    local data="$MCSOC_DATA_ROOT/$NAME" f
    step DEPLOY "Deployment server files"
    mkdir -p "$data" "$MCSOC_ARCHIVE/$NAME" || die "Cannot create directories"

    if [ "$KIND" = "app" ]; then
        if [ "$ED" = java ]; then cp "$APP_PATH" "$data/server.jar" || rollback
        else unzip -q "$APP_PATH" -d "$data" || rollback; fi
    else
        tar -xzf "$APP_PATH" -C "$data" --strip-components=1 --no-same-owner || rollback
        for f in version_info.txt be_version.txt java_version.txt; do
            if [ -s "$data/$f" ] && [ ! -L "$data/$f" ]; then VERSION_INFO=$(head -n 1 "$data/$f"); break; fi
        done
        [ "$VERSION_INFO" = "(read from the backup)" ] && VERSION_INFO="NO DATA"
        rm -f "$data/be_version.txt" "$data/java_version.txt"
        # read from the backup file = untrusted (it goes into SQL)
        valid_version_text "$VERSION_INFO" || { warn "Invalid version string in the backup"; VERSION_INFO="NO DATA"; }
    fi
    write_line "$data/version_info.txt" "$VERSION_INFO" || rollback

    if [ "$ED" = java ] && ! grep -q '^eula=true' "$data/eula.txt" 2>/dev/null; then
        write_line "$data/eula.txt" "eula=true" || rollback
    fi
    # The container runs as the service account; operators share the data by group
    fix_perms "$data"
}

register_container () {
    step ADD "Write settings"
    write_env "$NAME" "$ED" "$HOST_PORT" "$RESTART_PARAM" "$JAVA_MEM"
    mkdir -p "$MCSOC_LOG_DIR/$NAME" "$MCSOC_BACKUP_ROOT/$NAME/full" "$MCSOC_BACKUP_ROOT/$NAME/instant"
    fix_perms "$MCSOC_ARCHIVE/$NAME"

    # The DB row is needed first: mc_compose looks up the edition in it
    db "insert into container(NAME, EDITION, 'HOST PORT', VERSION, BACKUP, MEMORY, IMAGE_UPDATE)
        values('$NAME', '$EDITION_NAME', $HOST_PORT, '$VERSION_INFO', 'Disable', '${JAVA_MEM:-NO DATA}', '$IMAGE_UPDATE');" || rollback

    step COMPOSE "Create container"
    if ! mc_compose "$NAME" up --no-start; then
        db "delete from container where NAME = '$NAME';"
        rollback
    fi
    if [ "$BACKUP" = "Enable" ]; then
        step SET "Schedule backup"
        backup_schedule_enable "$NAME"
    fi
}

#--------------------------------------------------------------------#
# Main
#--------------------------------------------------------------------#
parse_args "$@"
ask_questions
ensure_image "$ED"
lock_container "$NAME"
deploy_data
register_container

echo "========================================================================="
step DONE "Created container"
echo "If you use the server, run 'mcsoc start $NAME' to start container"
echo "========================================================================="

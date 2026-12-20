#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                      Remove container
#
#   -rc NAME|all   Remove container(s). The Minecraft DATA is NOT deleted:
#                  it is moved to /var/lib/mcsoc/mcsoc_archive/old/
#                  (use "mcsoc cache-clear" to delete it for good)
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

remove_container () { # NAME
    local name="$1" time
    container_exists "$name" || die "Not exist container: $name"
    lock_container "$name"
    time=$(date "+%Y%m%d_%H%M%S")

    echo "----- Delete container '$name' -----"

    # Stop the Minecraft server gracefully, then remove the container
    step REMOVE "Delete container & network"
    server_stop "$name" "$BACKUP_ANNOUNCE_SECONDS"
    container_down "$name"

    # Make the data manageable by every operator (the server creates files with modes of its own)
    fix_perms_root "$MCSOC_DATA_ROOT/$name"

    # Move data & settings to the trash directory
    step MOVE "Server data & settings to trash directory"
    mkdir -p "$MCSOC_ARCHIVE/old"
    [ -d "$MCSOC_DATA_ROOT/$name" ] && mv "$MCSOC_DATA_ROOT/$name" "$MCSOC_ARCHIVE/old/${name}_data_$time"
    [ -d "$MCSOC_ARCHIVE/$name" ]   && mv "$MCSOC_ARCHIVE/$name"   "$MCSOC_ARCHIVE/old/${name}_conf_$time"

    # The backup schedule lives in the DB row: deleting the row cancels it
    step DELETE "Delete container information"
    db "delete from container where NAME = '$name';"

    echo "----------------------------"
    echo "Successfully remove container!"
    echo "(Server data is kept in $MCSOC_ARCHIVE/old/ until 'mcsoc cache-clear')"
}

remove_all () {
    local name ans
    echo "< ATTENTION! >"
    echo "This command will delete 'ALL' containers."
    read -rp "Do you really want to delete? [y/n] > " ans
    [[ $ans = [yY]* ]] || { echo "Abort delete container"; exit 0; }

    while read -r name; do
        [ -n "$name" ] && ( remove_container "$name" )
    done < <(container_names)
    echo "---------------------------------------------------------"
    echo "END TO DELETE ALL CONTAINER"
}

case $1 in
    -rc ) case "$2" in
              "")  die "Rerun with container name" ;;
              all) remove_all ;;
              *)   remove_container "$2" ;;
          esac ;;
    *   ) echo "Usage: $0 -rc NAME|all"; exit 1 ;;
esac

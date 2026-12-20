#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#            Repair the permissions of MCSOC files
#
#   Usage: fixperms_mcsoc.sh [NAME|all]
#
#   Every MCSOC file must be usable by all members of the 'mcsoc' group
#   (files 660, directories 2770, group mcsoc). The Minecraft server
#   creates files with modes of its own and they belong to the service
#   account, so this runs a throw-away root container to repair them.
#   Normally MCSOC does it by itself before it deletes, updates or backs up.
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

repair () { # LABEL PATH...
    local label="$1"; shift
    step FIX "$label"
    fix_perms_root "$@" || return 1
}

case "$1" in
    "" | all )
        repair "All MCSOC state, backups and logs" "$MCSOC_STATE_DIR" "$MCSOC_BACKUP_ROOT" "$MCSOC_LOG_DIR"
        ;;
    * )
        container_exists "$1" || die "Not exist container: $1"
        repair "Container '$1'" "$MCSOC_DATA_ROOT/$1" "$MCSOC_ARCHIVE/$1" "$MCSOC_BACKUP_ROOT/$1" "$MCSOC_LOG_DIR/$1"
        ;;
esac
step DONE "Permissions repaired"

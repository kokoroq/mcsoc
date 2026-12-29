#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#          Update the container software (shared images)
#
#   Usage: imageupdate_mcsoc.sh [--force]
#
#   Run by the scheduler once a week (see IMAGE_UPDATE_* in user.conf) and
#   by "mcsoc image update". For the editions used by containers whose
#   image update is enabled ("mcsoc set NAME imageupdate enable"):
#     1. look for OS package updates inside the CURRENT image
#        (the build is skipped when there is nothing to update)
#     2. rebuild the image without cache (--pull: newest base image too)
#     3. re-create the containers that are not on the newest image
#        (the players are warned; a running server is started again)
#     4. remove old dated image tags (IMAGE_KEEP in user.conf)
#   --force : rebuild even if no package update is pending
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

FORCE=0
[ "$1" = "--force" ] && FORCE=1

# Only one image update at a time
mkdir -p "$MCSOC_LOCK_DIR"
[ -L "$MCSOC_LOCK_DIR/_image_update.lock" ] && rm -f "$MCSOC_LOCK_DIR/_image_update.lock"
exec {IMG_LOCK_FD}>>"$MCSOC_LOCK_DIR/_image_update.lock" || die "Cannot open the lock file"
flock -n "$IMG_LOCK_FD" || die "Another image update is running"

enabled_editions () {
    db "select distinct EDITION from container where IMAGE_UPDATE = 'Enable';" | while read -r e; do
        case "$e" in Java) echo java ;; Bedrock) echo be ;; esac
    done
}

# Rebuild the image of one edition if the OS has updates
refresh_image () { # ED
    local ed="$1" pending
    if ! image_exists "$ed"; then
        step IMAGE "$ed: no image yet, building"
        build_image "$ed" --no-cache || warn "Build failed ($ed)"
        return 0
    fi
    if [ "$FORCE" -eq 1 ]; then
        step IMAGE "$ed: forced rebuild"
    else
        pending=$(image_pending_updates "$ed")
        if ! [[ "$pending" =~ ^[0-9]+$ ]]; then
            warn "$ed: could not check for updates (no network?). Skipped."
            return 0
        fi
        if [ "$pending" -eq 0 ]; then
            step IMAGE "$ed: up to date (no package updates)"
            return 0
        fi
        step IMAGE "$ed: $pending package update(s) available"
    fi
    # The old image stays in place if the build fails
    build_image "$ed" --no-cache || warn "Build failed ($ed): the old image is kept"
}

# Re-create the containers that are not on the newest image
recreate_behind () { # ED
    local ed="$1" latest name edname
    latest=$(image_id "$ed")
    [ -n "$latest" ] || return 0
    [ "$ed" = java ] && edname=Java || edname=Bedrock
    while read -r name; do
        [ -n "$name" ] || continue
        if [ "$(container_image_full_id "$name")" = "$latest" ]; then
            step SKIP "$name: already on the newest image"
            continue
        fi
        (
            lock_container "$name"
            echo "----- Update the image of '$name' -----"
            recreate_container "$name"
        ) || warn "Could not update '$name'"
    done < <(db "select NAME from container where IMAGE_UPDATE = 'Enable' and EDITION = '$edname' order by ID;")
}

#--------------------------------------------------------------------#
# Main
#--------------------------------------------------------------------#
editions=$(enabled_editions)
if [ -z "$editions" ]; then
    echo "No container has the image update enabled (mcsoc set NAME imageupdate enable)."
    exit 0
fi
for ed in $editions; do
    refresh_image "$ed"
    recreate_behind "$ed"
done
step PRUNE "Remove old images (keep $IMAGE_KEEP dated tags)"
prune_images
step DONE "Image update finished"

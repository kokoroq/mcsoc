#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                 Shared runtime image management
#
#   Usage: image_mcsoc.sh build [java|be|all] [--no-cache]
#          image_mcsoc.sh update [--force]
#          image_mcsoc.sh rm
#          image_mcsoc.sh ls
#
#   One image per edition is shared by ALL containers of that edition:
#       mcsoc/java:latest   mcsoc/be:latest   (+ dated tags, e.g. :20261121)
#   After building, apply it with:  mcsoc recreate NAME|all
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

image_build () {
    local target="${1:-all}"
    [ $# -gt 0 ] && shift
    case "$target" in
        java|be ) build_image "$target" "$@" || die "Build failed" ;;
        all )     build_image java "$@" || die "Build failed (java)"
                  build_image be   "$@" || die "Build failed (be)" ;;
        * )       die "Usage: mcsoc image build [java|be|all] [--no-cache]" ;;
    esac
    echo ""
    echo "Done. Containers keep running on the OLD image until you run:"
    echo "    mcsoc recreate NAME      (or: mcsoc recreate all)"
}

# Only MCSOC images are touched (never the other images of the host);
# Docker refuses to remove an image that a container uses, so those stay.
image_rm () {
    local img
    step DELETE "Delete unused MCSOC images"
    for img in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep "^${MCSOC_IMAGE_REPO}/"); do
        docker rmi "$img" >/dev/null 2>&1 && echo "  removed: $img"
    done
    echo "Done (images used by containers are kept)"
}

image_list () {
    local name
    echo "-----  MCSOC images  -----"
    docker images "$MCSOC_IMAGE_REPO/*" --format 'table {{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.CreatedSince}}\t{{.Size}}'
    echo ""
    echo "-----  Image used by each container  -----"
    while read -r name; do
        [ -n "$name" ] || continue
        printf '%-20s %s\n' "$name" "$(docker container inspect --format '{{.Config.Image}} ({{slice .Image 7 19}})' "$name" 2>/dev/null || echo 'no container')"
    done < <(container_names)
}

case "$1" in
    build ) shift; image_build "$@" ;;
    update ) shift; exec "$MCSOC_SCRIPTS/imageupdate_mcsoc.sh" "$@" ;;
    rm )    image_rm ;;
    ls )    image_list ;;
    * )     die "Usage: mcsoc image {build [java|be|all] [--no-cache] | update [--force] | rm | ls}" ;;
esac

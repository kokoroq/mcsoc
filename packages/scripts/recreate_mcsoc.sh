#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#           Re-create container(s) from the latest image
#
#   Usage: recreate_mcsoc.sh NAME|all
#
#   The Minecraft data is on the host, so it is not touched.
#   A container that was running is started again afterwards.
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

recreate_one () { # NAME
    container_exists "$1" || die "Not exist container: $1"
    lock_container "$1"
    echo "----- Re-create '$1' -----"
    recreate_container "$1"
}

case "$1" in
    "" ) die "Usage: mcsoc recreate NAME|all" ;;
    all )
        while read -r n; do
            [ -n "$n" ] && ( recreate_one "$n" )
        done < <(container_names)
        ;;
    * ) recreate_one "$1" ;;
esac

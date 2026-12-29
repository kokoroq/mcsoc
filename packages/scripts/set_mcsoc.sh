#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                  Change / show container settings
#
#   Usage: set_mcsoc.sh NAME                 show the settings
#          set_mcsoc.sh NAME mem SIZE        Java heap size (e.g. 2G, 1536M)
#          set_mcsoc.sh NAME port PORT       host port
#          set_mcsoc.sh NAME autostart yes|no
#          set_mcsoc.sh NAME backup enable|disable
#          set_mcsoc.sh NAME imageupdate enable|disable
#
#   mem / port are applied by re-creating the container (the server
#   restarts); autostart and backup are applied immediately.
########################################################################

# shellcheck source=../lib/mcsoc_docker.sh
source /opt/mcsoc/lib/mcsoc_docker.sh
mc_init

NAME="$1"; KEY="$2"; VALUE="$3"
[ -n "$NAME" ] || die "Usage: mcsoc set NAME [mem|port|autostart|backup VALUE]"
container_exists "$NAME" || die "Not exist container: $NAME"
[ -f "$(env_file "$NAME")" ] || die "'$NAME' was created by an older MCSOC. Run 'mcsoc migrate $NAME' first."
ED=$(edition_key "$NAME")

show_backup_times () {
    [ "$(container_field "$NAME" BACKUP)" = Enable ] || return 0
    echo "  FULL:       every $(full_slot_text "$(container_field "$NAME" FULL_SLOT)")"
    echo "  INSTANT:    daily $(instant_slot_text "$(container_field "$NAME" INSTANT_SLOT)")"
}

show_settings () {
    echo "Container:    $NAME ($(container_field "$NAME" EDITION))"
    echo "Host port:    $(env_get "$NAME" HOST_PORT)"
    [ "$ED" = java ] && echo "Memory:       $(env_get "$NAME" MS_JAVA_MEM)"
    echo "Auto-start:   $([ "$(env_get "$NAME" RESTART_PARAM)" = "no" ] && echo no || echo yes)"
    echo "Backup:       $(container_field "$NAME" BACKUP)"
    show_backup_times
    echo "Image update: $(container_field "$NAME" IMAGE_UPDATE)"
}

# Settings that live in the container definition need a re-create
apply_recreate () {
    local ans
    read -rp "Re-create the container now? (the Minecraft server restarts) [y/n] > " ans
    if [[ $ans = [yY]* ]]; then
        recreate_container "$NAME"
    else
        echo "Saved. It will be applied by the next 'mcsoc recreate $NAME'."
    fi
}

set_mem () {
    [ "$ED" = java ] || die "'mem' is only for Java Edition"
    [[ "$VALUE" =~ ^[0-9]+[MmGg]$ ]] || die "Invalid memory size (e.g. 1024M, 2G)"
    VALUE="${VALUE^^}"
    env_set "$NAME" MS_JAVA_MEM "$VALUE"
    db "update container set MEMORY = '$VALUE' where NAME = '$NAME';"
    step SET "Memory: $VALUE"
    apply_recreate
}

set_port () {
    [[ "$VALUE" =~ ^[0-9]+$ ]] && [ "$VALUE" -ge 1 ] && [ "$VALUE" -le 65535 ] || die "Invalid port number"
    [ "$VALUE" = "$(env_get "$NAME" HOST_PORT)" ] && { echo "Port is already $VALUE"; return 0; }
    port_in_use "$VALUE" && die "Port $VALUE is already used by another MCSOC container"
    env_set "$NAME" HOST_PORT "$VALUE"
    db "update container set \"HOST PORT\" = $VALUE where NAME = '$NAME';"
    step SET "Host port: $VALUE"
    apply_recreate
}

set_autostart () {
    local policy
    case "${VALUE,,}" in
        yes|y|enable)  policy="unless-stopped" ;;
        no|n|disable)  policy="no" ;;
        *) die "Usage: mcsoc set $NAME autostart yes|no" ;;
    esac
    env_set "$NAME" RESTART_PARAM "$policy"
    docker update --restart="$policy" "$NAME" >/dev/null 2>&1   # applied without re-creating
    step SET "Auto-start: $policy"
}

set_backup () {
    case "${VALUE,,}" in
        enable|yes|y)  backup_schedule_enable "$NAME";  step SET "Scheduled backup: Enable"; show_backup_times ;;
        disable|no|n)  backup_schedule_disable "$NAME"; step SET "Scheduled backup: Disable" ;;
        *) die "Usage: mcsoc set $NAME backup enable|disable" ;;
    esac
}

set_imageupdate () {
    case "${VALUE,,}" in
        enable|yes|y)  db "update container set IMAGE_UPDATE = 'Enable'  where NAME = '$NAME';"; step SET "Scheduled image update: Enable" ;;
        disable|no|n)  db "update container set IMAGE_UPDATE = 'Disable' where NAME = '$NAME';"; step SET "Scheduled image update: Disable" ;;
        *) die "Usage: mcsoc set $NAME imageupdate enable|disable" ;;
    esac
}

lock_container "$NAME"
case "$KEY" in
    "" )        show_settings ;;
    mem )       set_mem ;;
    port )      set_port ;;
    autostart ) set_autostart ;;
    backup )    set_backup ;;
    imageupdate ) set_imageupdate ;;
    * )         die "Unknown setting '$KEY'. Use: mem | port | autostart | backup | imageupdate" ;;
esac

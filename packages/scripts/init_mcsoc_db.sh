#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#              Create / migrate the MCSOC database
#
#   Usage: init_mcsoc_db.sh [--migrate-legacy]
#
#   Called by the package's postinst (as root). Safe to run repeatedly.
#   --migrate-legacy : upgrade from MCSOC < 1.2.0:
#       - import the backup slot counters from user.conf
#       - give existing scheduled containers a backup slot
#       - remove the old per-user crontab entries (replaced by /etc/cron.d/mcsoc)
########################################################################

# shellcheck source=../lib/mcsoc_common.sh
source /opt/mcsoc/lib/mcsoc_common.sh
umask 002

[ "$(id -u)" -eq 0 ] || die "Run as root"

#--------------------------------------------------------------------#
# Schema
#--------------------------------------------------------------------#
create_schema () {
    mkdir -p "$MCSOC_STATE_DIR"
    db 'create table if not exists container(ID INTEGER PRIMARY KEY, NAME TEXT UNIQUE, EDITION TEXT, "HOST PORT" INTEGER, VERSION TEXT DEFAULT "NO DATA", BACKUP TEXT, MEMORY TEXT DEFAULT "NO DATA", NOTE TEXT);'
    db 'create table if not exists state(KEY TEXT PRIMARY KEY, VALUE TEXT);'
    local col
    for col in FULL_SLOT INSTANT_SLOT; do
        [ "$(db "select count(*) from pragma_table_info('container') where name = '$col';")" -ge 1 ] \
            || db "alter table container add column $col INTEGER;"
    done
    # Scheduled image update. Existing containers stay "Disable": nothing restarts unannounced.
    [ "$(db "select count(*) from pragma_table_info('container') where name = 'IMAGE_UPDATE';")" -ge 1 ] \
        || db "alter table container add column IMAGE_UPDATE TEXT DEFAULT 'Disable';"
}

#--------------------------------------------------------------------#
# Migration from MCSOC < 1.2.0
#--------------------------------------------------------------------#
import_counters () {
    local key conf=/etc/mcsoc/.config/user.conf v
    for key in FULL:full_slot_next:FULL_BK_PROFILE INSTANT:instant_slot_next:INSTANT_BK_PROFILE; do
        IFS=: read -r _ state conf_key <<< "$key"
        [ -z "$(state_get "$state")" ] || continue
        v=$(grep -E "^$conf_key=" "$conf" 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '\r"')
        [[ "$v" =~ ^[0-9]+$ ]] && state_set "$state" "$v"
    done
}

assign_missing_slots () {
    local name
    while read -r name; do
        [ -n "$name" ] || continue
        step SLOT "Assign backup slot: $name"
        backup_schedule_enable "$name"
    done < <(db "select NAME from container where BACKUP = 'Enable' and (FULL_SLOT is null or INSTANT_SLOT is null);")
}

# Old releases put "mcsoc backup ..." lines in the crontab of whoever created
# the server. The dispatcher replaces them, so they would run the backup twice.
remove_legacy_cron () {
    local dir=/var/spool/cron/crontabs f user tmp
    [ -d "$dir" ] || return 0
    for f in "$dir"/*; do
        [ -f "$f" ] || continue
        user=$(basename "$f")
        crontab -l -u "$user" 2>/dev/null | grep -qE '/usr/bin/mcsoc backup (full|instant) ' || continue
        tmp=$(mktemp)
        crontab -l -u "$user" 2>/dev/null | grep -vE '/usr/bin/mcsoc backup (full|instant) ' > "$tmp"
        crontab -u "$user" "$tmp"
        rm -f "$tmp"
        step CRON "Removed old backup entries from the crontab of '$user'"
    done
    rm -f "$MCSOC_STATE_DIR/cron-profile.sqlite3"
}

#--------------------------------------------------------------------#
# Main
#--------------------------------------------------------------------#
create_schema
if [ "$1" = "--migrate-legacy" ]; then
    import_counters
    assign_missing_slots
    remove_legacy_cron
fi
chown "$MCSOC_USER:$MCSOC_GROUP" "$MCSOC_DB" 2>/dev/null
chmod 660 "$MCSOC_DB"

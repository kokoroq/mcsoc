#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                  Scheduled backup dispatcher
#
#   Run by /etc/cron.d/mcsoc every 10 minutes (as root). It reads the
#   backup slot of every container from the DB and starts the backups
#   that are due now. There are no per-user crontab entries.
#
#   Test hook: MCSOC_SCHEDULE_NOW="MINUTE HOUR WEEKDAY" overrides the clock.
########################################################################

# shellcheck source=../lib/mcsoc_common.sh
source /opt/mcsoc/lib/mcsoc_common.sh
mc_init

LOG="$MCSOC_LOG_DIR/scheduler.log"
mkdir -p "$MCSOC_LOG_DIR"
[ -L "$LOG" ] && rm -f "$LOG"     # runs as root: never write through a link

read -r NOW_MIN NOW_HOUR NOW_DOW <<< "${MCSOC_SCHEDULE_NOW:-$(date '+%-M %-H %u')}"

log () { echo "$(date '+%F %T') $*" >> "$LOG"; }

# due SLOT_FIELDS : true if "MINUTE HOUR WEEKDAY|*" is the current time
due () {
    local m h w
    read -r m h w <<< "$1"
    [ "$m" = "$NOW_MIN" ] && [ "$h" = "$NOW_HOUR" ] && { [ "$w" = "*" ] || [ "$w" = "$NOW_DOW" ]; }
}

run_backup () { # KIND NAME
    log "START $1 $2"
    if "$MCSOC_SCRIPTS/backup_mcsoc.sh" "$1" "$2" >> "$LOG" 2>&1; then
        log "OK    $1 $2"
    else
        log "FAIL  $1 $2"
    fi
}

while IFS='|' read -r name full_slot instant_slot; do
    [ -n "$name" ] || continue
    # the database is group-writable: check the values before root calculates with them
    valid_name "$name" || { log "ERROR invalid container name in the database"; continue; }
    valid_slot "$full_slot" "$SLOTS_FULL" || full_slot=""
    valid_slot "$instant_slot" "$SLOTS_INSTANT" || instant_slot=""
    if [ -n "$full_slot" ] && due "$(slot_full "$full_slot")"; then
        run_backup full "$name" &
    fi
    if [ -n "$instant_slot" ] && due "$(slot_instant "$instant_slot")"; then
        run_backup instant "$name" &
    fi
done < <(db -separator '|' "select NAME, ifnull(FULL_SLOT, ''), ifnull(INSTANT_SLOT, '') from container where BACKUP = 'Enable';")

# Weekly container image update (the script itself skips containers that did not enable it).
# user.conf may say "02" / "00": compare as numbers, not as text.
image_update_slot () { # prints "MINUTE HOUR WEEKDAY" or fails
    local w="$IMAGE_UPDATE_WEEKDAY" h="$IMAGE_UPDATE_HOUR" m="$IMAGE_UPDATE_MINUTE"
    [[ "$w" =~ ^[1-7]$ && "$h" =~ ^[0-9]{1,2}$ && "$m" =~ ^[0-9]{1,2}$ ]] || return 1
    h=$((10#$h)); m=$((10#$m))
    [ "$h" -le 23 ] && [ "$m" -le 59 ] && [ $((m % 10)) -eq 0 ] || return 1
    echo "$m $h $w"
}

if slot=$(image_update_slot); then
    if due "$slot"; then
        log "START image update"
        if "$MCSOC_SCRIPTS/imageupdate_mcsoc.sh" >> "$LOG" 2>&1; then log "OK    image update"; else log "FAIL  image update"; fi &
    fi
else
    log "ERROR IMAGE_UPDATE_WEEKDAY/HOUR/MINUTE in user.conf are invalid (weekday 1-7, hour 0-23, minute a multiple of 10)"
fi

wait

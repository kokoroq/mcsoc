#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                       MCSOC Script
#                 Show the backup schedule
#
#   Usage: showschedule_mcsoc.sh [NAME]
########################################################################

# shellcheck source=../lib/mcsoc_common.sh
source /opt/mcsoc/lib/mcsoc_common.sh
mc_init
export LC_ALL=C

[ -z "$1" ] || require_container "$1"

NOW=$(date +%s)
TODAY=$(date -d "@$NOW" +%F)
DOW=$(date -d "@$NOW" +%u)
HHMM=$((10#$(date -d "@$NOW" +%H%M)))

# next_run "MINUTE HOUR WEEKDAY|*" -> "Mon 01/04 06:00"
next_run () {
    local m h w days
    read -r m h w <<< "$1"
    if [ "$w" = "*" ]; then
        days=$(( h * 100 + m > HHMM ? 0 : 1 ))
    else
        days=$(( (w - DOW + 7) % 7 ))
        [ "$days" -eq 0 ] && [ $((h * 100 + m)) -le "$HHMM" ] && days=7
    fi
    date -d "$TODAY + $days days" "+%a %m/%d $(printf '%02d:%02d' "$h" "$m")"
}

row () { printf '%-20s %-11s %-17s %-9s %s\n' "$@"; }

echo ""
echo "Backup schedule   (host time: $(date -d "@$NOW" '+%a %m/%d %H:%M %Z'))"
echo ""
row "CONTAINER" "FULL/week" "  next FULL" "INSTANT" "  next INSTANT"
echo "---------------------------------------------------------------------------"
count=0
while IFS='|' read -r name backup full instant; do
    [ -n "$name" ] || continue
    [ -z "$1" ] || [ "$1" = "$name" ] || continue
    count=$((count + 1))
    if [ "$backup" != "Enable" ]; then
        row "$name" "disabled" "-" "disabled" "-"
        continue
    fi
    next_full="-"; next_instant="-"
    valid_slot "$full" "$SLOTS_FULL" && next_full=$(next_run "$(slot_full "$full")")
    valid_slot "$instant" "$SLOTS_INSTANT" && next_instant=$(next_run "$(slot_instant "$instant")")
    row "$name" "$(full_slot_text "$full")" "$next_full" "$(instant_slot_text "$instant")" "$next_instant"
done < <(db -separator '|' "select NAME, ifnull(BACKUP, ''), ifnull(FULL_SLOT, ''), ifnull(INSTANT_SLOT, '') from container order by ID;")
[ "$count" -gt 0 ] || echo "(no containers)"
echo ""
echo "FULL: weekly, the server stops.  INSTANT: daily, only while the container runs."
echo "Kept: FULL $FULL_BACKUP_ROTATE files, INSTANT $INSTANT_BACKUP_ROTATE files.  Change: mcsoc set NAME backup enable|disable"

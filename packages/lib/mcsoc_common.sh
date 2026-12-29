# shellcheck shell=bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#                  MCSOC common library (source only)
#
#   Paths, logging, access control, database, locking, scheduling
#   rules and per-server settings. No Docker dependency here.
########################################################################
# shellcheck disable=SC2034  # variables are used by the files that source this one

#--------------------------------------------------------------------#
# Paths / identity
#--------------------------------------------------------------------#
MCSOC_HOME="/opt/mcsoc"
MCSOC_LIB="$MCSOC_HOME/lib"
MCSOC_SCRIPTS="$MCSOC_HOME/scripts"
MCSOC_DOCKER_DIR="$MCSOC_HOME/docker"            # shared image + compose templates
MCSOC_VERSION_FILE="$MCSOC_HOME/VERSION"         # generated at package build time

MCSOC_USER="mcsoc"                               # service account: runs the containers
MCSOC_GROUP="mcsoc"                              # users allowed to operate MCSOC

MCSOC_STATE_DIR="/var/lib/mcsoc"
MCSOC_DB="$MCSOC_STATE_DIR/mcsoc.sqlite3"
MCSOC_ARCHIVE="$MCSOC_STATE_DIR/mcsoc_archive"   # per-server settings (.env); old/ = trash
MCSOC_DATA_ROOT="$MCSOC_STATE_DIR/data"          # per-server Minecraft data (bind mount)
MCSOC_LOCK_DIR="$MCSOC_STATE_DIR/locks"
MCSOC_LOG_DIR="/var/log/mcsoc"
MCSOC_BACKUP_ROOT="/backup/ms"
MCSOC_IMAGE_REPO="mcsoc"                         # images: mcsoc/java, mcsoc/be

#--------------------------------------------------------------------#
# User settings (/etc/mcsoc/.config/user.conf) with defaults
#--------------------------------------------------------------------#
FULL_BACKUP_ROTATE=5
INSTANT_BACKUP_ROTATE=7
LOG_ROTATE=50
STOP_ANNOUNCE_SECONDS=20
BACKUP_ANNOUNCE_SECONDS=10
UPDATE_BACKUP_ROTATE=3
# Scheduled container image update (weekday 1=Mon..7=Sun; minute must be a multiple of 10)
IMAGE_UPDATE_WEEKDAY=7
IMAGE_UPDATE_HOUR=2
IMAGE_UPDATE_MINUTE=0
IMAGE_KEEP=3

# SECURITY: the settings files are writable by the 'mcsoc' group and are read by
# root (cron). They are therefore PARSED as data and never sourced/executed.
conf_get () { # FILE KEY : print the value of the last "KEY=value" line; fails if there is none
    local line v="" found=1
    [ -r "$1" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"
        [[ "$line" =~ ^[[:space:]]*$2=(.*)$ ]] || continue
        v="${BASH_REMATCH[1]}"; found=0
        if   [[ "$v" =~ ^\"([^\"]*)\" ]]; then v="${BASH_REMATCH[1]}"
        elif [[ "$v" =~ ^\'([^\']*)\' ]]; then v="${BASH_REMATCH[1]}"
        else v="${v%%[[:space:]]*}"
        fi
    done < "$1"
    [ $found -eq 0 ] && printf '%s\n' "$v"
}

load_user_conf () {
    local f=/etc/mcsoc/.config/user.conf key v
    for key in FULL_BACKUP_ROTATE INSTANT_BACKUP_ROTATE LOG_ROTATE STOP_ANNOUNCE_SECONDS \
               BACKUP_ANNOUNCE_SECONDS UPDATE_BACKUP_ROTATE IMAGE_KEEP; do
        v=$(conf_get "$f" "$key") || continue
        if [[ "$v" =~ ^[0-9]{1,6}$ ]]; then printf -v "$key" '%d' "$((10#$v))"
        else echo "[WARN]  $f: $key is not a number. Using ${!key}." >&2
        fi
    done
    # validated by the scheduler (which reports invalid values)
    for key in IMAGE_UPDATE_WEEKDAY IMAGE_UPDATE_HOUR IMAGE_UPDATE_MINUTE; do
        v=$(conf_get "$f" "$key") && printf -v "$key" '%s' "$v"
    done
    return 0
}
load_user_conf

#--------------------------------------------------------------------#
# Messages
#--------------------------------------------------------------------#
die  () { echo "[ERROR] $*" >&2; mc_log ERROR "$*"; exit 1; }
warn () { echo "[WARN]  $*" >&2; }
step () { printf '%-10s %s\n' "[$1]" "$2"; }       # step TAG "message"

#--------------------------------------------------------------------#
# Operation log of MCSOC itself (/var/log/mcsoc/mcsoc.log, logrotate)
# Never fails the caller. Control characters are removed (log forging).
#--------------------------------------------------------------------#
MCSOC_LOG_FILE="$MCSOC_LOG_DIR/mcsoc.log"

mc_log () { # LEVEL MESSAGE
    local level="$1" user msg
    shift
    [ -d "$MCSOC_LOG_DIR" ] && [ ! -L "$MCSOC_LOG_FILE" ] || return 0
    user=$(id -un 2>/dev/null)
    [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "$user" ] && user="$user(sudo:$SUDO_USER)"
    msg="${*//[[:cntrl:]]/ }"
    { ( umask 007; printf '%s %-5s user=%s pid=%s %s\n' "$(date '+%F %T')" "$level" \
            "${user//[[:cntrl:][:space:]]/}" "$$" "$msg" >> "$MCSOC_LOG_FILE" ); } 2>/dev/null
    return 0
}

# Replace FILE by one line of TEXT without following a symbolic link. The data
# directory is writable by the Minecraft server, and root writes into it too.
write_line () { # FILE TEXT
    local tmp
    tmp=$(mktemp "$(dirname "$1")/.mcsoc.XXXXXX") || return 1
    printf '%s\n' "$2" > "$tmp" && chmod 660 "$tmp" && mv -fT "$tmp" "$1" && return 0
    rm -f "$tmp"
    return 1
}

# The ONLY place where the version is read: written by debian/rules from
# debian/changelog when the package is built.
mc_version () { cat "$MCSOC_VERSION_FILE" 2>/dev/null || echo "unknown"; }

#--------------------------------------------------------------------#
# Access control: root, or a member of the 'mcsoc' group
#--------------------------------------------------------------------#
mc_require_access () {
    local g
    [ "$(id -u)" -eq 0 ] && return 0
    for g in $(id -nG); do
        [ "$g" = "$MCSOC_GROUP" ] && return 0
    done
    {
        echo "[ERROR] Permission denied."
        echo "        MCSOC can be run only by root or by members of the '$MCSOC_GROUP' group."
        echo "        Ask an administrator to run:  sudo usermod -aG $MCSOC_GROUP,docker $(id -un)"
        echo "        then log in again (or run 'newgrp $MCSOC_GROUP')."
    } >&2
    exit 1
}

# Every executable script starts with: source <lib>; mc_init
# Everything MCSOC creates is usable by the whole 'mcsoc' group and by nobody else
# (several operators share the data, and the container runs as the service account,
# not as the operator): files 660, directories 2770.
mc_init () {
    mc_require_access
    umask 007
}

# Make PATH usable by the group (best effort: only the owner can chmod; for files
# owned by the service account use fix_perms_root in mcsoc_docker.sh)
fix_perms () {
    if [ "$(id -u)" -eq 0 ]; then
        chown -R "$MCSOC_USER:$MCSOC_GROUP" "$1" 2>/dev/null
    else
        chgrp -R "$MCSOC_GROUP" "$1" 2>/dev/null
    fi
    chmod -R g+rwX,o-rwx "$1" 2>/dev/null
    find "$1" -type d -exec chmod g+s {} + 2>/dev/null
    return 0
}

#--------------------------------------------------------------------#
# Names / database
#--------------------------------------------------------------------#
# Container names are used in SQL, paths and Docker names: keep them strict.
valid_name    () { [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_]{0,62}$ ]]; }
valid_version () { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]; }
valid_version_text () { [[ "$1" =~ ^[A-Za-z0-9._\ -]{1,64}$ ]]; }   # also "NO DATA"

db () { sqlite3 "$MCSOC_DB" "$@"; }

container_exists () {
    valid_name "$1" || return 1
    [ "$(db "select count(*) from container where NAME = '$1';")" -ge 1 ]
}

container_names () { db "select NAME from container order by ID;"; }

# Stop unless NAME is exactly (case sensitive) a container registered in the DB
require_container () { # NAME
    local names hint
    names=$(container_names) || die "Cannot read the MCSOC database: $MCSOC_DB"
    valid_name "$1" && grep -qxF -- "$1" <<< "$names" && return 0
    hint=$(grep -ixF -- "$1" <<< "$names" | head -n 1)
    [ -n "$hint" ] && echo "        Did you mean '$hint'? (names are case sensitive)" >&2
    echo "        Registered containers: $(paste -sd' ' <<< "${names:-(none)}")" >&2
    die "Container name '$1' is not in the MCSOC database"
}

# container_field NAME COLUMN
container_field () { db "select \"$2\" from container where NAME = '$1';"; }

# java | be
edition_key () {
    case "$(container_field "$1" EDITION)" in
        Java)    echo "java" ;;
        Bedrock) echo "be" ;;
        *)       return 1 ;;
    esac
}

port_in_use () { [ "$(db "select count(*) from container where \"HOST PORT\" = $1;")" -ge 1 ]; }

state_get () { db "select VALUE from state where KEY = '$1';"; }
state_set () { db "insert into state(KEY, VALUE) values('$1', '$2') on conflict(KEY) do update set VALUE = excluded.VALUE;"; }

#--------------------------------------------------------------------#
# Locking: one operation at a time per container
#--------------------------------------------------------------------#
lock_container () {
    mkdir -p "$MCSOC_LOCK_DIR"
    # never truncate and never follow a link: the directory is group-writable
    [ -L "$MCSOC_LOCK_DIR/$1.lock" ] && rm -f "$MCSOC_LOCK_DIR/$1.lock"
    exec {MC_LOCK_FD}>>"$MCSOC_LOCK_DIR/$1.lock" || die "Cannot open the lock file for '$1'"
    flock -n "$MC_LOCK_FD" || die "Another MCSOC operation is running for '$1'. Try again later."
}

#--------------------------------------------------------------------#
# Backup schedule (the cron entry is ONE static line: schedule_mcsoc.sh)
#   FULL    49 slots : each weekday x (06:00 .. 06:50 every 10 min, 07:00)
#   INSTANT 18 slots : every day, 03:00 .. 05:50 every 10 min
#--------------------------------------------------------------------#
SLOTS_FULL=49
SLOTS_INSTANT=18

slot_full () {      # SLOT -> "MINUTE HOUR WEEKDAY(1=Mon..7=Sun)"
    local n=$(( $1 - 1 )) k
    k=$(( n % 7 ))
    if [ "$k" -le 5 ]; then echo "$(( k * 10 )) 6 $(( n / 7 + 1 ))"; else echo "0 7 $(( n / 7 + 1 ))"; fi
}
slot_instant () {   # SLOT -> "MINUTE HOUR *"
    local n=$(( $1 - 1 ))
    echo "$(( (n % 6) * 10 )) $(( 3 + n / 6 )) *"
}

valid_slot () { [[ "$1" =~ ^[1-9][0-9]?$ ]] && [ "$1" -le "$2" ]; }   # SLOT MAX

DAY_NAMES=(- Mon Tue Wed Thu Fri Sat Sun)

# Human readable times. SLOT -> "Mon 06:00" / "03:10" ("-" = none)
full_slot_text () {
    local m h w
    valid_slot "$1" "$SLOTS_FULL" || { echo "-"; return; }
    read -r m h w <<< "$(slot_full "$1")"
    printf '%s %02d:%02d\n' "${DAY_NAMES[$w]}" "$h" "$m"
}
instant_slot_text () {
    local m h w
    valid_slot "$1" "$SLOTS_INSTANT" || { echo "-"; return; }
    read -r m h w <<< "$(slot_instant "$1")"
    printf '%02d:%02d\n' "$h" "$m"
}

# next_slot STATE_KEY MAX : print the slot to use, then advance the counter (round robin)
next_slot () {
    local cur; cur=$(state_get "$1")
    [[ "$cur" =~ ^[0-9]+$ ]] && [ "$cur" -ge 1 ] && [ "$cur" -le "$2" ] || cur=1
    echo "$cur"
    state_set "$1" $(( cur % $2 + 1 ))
}

# Give NAME a backup slot of each kind and enable scheduled backup
backup_schedule_enable () {
    local f i
    f=$(next_slot full_slot_next    "$SLOTS_FULL")
    i=$(next_slot instant_slot_next "$SLOTS_INSTANT")
    db "update container set BACKUP = 'Enable', FULL_SLOT = $f, INSTANT_SLOT = $i where NAME = '$1';"
}
backup_schedule_disable () {
    db "update container set BACKUP = 'Disable', FULL_SLOT = NULL, INSTANT_SLOT = NULL where NAME = '$1';"
}

#--------------------------------------------------------------------#
# Time zone
valid_timezone () { [[ "$1" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]]; }

# IANA name of the host's time zone (/etc/localtime is what the host really uses;
# /etc/timezone can be stale and does not exist on RHEL). Falls back to UTC.
# shellcheck disable=SC2120  # the paths are only given by the tests
host_timezone () { # [LOCALTIME_PATH] [TIMEZONE_FILE]
    local tz="" target
    target=$(readlink -f "${1:-/etc/localtime}" 2>/dev/null)
    if [[ "$target" = */zoneinfo/* ]]; then tz="${target##*/zoneinfo/}"
    else read -r tz 2>/dev/null < "${2:-/etc/timezone}"
    fi
    valid_timezone "$tz" || tz="UTC"
    echo "$tz"
}

# Time zone of a container: MCSOC_TZ of its .env if set, otherwise the host's
container_timezone () { # NAME
    local tz; tz=$(env_get "$1" MCSOC_TZ)
    valid_timezone "$tz" && echo "$tz" || host_timezone
}

# Per-server settings file (.env, read by docker compose)
#--------------------------------------------------------------------#
env_file () { echo "$MCSOC_ARCHIVE/$1/.env"; }

env_get () { # NAME KEY   (old 1.1.x files have CRLF line endings)
    grep -E "^$2=" "$(env_file "$1")" 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '\r"'
}

env_set () { # NAME KEY VALUE : replace or append (VALUE must be validated by the caller)
    local f; f=$(env_file "$1")
    if grep -qE "^$2=" "$f"; then sed -i -E "s|^$2=.*|$2=$3|" "$f"; else echo "$2=$3" >> "$f"; fi
}

# write_env NAME EDITION(java|be) HOST_PORT RESTART_PARAM JAVA_MEM(or "")
write_env () {
    local name="$1" ed="$2" port="$3" restart="$4" mem="$5" uid gid
    uid=$(id -u "$MCSOC_USER" 2>/dev/null) || die "Service account '$MCSOC_USER' not found (reinstall the package)"
    gid=$(id -g "$MCSOC_USER")
    mkdir -p "$MCSOC_ARCHIVE/$name"
    {
        echo "# MCSOC settings for container '$name' (use 'mcsoc set' to change)"
        echo "COMPOSE_PROJECT_NAME=pj-$name"
        echo "CONTAINER_NAME=$name"
        echo "HOST_PORT=$port"
        echo "RESTART_PARAM=$restart"
        echo "MCSOC_IMAGE=$MCSOC_IMAGE_REPO/$ed:latest"
        echo "MCSOC_UID=$uid"
        echo "MCSOC_GID=$gid"
        echo "HOST_DATA_DIR=$MCSOC_DATA_ROOT/$name"
        [ -n "$mem" ] && echo "MS_JAVA_MEM=$mem"
    } > "$(env_file "$name")"
}

#--------------------------------------------------------------------#
# Files
#--------------------------------------------------------------------#
# rotate_files DIR GLOB KEEP : delete the oldest files/directories so that at most KEEP remain
rotate_files () {
    local files=()
    # $2 is a glob on purpose
    # shellcheck disable=SC2086
    mapfile -t files < <(ls -1tr "$1"/$2 2>/dev/null)
    while [ "${#files[@]}" -gt "$3" ]; do
        rm -rf -- "${files[0]}"
        files=("${files[@]:1}")
    done
    echo "${#files[@]}"
}

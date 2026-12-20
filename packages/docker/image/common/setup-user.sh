#!/bin/sh
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq. Released under the MIT License.
#
#       Create the user "mcsoc" inside the image (runs at build time)
#
#   Usage: setup-user.sh UID GID
#
#   UID/GID are those of the "mcsoc" service account of the HOST, so the files
#   of the bind-mounted data belong to the same user inside and outside the
#   container. If the base image already uses that uid / gid / name for
#   something else (the Ubuntu images have a user "ubuntu" with 1000), it is
#   moved out of the way.
#
#   SETUP_ROOT=DIR  works on DIR/etc instead of / (used by the tests)
########################################################################
set -eu

NAME=mcsoc
UID_WANTED="${1:?usage: setup-user.sh UID GID}"
GID_WANTED="${2:?usage: setup-user.sh UID GID}"
ROOT="${SETUP_ROOT:-}"

case "$UID_WANTED$GID_WANTED" in *[!0-9]*) echo "uid/gid must be numbers" >&2; exit 1 ;; esac
[ "$UID_WANTED" -gt 0 ] && [ "$GID_WANTED" -gt 0 ] || { echo "uid/gid must not be 0" >&2; exit 1; }

R=""
[ -n "$ROOT" ] && R="--root $ROOT"
passwd="$ROOT/etc/passwd"
group="$ROOT/etc/group"

# shellcheck disable=SC2086  # $R is "--root DIR" or empty on purpose
{
    # 1. Anything else that owns the uid, or is called "mcsoc": remove the user
    awk -F: -v id="$UID_WANTED" -v n="$NAME" '$3 == id || $1 == n { print $1 }' "$passwd" | while read -r u; do
        userdel $R "$u"
    done

    # 2. The gid: reuse (rename) the group that already has it, else create it
    #    (a group that is the primary group of another user cannot be deleted)
    old_gname=$(awk -F: -v id="$GID_WANTED" '$3 == id { print $1 }' "$group" | head -n 1)
    named_gid=$(awk -F: -v n="$NAME" '$1 == n { print $3 }' "$group" | head -n 1)
    if [ -n "$named_gid" ] && [ "$named_gid" != "$GID_WANTED" ]; then
        # a group "mcsoc" with another gid: move it
        if [ -n "$old_gname" ]; then groupdel $R "$NAME"; else groupmod $R -g "$GID_WANTED" "$NAME"; fi
    fi
    if [ -n "$old_gname" ] && [ "$old_gname" != "$NAME" ]; then
        groupmod $R -n "$NAME" "$old_gname"
    elif [ -z "$old_gname" ] && ! awk -F: -v n="$NAME" '$1 == n { f = 1 } END { exit !f }' "$group"; then
        groupadd $R -g "$GID_WANTED" "$NAME"
    fi

    # 3. The user (home: tmux, Java and the shell write there)
    useradd $R -u "$UID_WANTED" -g "$GID_WANTED" -m -d /home/$NAME -s /bin/bash -c "MCSOC server user" "$NAME"
}
chmod 0750 "$ROOT/home/$NAME"

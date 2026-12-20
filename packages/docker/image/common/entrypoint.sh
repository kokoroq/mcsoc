#!/bin/bash
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
#                Container entrypoint (PID 1 child of tini)
#
#  - creates the tmux session "MCSV" (console of the server)
#  - starts the Minecraft server (unless MCSOC_AUTOSTART=0)
#  - on SIGTERM (docker stop / host shutdown) stops the server
#    gracefully so the world is saved before the container exits
########################################################################
set -u

# Files created by the server must be usable by the host group "mcsoc" (several
# operators share the data on the host) and by nobody else.
umask 0007

: "${MCSOC_DATA_DIR:?MCSOC_DATA_DIR is not set}"
cd "$MCSOC_DATA_DIR" || { echo "[mcsoc] cannot cd to $MCSOC_DATA_DIR" >&2; exit 1; }

on_term () {
    echo "[mcsoc] termination signal received: stopping the Minecraft server..."
    mcsoc-ctl stop 0
    tmux kill-server 2>/dev/null
    exit 0
}
trap on_term TERM INT

tmux new-session -d -s MCSV -c "$MCSOC_DATA_DIR"

if [ "${MCSOC_AUTOSTART:-1}" = "1" ]; then
    mcsoc-ctl start || echo "[mcsoc] the server was not started (see messages above)" >&2
fi

# Wait forever; `wait` is interrupted immediately by the trapped signals.
sleep infinity &
wait $!

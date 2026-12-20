#!/bin/bash
# Test helper: does, as root, what a real "docker run --user 0" container would do for the
# fake docker (which itself runs as an ordinary operator). Started by the test runners.
FD="${FAKE_DOCKER_DIR:-/tmp/fd}"
mkdir -p "$FD/rootreq"; chmod 777 "$FD/rootreq"
while true; do
    for req in "$FD"/rootreq/*.req; do
        [ -f "$req" ] || continue
        mapfile -t a < "$req"; id="${req%.req}"; rc=0
        case "${a[0]}" in
            fixperms)   chgrp -R "${a[2]}" "${a[1]}" && chmod -R g+rwX,o-rwx "${a[1]}" && find "${a[1]}" -type d -exec chmod g+s {} + || rc=1 ;;
            copyvol)    cp -a "${a[1]}/." "${a[2]}/" && chown -R "${a[3]}" "${a[2]}" && chmod -R g+rwX,o-rwx "${a[2]}" && find "${a[2]}" -type d -exec chmod g+s {} + || rc=1 ;;
            *)          rc=1 ;;
        esac
        rm -f "$req"; echo "$rc" > "$id.done"; chmod 666 "$id.done"
    done
    sleep 0.05
done

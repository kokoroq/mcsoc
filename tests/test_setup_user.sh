#!/bin/bash
########################################################################
# Unit test of image/common/setup-user.sh on a fake root file system
# (the Dockerfile cannot be built without Docker). Run as root.
########################################################################
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
SCRIPT="$HERE/../packages/docker/image/common/setup-user.sh"
[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }

new_root () { # prints the fake root; $1 = extra passwd lines, $2 = extra group lines
    local r; r=$(mktemp -d)
    mkdir -p "$r"/etc/skel "$r"/home "$r"/var/mail
    printf 'root:x:0:0:root:/root:/bin/bash\nnobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin\n%b' "$1" > "$r/etc/passwd"
    printf 'root:x:0:\nnogroup:x:65534:\n%b' "$2" > "$r/etc/group"
    : > "$r/etc/shadow"; : > "$r/etc/gshadow"; chmod 600 "$r/etc/shadow" "$r/etc/gshadow"
    echo "$r"
}
run () { SETUP_ROOT="$1" sh "$SCRIPT" "$2" "$3"; }
field () { awk -F: -v k="$2" -v c="$3" '$1 == k { print $c }' "$1"; }

section "plain image: the user is created with the host ids"
R=$(new_root "" "")
run "$R" 998 997 >/dev/null 2>&1
check "user mcsoc has uid 998"                 test "$(field "$R/etc/passwd" mcsoc 3)" = 998
check "primary group is gid 997"               test "$(field "$R/etc/passwd" mcsoc 4)" = 997
check "group mcsoc has gid 997"                test "$(field "$R/etc/group" mcsoc 3)" = 997
check "home exists and is 750"                 test "$(stat -c %a "$R/home/mcsoc")" = 750
check "login shell is bash"                    test "$(field "$R/etc/passwd" mcsoc 7)" = /bin/bash

section "the Ubuntu base image: user 'ubuntu' already has 1000:1000"
R=$(new_root 'ubuntu:x:1000:1000:Ubuntu:/home/ubuntu:/bin/bash\n' 'ubuntu:x:1000:\n')
run "$R" 1000 1000 >/dev/null 2>&1
check "mcsoc took uid 1000"                    test "$(field "$R/etc/passwd" mcsoc 3)" = 1000
check "the old 'ubuntu' user is gone"          test -z "$(field "$R/etc/passwd" ubuntu 1)"
check "the group with gid 1000 is now 'mcsoc'" test "$(field "$R/etc/group" mcsoc 3)" = 1000
check "no 'ubuntu' group left"                 test -z "$(field "$R/etc/group" ubuntu 1)"

section "gid used as the primary group of ANOTHER user (cannot be deleted)"
R=$(new_root 'other:x:2000:998:o:/home/other:/bin/sh\n' 'staff:x:998:\n')
run "$R" 997 998 >/dev/null 2>&1; rc=$?
check "script succeeds"                        test $rc -eq 0
check "mcsoc user has gid 998"                 test "$(field "$R/etc/passwd" mcsoc 4)" = 998
check "the group was reused and renamed"       test "$(field "$R/etc/group" mcsoc 3)" = 998
check "the other user keeps working (same gid)" test "$(field "$R/etc/passwd" other 4)" = 998

section "a leftover user/group named mcsoc with other ids"
R=$(new_root 'mcsoc:x:555:555:old:/home/mcsoc:/bin/sh\n' 'mcsoc:x:555:\n')
run "$R" 998 997 >/dev/null 2>&1
check "uid moved to 998"                       test "$(field "$R/etc/passwd" mcsoc 3)" = 998
check "gid moved to 997"                       test "$(field "$R/etc/group" mcsoc 3)" = 997
check "exactly one mcsoc user"                 test "$(grep -c '^mcsoc:' "$R/etc/passwd")" = 1
check "exactly one mcsoc group"                test "$(grep -c '^mcsoc:' "$R/etc/group")" = 1

section "running it twice is harmless"
run "$R" 998 997 >/dev/null 2>&1; rc=$?
check "second run succeeds"                    test $rc -eq 0
check "still exactly one mcsoc user"           test "$(grep -c '^mcsoc:' "$R/etc/passwd")" = 1

section "bad input is refused"
check_not "uid 0 refused"                      sh "$SCRIPT" 0 998
check_not "non-numeric refused"                sh "$SCRIPT" abc 998
check_not "missing args refused"               sh "$SCRIPT"

summary

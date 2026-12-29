#!/bin/bash
########################################################################
# MCSOC regression tests (no real Docker needed: tests/shim/docker)
#
#   Run as root, on a DISPOSABLE machine/container, after installing the
#   package:      dpkg -i --force-depends mcsoc_X.X.X-1_all.deb
#                 sudo tests/run_tests.sh
#
#   It creates the users testop / testop2 / outsider and test servers
#   (names start with "t_") and removes the servers when it finishes.
########################################################################

HERE="$(cd "$(dirname "$0")" && pwd)"
export FAKE_DOCKER_DIR=/tmp/fd
# shellcheck source=lib.sh
source "$HERE/lib.sh"

[ "$(id -u)" -eq 0 ] || { echo "run as root"; exit 1; }
[ -x /usr/bin/mcsoc ] || { echo "mcsoc is not installed"; exit 1; }

# Run a command as root / as another user, with the fake docker first in PATH
rootrun () { env PATH="$HERE/shim:/usr/bin:/bin:/usr/sbin:/sbin" "$@"; }
as () { local u="$1"; shift; runuser -u "$u" -- env PATH="$HERE/shim:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb "$@"; }
sql () { sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 "$@"; }

for u in testop testop2 outsider; do id "$u" >/dev/null 2>&1 || useradd -m "$u"; done
usermod -aG mcsoc,docker testop
usermod -aG mcsoc,docker testop2
gpasswd -d outsider mcsoc >/dev/null 2>&1

# --- fixtures
PK=/tmp/mcsoc_test_pk; rm -rf $PK /tmp/fd; mkdir -p $PK/bds /tmp/fd; chmod 755 $PK; chmod 777 /tmp/fd
sql "delete from container where NAME like 't\\_%' escape '\\'"
rm -rf /backup/ms/t_* /var/lib/mcsoc/data/t_* /var/lib/mcsoc/mcsoc_archive/t_* /var/lib/mcsoc/mcsoc_archive/old/t_* /var/log/mcsoc/t_* /var/log/mcsoc/scheduler.log
echo jar1 > $PK/minecraft_server.1.21.4.jar; echo jar2 > $PK/minecraft_server.1.21.5.jar
( cd $PK/bds && printf '#!/bin/sh\n' > bedrock_server && chmod +x bedrock_server && echo "motd=old" > server.properties && mkdir -p behavior_packs/vanilla && zip -qr ../bedrock-server-1.21.50.zip . )
rm -rf $PK/bds; mkdir -p $PK/bds; ( cd $PK/bds && printf '#!/bin/sh\n#new\n' > bedrock_server && chmod +x bedrock_server && echo "motd=NEWDEFAULT" > server.properties && mkdir -p behavior_packs/vanilla && zip -qr ../bedrock-server-1.21.60.zip . )
chmod -R a+rX $PK
"$HERE/shim/root-agent.sh" & AGENT_PID=$!
trap 'kill $AGENT_PID 2>/dev/null' EXIT

# Simulate what the container's Minecraft process leaves behind: it runs as the service
# account and creates files with MODES OF ITS OWN (LevelDB: directories 0755, files 0644),
# plus a file that is private to the service account (0600).
container_writes () { # NAME
    runuser -u mcsoc -- sh -c "umask 007; d=/var/lib/mcsoc/data/$1; mkdir -p \$d/worlds/MyWorld/db \$d/world; echo L > \$d/world/level.dat; echo W > \$d/worlds/MyWorld/db/000005.ldb; echo prop > \$d/worlds/server.dat; echo secret > \$d/worlds/MyWorld/secret.dat; chmod 0755 \$d/worlds \$d/worlds/MyWorld \$d/worlds/MyWorld/db \$d/world; chmod 0644 \$d/worlds/MyWorld/db/000005.ldb \$d/world/level.dat \$d/worlds/server.dat; chmod 0600 \$d/worlds/MyWorld/secret.dat"
}
# true if something under PATH is not writable by the group
has_group_unwritable () { [ -n "$(find "$1" ! -type l ! -perm -020 -print -quit)" ]; }

section "install state"
check "service account 'mcsoc' exists"          id mcsoc
check "group 'mcsoc' exists"                    getent group mcsoc
check "VERSION file is not empty"               test -s /opt/mcsoc/VERSION
check_not "no /etc/mcsoc/mcsoc.conf anymore"    test -e /etc/mcsoc/mcsoc.conf
check "dispatcher cron entry installed"         grep -q schedule_mcsoc.sh /etc/cron.d/mcsoc
check "state dir is mcsoc:mcsoc 2770"           test "$(stat -c '%U:%G %a' /var/lib/mcsoc)" = "mcsoc:mcsoc 2770"
check "code is root-owned and not writable"     test "$(stat -c '%U %a' /opt/mcsoc/scripts/create_mcsoc.sh)" = "root 755"
check "DB has container + state tables"         test "$(sql "select count(*) from sqlite_master where name in ('container','state');")" = 2
check "DB has slot columns"                     test "$(sql "select count(*) from pragma_table_info('container') where name in ('FULL_SLOT','INSTANT_SLOT');")" = 2

section "version is single-sourced"
CHLOG_VER=""
[ -f "$HERE/../debian/changelog" ] && CHLOG_VER=$(head -n 1 "$HERE/../debian/changelog" | sed -E 's/^mcsoc \(([^)]+)\).*/\1/')
if [ -n "$CHLOG_VER" ]; then
    check "VERSION file == debian/changelog ($CHLOG_VER)"   test "$(cat /opt/mcsoc/VERSION)" = "$CHLOG_VER"
    check "mcsoc -v prints it"                              bash -c "/usr/bin/mcsoc -v | grep -q '$CHLOG_VER'"
    check "mcsocremote -vr prints it"                       bash -c "/usr/bin/mcsocremote -vr | grep -q '$CHLOG_VER'"
fi
check_not "no 'VERSION:'/'VERSION=' literals left in packages/" bash -c "grep -rnE '^#? *VERSION[:=]' $HERE/../packages $HERE/../README.md $HERE/../docs"

section "access control"
check     "outsider: mcsoc -h works"            as outsider mcsoc -h
check     "outsider: mcsoc -v works"            as outsider mcsoc -v
check_not "outsider: mcsoc info is denied"      as outsider mcsoc info
check     "outsider: denial explains how to fix" bash -c "runuser -u outsider -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc info 2>&1 | grep -q 'usermod -aG mcsoc'"
check_not "outsider: direct script call denied" as outsider /opt/mcsoc/scripts/backup_mcsoc.sh full x
check_not "outsider: cannot read the database"  as outsider sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 'select 1'
check     "operator (group member): mcsoc info"  as testop mcsoc info
check     "root: mcsoc info"                     env PATH="$HERE/shim:$PATH" mcsoc info

section "create (as testop)"
printf 't_java\n25565\ny\ny\ny\n2G\ny\n' | as testop mcsoc create java $PK/minecraft_server.1.21.4.jar >/tmp/create1.out 2>&1
check "java server registered"                  test "$(sql "select count(*) from container where NAME='t_java'")" = 1
check "java data dir is mcsoc:mcsoc 2770"       test "$(stat -c '%G %a' /var/lib/mcsoc/data/t_java)" = "mcsoc 2770"
check "original jar untouched (copied, not moved)" test -f $PK/minecraft_server.1.21.4.jar
check ".env runs the container as the service account" grep -q "^MCSOC_UID=$(id -u mcsoc)$" /var/lib/mcsoc/mcsoc_archive/t_java/.env
check "scheduled backup got slots"              test "$(sql "select FULL_SLOT is not null and INSTANT_SLOT is not null from container where NAME='t_java'")" = 1
check_not "no per-user crontab entry was created" bash -c "crontab -l -u testop 2>/dev/null | grep -q 'mcsoc backup'"
printf 't_be\n19132\nn\nn\nn\ny\n' | as testop mcsoc create be $PK/bedrock-server-1.21.50.zip >/tmp/create2.out 2>&1
check "bedrock server registered"               test "$(sql "select count(*) from container where NAME='t_be'")" = 1
check "bedrock backup disabled -> no slots"     test "$(sql "select FULL_SLOT is null from container where NAME='t_be'")" = 1
touch /tmp/fd/t_be.bedrock
# regression: 1.1.x named its Docker volume like the container, and "docker inspect" prints an
# empty line for a missing object. Neither may be mistaken for an existing container.
touch /tmp/fd/vol.t_vol
check "a leftover Docker volume with the same name does not block 'create'" bash -c "printf 't_vol\n25590\nn\nn\nn\n512M\ny\n' | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc create java $PK/minecraft_server.1.21.4.jar"
check "container_state of a missing container is exactly 'absent'" bash -c "source /opt/mcsoc/lib/mcsoc_docker.sh; PATH=$HERE/shim:\$PATH; [ \"\$(container_state no_such_container)\" = absent ]"
sql "delete from container where NAME='t_vol'"; rm -rf /var/lib/mcsoc/data/t_vol /var/lib/mcsoc/mcsoc_archive/t_vol /backup/ms/t_vol /var/log/mcsoc/t_vol /tmp/fd/vol.t_vol /tmp/fd/t_vol.state
check "MCSOC never uses an untyped 'docker inspect'"   test ! -e /tmp/fd/untyped_inspect.log
check_not "invalid name rejected"               bash -c "printf 'bad-name\n' | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc create java $PK/minecraft_server.1.21.4.jar"
check_not "duplicate port rejected"             bash -c "printf 'other\n25565\n' | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc create java $PK/minecraft_server.1.21.4.jar"
check_not "edition/file mismatch rejected"      as testop mcsoc create java $PK/bedrock-server-1.21.60.zip

check "container (service account) can write files deployed by the operator" runuser -u mcsoc -- sh -c ': >> /var/lib/mcsoc/data/t_be/server.properties; : >> /var/lib/mcsoc/data/t_java/eula.txt'
echo running > /tmp/fd/t_java.state; touch /tmp/fd/t_java.server; echo running > /tmp/fd/t_be.state; touch /tmp/fd/t_be.server

section "shared image: built once, for the service account (the container user 'mcsoc')"
SVC_IDS="$(id -u mcsoc):$(id -g mcsoc)"
check "the first java 'create' built the image with the service uid/gid" grep -qx "build java uid=$(id -u mcsoc) gid=$(id -g mcsoc) nocache=0" /tmp/fd/builds.log
check "the first bedrock 'create' built its image"  grep -qx "build be uid=$(id -u mcsoc) gid=$(id -g mcsoc) nocache=0" /tmp/fd/builds.log
check "more java servers reuse the image (1 build)"  test "$(grep -c '^build java' /tmp/fd/builds.log)" = 1
check "image labels carry the service uid:gid"       test "$(cat /tmp/fd/img.java.labels)" = "$SVC_IDS"
check "the container runs as that uid:gid"           grep -q "^MCSOC_UID=$(id -u mcsoc)$" /var/lib/mcsoc/mcsoc_archive/t_java/.env
check "Dockerfiles create the user and switch to it" bash -c "for e in java be; do grep -q 'setup-user.sh' $HERE/../packages/docker/image/\$e/Dockerfile && grep -q '^USER mcsoc' $HERE/../packages/docker/image/\$e/Dockerfile || exit 1; done"
check "docker-compose runs as the service uid:gid"   bash -c "grep -q 'MCSOC_UID' /opt/mcsoc/docker/compose/java.yaml && grep -q 'MCSOC_GID' /opt/mcsoc/docker/compose/be.yaml"

section "files created by the container keep modes of their own"
container_writes t_java; container_writes t_be
check "precondition: the world is NOT group-writable (LevelDB 0755/0644)" has_group_unwritable /var/lib/mcsoc/data/t_be/worlds
check "precondition: a file is private to the service account (0600)"     test "$(stat -c %a /var/lib/mcsoc/data/t_be/worlds/MyWorld/secret.dat)" = 600
check_not "an operator cannot read that file (this is what broke 'rm' / 'cache-clear')" as testop2 cat /var/lib/mcsoc/data/t_be/worlds/MyWorld/secret.dat

section "second operator (testop2) works on data written by the container"
check "full backup (server running)"            as testop2 mcsoc backup full t_java
check "server was restarted after full backup"  test -f /tmp/fd/t_java.server
check "full backup archive exists"              bash -c "ls /backup/ms/t_java/full/*.tar.gz"
check "archive keeps the world"                 bash -c "tar -tzf /backup/ms/t_java/full/*.tar.gz | grep -q world/level.dat"
check "instant backup (bedrock, consistent)"    as testop2 mcsoc backup instant t_be
check "world was held then resumed"             bash -c "grep -q save-hold /tmp/fd/t_be.console && grep -q save-resume /tmp/fd/t_be.console"
check "bedrock file cut to the reported length" bash -c "t=\$(mktemp -d); tar -xzf /backup/ms/t_be/instant/*.tar.gz -C \$t; test \"\$(stat -c %s \$t/*/worlds/MyWorld/db/000005.ldb)\" = 4"
: > /tmp/fd/t_be.console; touch /tmp/fd/t_be.hold_unconfirmed; sleep 1.1
check "instant backup still works if hold is unconfirmed (best effort)" as testop2 mcsoc backup instant t_be
check "world resumed even when unconfirmed"     grep -q save-resume /tmp/fd/t_be.console
rm -f /tmp/fd/t_be.hold_unconfirmed
check "update java (local file)"                as testop2 mcsoc update $PK/minecraft_server.1.21.5.jar t_java
check "update recorded in DB"                   test "$(sql "select VERSION from container where NAME='t_java'")" = 1.21.5
check "world survived the java update"          test -f /var/lib/mcsoc/data/t_java/world/level.dat
check "old server copy kept in /backup/ms/<name>/update" bash -c "ls -d /backup/ms/t_java/update/before_update_*"
check "update bedrock: replaces files written by the service account" as testop2 mcsoc update $PK/bedrock-server-1.21.60.zip t_be
check "container (service account) can still write after the update" runuser -u mcsoc -- sh -c ': >> /var/lib/mcsoc/data/t_be/server.properties; : >> /var/lib/mcsoc/data/t_be/worlds/MyWorld/db/000005.ldb'
check "bedrock world preserved"                 test -f /var/lib/mcsoc/data/t_be/worlds/MyWorld/db/000005.ldb
check "bedrock server.properties preserved"     grep -q "motd=old" /var/lib/mcsoc/data/t_be/server.properties
check "bedrock binary replaced"                 grep -q '#new' /var/lib/mcsoc/data/t_be/bedrock_server
check_not "update with wrong edition file refused" as testop2 mcsoc update $PK/bedrock-server-1.21.60.zip t_java

section "com / start / stop / restart"
check "multi-word Minecraft command is sent intact"  bash -c "rm -f /tmp/fd/t_java.console; runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc com t_java 'say HELLO WORLD!' >/dev/null; grep -qx 'send: say HELLO WORLD!' /tmp/fd/t_java.console"
as testop mcsoc stop t_java >/dev/null 2>&1
check "stop"                                    test "$(cat /tmp/fd/t_java.state)" = exited
as testop mcsoc restart t_java >/dev/null 2>&1
check "restart of a STOPPED container starts it" test "$(cat /tmp/fd/t_java.state)" = running

section "set"
check "show settings"                           as testop mcsoc set t_java
check "mem 3G (declined re-create)"             bash -c "echo n | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_java mem 3G"
check ".env has MS_JAVA_MEM=3G"                 grep -q '^MS_JAVA_MEM=3G$' /var/lib/mcsoc/mcsoc_archive/t_java/.env
check_not "invalid memory rejected"             as testop mcsoc set t_java mem lots
check_not "mem refused for bedrock"             as testop mcsoc set t_be mem 2G
check_not "port already used is refused"        as testop mcsoc set t_be port 25565
check "port change (declined re-create)"        bash -c "echo n | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_be port 19140"
check "autostart no"                            as testop mcsoc set t_be autostart no
check "autostart applied to the container too"  grep -q -- '--restart=no' /tmp/fd/updates.log
check "backup enable gives slots"               bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_be backup enable && test \"\$(sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 \"select FULL_SLOT is not null from container where NAME='t_be'\")\" = 1"
check "show settings lists the image update"     bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_java | grep -q 'Image update: Enable'"
check "imageupdate disable / enable"            bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_be imageupdate enable && test \"\$(sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 \"select IMAGE_UPDATE from container where NAME='t_be'\")\" = Enable && runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc set t_be imageupdate disable"
check_not "imageupdate with a bad value is refused" as testop mcsoc set t_be imageupdate maybe
echo "1:1" > /tmp/fd/img.java.labels        # the image was built for another service account / by an older MCSOC
check "recreate rebuilds an image whose uid/gid label does not match" bash -c "echo running > /tmp/fd/t_java.state; runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc recreate t_java >/dev/null 2>&1; test \"\$(grep -c '^build java' /tmp/fd/builds.log)\" = 2 && test \"\$(cat /tmp/fd/img.java.labels)\" = '$SVC_IDS'"
check "recreate keeps data and restarts a running container" bash -c "echo running > /tmp/fd/t_java.state; runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc recreate t_java >/dev/null 2>&1 && test \"\$(cat /tmp/fd/t_java.state)\" = running && test -f /var/lib/mcsoc/data/t_java/world/level.dat"

section "scheduled image update"
builds () { grep -c "^build $1" /tmp/fd/builds.log; }
img_of ()  { cat "/tmp/fd/$1.image" 2>/dev/null; }
sql "update container set IMAGE_UPDATE='Enable' where NAME='t_java'; update container set IMAGE_UPDATE='Disable' where NAME='t_be';"
echo running > /tmp/fd/t_java.state; touch /tmp/fd/t_java.server
B0=$(builds java); BE0=$(builds be)
echo 0 > /tmp/fd/pending_updates
as testop mcsoc image update > /tmp/imgupd1.out 2>&1
check "no package update pending: nothing is built"       test "$(builds java)" = "$B0"
check "...and says so"                                    grep -q "up to date" /tmp/imgupd1.out
echo 3 > /tmp/fd/pending_updates
OLD_IMG=$(img_of t_java)
printf '20250101\n20250102\n20250103\n20250104\n20250105\n' >> /tmp/fd/img.java.tags
: > /tmp/fd/rmi.log; chmod 666 /tmp/fd/rmi.log   # created by root, appended to by the operators
as testop2 mcsoc image update > /tmp/imgupd2.out 2>&1
check "package updates pending: the java image is rebuilt without cache" bash -c "tail -n 1 <(grep '^build java' /tmp/fd/builds.log) | grep -q 'nocache=1'"
check "the container was re-created on the new image"     test "$(img_of t_java)" = "$(cat /tmp/fd/img.java.id)" -a "$(img_of t_java)" != "$OLD_IMG"
check "the running server is running again"               test "$(cat /tmp/fd/t_java.state)" = running
check "data is untouched"                                 test -f /var/lib/mcsoc/data/t_java/world/level.dat
check "a container that did not enable it is left alone (bedrock not rebuilt)" test "$(builds be)" = "$BE0"
check "old dated image tags are pruned (keep IMAGE_KEEP=3)" bash -c "test \"\$(grep -c 'rmi mcsoc/java:2025' /tmp/fd/rmi.log)\" = 3 && ! grep -q 'rmi mcsoc/java:20250105' /tmp/fd/rmi.log"
echo 0 > /tmp/fd/pending_updates          # after the upgrade the image has nothing left to update
B1=$(builds java); I1=$(img_of t_java)
as testop mcsoc image update > /tmp/imgupd3.out 2>&1
check "second run: up to date, no build"                  test "$(builds java)" = "$B1"
check "already on the newest image: nothing is re-created" bash -c "grep -q 'already on the newest image' /tmp/imgupd3.out && test \"$(img_of t_java)\" = '$I1'"
as testop mcsoc image update --force > /tmp/imgupd4.out 2>&1
check "--force rebuilds although nothing is pending"      test "$(builds java)" = "$((B1+1))"
check "...and the container follows the forced image"     test "$(img_of t_java)" = "$(cat /tmp/fd/img.java.id)"
touch /tmp/fd/apt_unreachable; echo 5 > /tmp/fd/pending_updates; B2=$(builds java)
as testop mcsoc image update > /tmp/imgupd5.out 2>&1; rc=$?
check "no network: skipped with a warning, no build, no failure" bash -c "grep -q 'could not check' /tmp/imgupd5.out && test \"$(builds java)\" = '$B2' && test $rc -eq 0"
rm -f /tmp/fd/apt_unreachable; touch /tmp/fd/build_fail; I_BEFORE=$(img_of t_java)
as testop mcsoc image update > /tmp/imgupd6.out 2>&1
check "a failing build keeps the old image and does not touch the container" bash -c "test \"$(img_of t_java)\" = '$I_BEFORE' && grep -q 'old image is kept' /tmp/imgupd6.out"
rm -f /tmp/fd/build_fail
sql "update container set IMAGE_UPDATE='Disable';"
as testop mcsoc image update > /tmp/imgupd7.out 2>&1
check "nothing enabled: nothing happens"                  grep -q "No container has the image update enabled" /tmp/imgupd7.out
sql "update container set IMAGE_UPDATE='Enable' where NAME='t_java';"
( exec 9>/var/lib/mcsoc/locks/_image_update.lock; flock 9; sleep 3 ) & LOCK_PID=$!; sleep 1
check_not "two image updates at the same time are refused" as testop mcsoc image update
wait $LOCK_PID

section "scheduled image update: the weekly slot (user.conf)"
cp /etc/mcsoc/.config/user.conf /tmp/user.conf.bak
echo 4 > /tmp/fd/pending_updates; BS=$(builds java)
rootrun env MCSOC_SCHEDULE_NOW="0 2 6" /opt/mcsoc/scripts/schedule_mcsoc.sh
check_not "not the configured time: no image update"      test "$(builds java)" -gt "$BS"
rootrun env MCSOC_SCHEDULE_NOW="0 2 7" /opt/mcsoc/scripts/schedule_mcsoc.sh
check "Sunday 02:00 (default): the image update runs"     test "$(builds java)" -gt "$BS"
check "logged"                                            grep -q "OK    image update" /var/log/mcsoc/scheduler.log
sed -i 's/^IMAGE_UPDATE_WEEKDAY=.*/IMAGE_UPDATE_WEEKDAY=3/;s/^IMAGE_UPDATE_HOUR=.*/IMAGE_UPDATE_HOUR=04/;s/^IMAGE_UPDATE_MINUTE=.*/IMAGE_UPDATE_MINUTE=30/' /etc/mcsoc/.config/user.conf
BS=$(builds java); echo 2 > /tmp/fd/pending_updates
rootrun env MCSOC_SCHEDULE_NOW="30 4 3" /opt/mcsoc/scripts/schedule_mcsoc.sh
check "custom slot Wednesday 04:30 (written as '04'): runs" test "$(builds java)" -gt "$BS"
sed -i 's/^IMAGE_UPDATE_HOUR=.*/IMAGE_UPDATE_HOUR=25/' /etc/mcsoc/.config/user.conf
: > /var/log/mcsoc/scheduler.log; BS=$(builds java)
rootrun env MCSOC_SCHEDULE_NOW="30 25 3" /opt/mcsoc/scripts/schedule_mcsoc.sh
check "an invalid slot is reported, nothing runs"         bash -c "grep -q 'ERROR IMAGE_UPDATE' /var/log/mcsoc/scheduler.log && test \"$(builds java)\" = '$BS'"
sed -i 's/^IMAGE_UPDATE_HOUR=.*/IMAGE_UPDATE_HOUR=2/;s/^IMAGE_UPDATE_MINUTE=.*/IMAGE_UPDATE_MINUTE=5/' /etc/mcsoc/.config/user.conf
rootrun env MCSOC_SCHEDULE_NOW="5 2 3" /opt/mcsoc/scripts/schedule_mcsoc.sh
check "minute that is not a multiple of 10 is rejected"   grep -q 'ERROR IMAGE_UPDATE' /var/log/mcsoc/scheduler.log
cp /tmp/user.conf.bak /etc/mcsoc/.config/user.conf; echo 0 > /tmp/fd/pending_updates

section "scheduler (dispatcher)"
rm -rf /backup/ms/t_java/full/* /backup/ms/t_java/instant/*
sql "update container set BACKUP='Enable', FULL_SLOT=1, INSTANT_SLOT=1 where NAME='t_java'"
sql "update container set BACKUP='Disable' where NAME='t_be'"
touch /tmp/fd/t_java.server
rootrun env MCSOC_SCHEDULE_NOW="5 12 3" /opt/mcsoc/scripts/schedule_mcsoc.sh
check_not "nothing runs when no slot is due"    bash -c "ls /backup/ms/t_java/full/*.tar.gz /backup/ms/t_java/instant/*.tar.gz"
rootrun env MCSOC_SCHEDULE_NOW="0 6 1" /opt/mcsoc/scripts/schedule_mcsoc.sh        # FULL slot 1 = Monday 06:00
check "FULL slot 1 (Mon 06:00) runs"            bash -c "ls /backup/ms/t_java/full/*.tar.gz"
rootrun env MCSOC_SCHEDULE_NOW="0 3 5" /opt/mcsoc/scripts/schedule_mcsoc.sh        # INSTANT slot 1 = every day 03:00
check "INSTANT slot 1 (daily 03:00) runs"       bash -c "ls /backup/ms/t_java/instant/*.tar.gz"
check "scheduler logged OK"                     grep -q "OK    full t_java" /var/log/mcsoc/scheduler.log
rm -rf /backup/ms/t_be/full/*; rootrun env MCSOC_SCHEDULE_NOW="0 6 1" /opt/mcsoc/scripts/schedule_mcsoc.sh
check_not "disabled container is skipped"       bash -c "ls /backup/ms/t_be/full/*.tar.gz"
check "slot arithmetic matches the old profile table (full 7 = 07:00, 8 = next weekday 06:00)" bash -c "source /opt/mcsoc/lib/mcsoc_common.sh; [ \"\$(slot_full 7)\" = '0 7 1' ] && [ \"\$(slot_full 8)\" = '0 6 2' ] && [ \"\$(slot_full 49)\" = '0 7 7' ] && [ \"\$(slot_instant 7)\" = '0 4 *' ] && [ \"\$(slot_instant 18)\" = '50 5 *' ]"

section "locking"
( exec 9>/var/lib/mcsoc/locks/t_java.lock; flock 9; sleep 4 ) & LOCK_PID=$!
sleep 1
check_not "second operation on a locked container is refused" as testop2 mcsoc backup full t_java
check "lock message is clear"                   bash -c "runuser -u testop2 -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc backup full t_java 2>&1 | grep -q 'Another MCSOC operation'"
wait $LOCK_PID

section "everything MCSOC creates is usable by the whole group and nobody else (server t_perm)"
printf 't_perm\n19160\nn\nn\nn\ny\n' | as testop mcsoc create be $PK/bedrock-server-1.21.50.zip >/dev/null 2>&1
echo running > /tmp/fd/t_perm.state
container_writes t_perm
check "mcsoc fix-perms NAME makes the whole tree usable by the group" bash -c "runuser -u mcsoc -- sh -c 'umask 007; mkdir -m 0755 -p /var/lib/mcsoc/data/t_perm/q; echo x > /var/lib/mcsoc/data/t_perm/q/f; chmod 0600 /var/lib/mcsoc/data/t_perm/q/f; chmod 0755 /var/lib/mcsoc/data/t_perm/q'; runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc fix-perms t_perm >/dev/null 2>&1; [ -z \"\$(find /var/lib/mcsoc/data/t_perm ! -type l ! -perm -020 -print -quit)\" ]"
check_not "fix-perms of an unknown container is refused" as testop mcsoc fix-perms no_such
check "fix-perms with no argument repairs everything"  as testop mcsoc fix-perms
as testop mcsoc backup full t_perm >/dev/null 2>&1
check "backup archives: group rw, no access for others"   bash -c "f=\$(ls /backup/ms/t_perm/full/*.tar.gz | head -1); test \"\$(stat -c %a \$f)\" = 660 -a \"\$(stat -c %G \$f)\" = mcsoc"
check "backup directories: 2770"                          test "$(stat -c %a /backup/ms/t_perm/full)" = 2770
check "the database is group-writable"                    test "$(stat -c %a /var/lib/mcsoc/mcsoc.sqlite3)" = 660
check "another operator can delete a backup made by testop" as testop2 rm -f "$(ls /backup/ms/t_perm/full/*.tar.gz | head -1)"
check "lock files are group-writable"                     bash -c "for f in /var/lib/mcsoc/locks/*.lock; do test \"\$(stat -c %a \$f)\" = 660 || exit 1; done"
check "the code stays root-owned and read-only for the group" bash -c "test -z \"\$(find /opt/mcsoc -not -user root -o -perm -020 | head -1)\""
check "settings are group-writable (operators configure MCSOC)" test "$(stat -c '%G %a' /etc/mcsoc/.config/user.conf)" = "mcsoc 664"

section "security: group-writable files are data, never code"
cp /etc/mcsoc/.config/user.conf /tmp/user.conf.bak; rm -f /tmp/pwned
echo 'IMAGE_KEEP=$(touch /tmp/pwned)' >> /etc/mcsoc/.config/user.conf
echo 'touch /tmp/pwned' >> /etc/mcsoc/.config/user.conf
rootrun mcsoc info >/dev/null 2>&1; rootrun /opt/mcsoc/scripts/schedule_mcsoc.sh >/dev/null 2>&1
check_not "user.conf is not executed"                test -e /tmp/pwned
cp /tmp/user.conf.bak /etc/mcsoc/.config/user.conf
cp /etc/mcsoc/.config/remote.conf /tmp/remote.conf.bak
echo 'REMOTE_HOST=$(touch /tmp/pwned)' >> /etc/mcsoc/.config/remote.conf
rootrun mcsocremote info >/dev/null 2>&1
check_not "remote.conf is not executed"              test -e /tmp/pwned
cp /tmp/remote.conf.bak /etc/mcsoc/.config/remote.conf
sql "insert into container(NAME,EDITION,'HOST PORT',BACKUP,FULL_SLOT) values('t_evil','Java',1,'Enable','x[\$(touch /tmp/pwned)]')"
rootrun env MCSOC_SCHEDULE_NOW="0 6 1" /opt/mcsoc/scripts/schedule_mcsoc.sh >/dev/null 2>&1
check_not "a crafted slot in the DB is not evaluated" test -e /tmp/pwned
sql "delete from container where NAME='t_evil'"
echo keep > /tmp/victim; ln -sfn /tmp/victim /var/lib/mcsoc/data/t_java/version_info.txt
as testop mcsoc backup full t_java >/dev/null 2>&1
check "backup does not write through a symlink in the data directory" grep -qx keep /tmp/victim

section "backup: the name must match the database"
check_not "wrong case is refused"                    as testop mcsoc backup full T_JAVA
check "...with a hint"                               bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc backup full T_JAVA 2>&1 | grep -q \"Did you mean 't_java'\""
check_not "no directory is created for a wrong name" test -e /backup/ms/T_JAVA
check_not "extra arguments are refused"              as testop mcsoc backup full t_java t_be

section "schedule / log"
sql "update container set BACKUP='Enable', FULL_SLOT=8, INSTANT_SLOT=7 where NAME='t_java'"
check "schedule shows readable times"                bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc schedule t_java | grep -Eq 't_java +Tue 06:00 +Tue [0-9/]+ 06:00 +04:00'"
check_not "schedule of an unknown container fails"   as testop mcsoc schedule nothing
check "the operation log records commands"           grep -q "command: mcsoc schedule nothing -> exit=1" /var/log/mcsoc/mcsoc.log
check "mcsoc log shows it"                           bash -c "runuser -u testop2 -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc log 5 | grep -q 'command:'"
check "log is group rw, closed to others"            test "$(stat -c '%G %a' /var/log/mcsoc/mcsoc.log)" = "mcsoc 660"

section "self-update (GitHub is simulated by a fake wget)"
SU=/tmp/su; rm -rf $SU; mkdir -p $SU/bin $SU/pkg/DEBIAN; chmod 755 $SU $SU/bin
cur=$(cut -d- -f1 /opt/mcsoc/VERSION); new=9.9.9
printf 'Package: mcsoc\nVersion: %s-1\nArchitecture: all\nMaintainer: t\nDescription: t\n' $new > $SU/pkg/DEBIAN/control
dpkg-deb -b $SU/pkg $SU/mcsoc_${new}-1_all.deb >/dev/null
sum=$(sha256sum $SU/mcsoc_${new}-1_all.deb | cut -d' ' -f1)
release () { # TAG DIGEST URL_PREFIX
    printf '{"tag_name":"%s","assets":[{"name":"mcsoc_%s-1_all.deb","browser_download_url":"%s/mcsoc_%s-1_all.deb","digest":"sha256:%s"}]}' "$1" $new "$3" $new "$2" > $SU/release.json; }
cat > $SU/bin/wget <<EOS
#!/bin/bash
out=""; while [ \$# -gt 0 ]; do [ "\$1" = -O ] && out="\$2"; url="\$1"; shift; done
case "\$url" in */releases/latest) cp $SU/release.json "\$out" ;; *) cp $SU/mcsoc_${new}-1_all.deb "\$out" ;; esac
EOS
printf '#!/bin/sh\necho "$@" >> %s/apt.log\n' $SU > $SU/bin/apt-get; chmod 755 $SU/bin/*
GOOD=https://github.com/kokoroq/mcsoc/releases/download/v$new
upd () { env PATH="$SU/bin:/usr/bin:/bin:/usr/sbin:/sbin" mcsoc self-update "$@"; }
release v$cur $sum $GOOD
check "same version: up to date"                     bash -c "PATH=$SU/bin:\$PATH mcsoc self-update -y | grep -q 'up to date'"
release v$new $sum $GOOD
check "--check reports the new version"              bash -c "PATH=$SU/bin:\$PATH mcsoc self-update --check | grep -q 'new version'"
check_not "installing needs root"                    runuser -u testop -- env PATH=$SU/bin:/usr/bin:/bin mcsoc self-update -y
release v$new $(printf '0%.0s' {1..64}) $GOOD
check_not "checksum mismatch is refused"             upd -y
release v$new $sum https://example.com/x
check_not "foreign download URL is refused"          upd -y
check_not "...nothing was installed so far"          test -e $SU/apt.log
release v$new $sum $GOOD
check "a verified package is installed with one command" upd -y
check "...through apt"                               grep -q "install -y .*mcsoc_${new}-1_all.deb" $SU/apt.log

section "time zone: containers follow the host"
TZT=/tmp/tzt; rm -rf $TZT; mkdir -p $TZT/bin
printf '#!/bin/sh\necho "$MCSOC_TZ" > %s/tz\n' $TZT > $TZT/bin/docker; chmod 755 $TZT/bin/docker
tzlib () { bash -c "source /opt/mcsoc/lib/mcsoc_common.sh; source /opt/mcsoc/lib/mcsoc_docker.sh; $1"; }
ln -s /usr/share/zoneinfo/Europe/London $TZT/localtime
check "name is taken from /etc/localtime"            test "$(tzlib "host_timezone $TZT/localtime")" = Europe/London
echo America/New_York > $TZT/timezone
check "fallback: /etc/timezone"                      test "$(tzlib "host_timezone $TZT/none $TZT/timezone")" = America/New_York
check "fallback: UTC"                                test "$(tzlib "host_timezone $TZT/none $TZT/none")" = UTC
host=$(tzlib host_timezone)
MCSOC_TZ=Bad/Shell PATH=$TZT/bin:$PATH tzlib "mc_compose t_java config"
check "compose gets the host time zone"              grep -qx "$host" $TZT/tz
echo "MCSOC_TZ=Asia/Seoul" >> /var/lib/mcsoc/mcsoc_archive/t_java/.env
PATH=$TZT/bin:$PATH tzlib "mc_compose t_java config"
check "a zone set in .env is used"                   grep -qx Asia/Seoul $TZT/tz
sed -i '/^MCSOC_TZ=/d' /var/lib/mcsoc/mcsoc_archive/t_java/.env

section "remove"
check "rm moves data to the trash, not delete"  bash -c "runuser -u testop2 -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc rm t_java >/dev/null 2>&1; ls -d /var/lib/mcsoc/mcsoc_archive/old/t_java_data_*/world"
check "row gone => its schedule is gone too"    test "$(sql "select count(*) from container where NAME='t_java'")" = 0
check "rm all removes the rest"                 bash -c "echo y | runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc rm all >/dev/null 2>&1; test \"\$(sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 'select count(*) from container')\" = 0"
check "cache-clear empties the trash"           bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc cache-clear >/dev/null 2>&1; test -z \"\$(ls -A /var/lib/mcsoc/mcsoc_archive/old)\""
check "image rm only touches mcsoc/* images"    bash -c "rm -f /tmp/fd/calls.log; runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc image rm >/dev/null 2>&1; grep -q 'docker rmi mcsoc/' /tmp/fd/calls.log && ! grep 'docker rmi' /tmp/fd/calls.log | grep -qv 'mcsoc/'"
check_not "the old name 'rmi' is gone"           as testop mcsoc rmi
check "...and says where the command went"       bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc rmi 2>&1 | grep -q 'mcsoc image rm'"
check "'image rm' is documented, 'rmi' is not (help, completion, remote list)" bash -c "grep -q 'image rm' /opt/mcsoc/lib/usage.txt && ! grep -qw rmi /opt/mcsoc/lib/usage.txt /usr/share/bash-completion/completions/_mcsoc /usr/share/bash-completion/completions/_mcsocremote /usr/bin/mcsocremote"

# What an older MCSOC left in the trash: container-created modes, owned by the service account.
# (Created by the service account itself: root-made directories would not be writable for it.)
trash_with_private_world () { # DIR_NAME
    runuser -u mcsoc -- sh -c "umask 007; t=/var/lib/mcsoc/mcsoc_archive/old/$1; mkdir -p \$t/db; echo w > \$t/db/f; chmod 0644 \$t/db/f; chmod 0755 \$t/db \$t"
}

section "deleting a container whose world the container wrote (the reported 'Permission denied')"
printf 't_del\n19150\nn\nn\nn\ny\n' | as testop mcsoc create be $PK/bedrock-server-1.21.50.zip >/dev/null 2>&1
container_writes t_del
check "precondition: the data is not manageable by the group" has_group_unwritable /var/lib/mcsoc/data/t_del
as testop2 mcsoc rm t_del > /tmp/rmdel.out 2>&1
check "rm by another operator: no 'Permission denied'"    bash -c "! grep -qi 'denied' /tmp/rmdel.out && grep -q 'Successfully remove container' /tmp/rmdel.out"
check "the trashed data is manageable by the group"       bash -c "! find /var/lib/mcsoc/mcsoc_archive/old -mindepth 1 ! -type l ! -perm -020 -print -quit | grep -q ."
as testop mcsoc cache-clear > /tmp/ccdel.out 2>&1; rc=$?
check "cache-clear by a third operator succeeds"          bash -c "test $rc -eq 0 && ! grep -qi 'denied' /tmp/ccdel.out && grep -q 'Successfully' /tmp/ccdel.out"
check "the trash is really empty"                         test -z "$(ls -A /var/lib/mcsoc/mcsoc_archive/old)"
# cache-clear must repair by itself when the data got into the trash unrepaired (e.g. moved by an old version)
trash_with_private_world legacy_data_x
check "precondition: the trash really is not deletable by an operator" bash -c "! runuser -u testop2 -- rm -rf /var/lib/mcsoc/mcsoc_archive/old/legacy_data_x 2>/dev/null"
as testop2 mcsoc cache-clear > /tmp/cc2.out 2>&1
check "cache-clear repairs and retries on its own"        bash -c "grep -q 'Successfully' /tmp/cc2.out && test -z \"\$(ls -A /var/lib/mcsoc/mcsoc_archive/old)\""
# ... and when it cannot repair (no root helper) it must SAY so instead of claiming success
trash_with_private_world legacy_data_y
check "precondition: the trash really is not deletable by an operator" bash -c "! runuser -u testop2 -- rm -rf /var/lib/mcsoc/mcsoc_archive/old/legacy_data_y 2>/dev/null"
kill $AGENT_PID; wait $AGENT_PID 2>/dev/null
FAKE_ROOT_TIMEOUT=1 as testop2 mcsoc cache-clear > /tmp/cc3.out 2>&1; rc=$?
check "cache-clear that cannot delete fails loudly"       bash -c "test $rc -ne 0 && ! grep -q 'Successfully' /tmp/cc3.out && grep -q 'could not be deleted' /tmp/cc3.out"
"$HERE/shim/root-agent.sh" & AGENT_PID=$!
rootrun mcsoc cache-clear >/dev/null 2>&1
check "root can always clear the trash"                   test -z "$(ls -A /var/lib/mcsoc/mcsoc_archive/old)"

section "mcsocremote"
check "unconfigured remote is refused with a hint"  bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsocremote start x 2>&1 | grep -q 'remote.conf'"
check_not "unknown command refused"             as testop mcsocremote frobnicate
check_not "self-update is refused remotely"     as testop mcsocremote self-update
check "...with the reason, before any SSH"      bash -c "runuser -u testop -- env PATH=$HERE/shim:/usr/bin:/bin mcsocremote self-update --check 2>&1 | grep -q 'cannot be run remotely'"
check_not "self-update is not completed"        grep -q self-update /usr/share/bash-completion/completions/_mcsocremote
mkdir -p /tmp/fakessh && cat > /tmp/fakessh/ssh <<'EOS'
#!/bin/bash
# print the command that would be run on the remote host, one argument per line
for a in "$@"; do last="$a"; done
echo "REMOTE-CMD: $last"
EOS
chmod +x /tmp/fakessh/ssh
cp /etc/mcsoc/.config/remote.conf /tmp/remote.conf.bak
sed -i 's/^REMOTE_HOST=.*/REMOTE_HOST="h"/;s/^REMOTE_USER=.*/REMOTE_USER="u"/;s#^SSHKEY_PUB=.*#SSHKEY_PUB="/x.pub"#;s#^SSHKEY_PRIVATE=.*#SSHKEY_PRIVATE="/x"#' /etc/mcsoc/.config/remote.conf
check "arguments are quoted for the remote shell" bash -c "runuser -u testop -- env PATH=/tmp/fakessh:$HERE/shim:/usr/bin:/bin mcsocremote com SRV 'say HELLO; rm -rf /' 2>&1 | grep -F 'REMOTE-CMD: mcsoc com SRV say\\ HELLO\\;\\ rm\\ -rf\\ /'"
cp /tmp/remote.conf.bak /etc/mcsoc/.config/remote.conf

if [ -f "$HERE/../LICENSE" ]; then
    section "license"
    check "LICENSE is the MIT License"                    grep -q '^MIT License' "$HERE/../LICENSE"
    check "debian/copyright says Expat (= MIT)"           grep -q 'License: Expat' "$HERE/../debian/copyright"
    check_not "no BSD / 'All rights reserved' left in the sources" bash -c "grep -rnE 'BSD|All rights reserved' $HERE/../packages $HERE/../debian/copyright $HERE/../LICENSE"
    check "the installed copyright file is MIT"           grep -q 'License: Expat' /usr/share/doc/mcsoc/copyright
fi

summary

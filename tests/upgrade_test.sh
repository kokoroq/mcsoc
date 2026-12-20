#!/bin/bash
########################################################################
# MCSOC upgrade test: MCSOC 1.1.x  ->  current, then remove / purge
#
#   DESTRUCTIVE: run only on a disposable machine/container.
#     sudo MCSOC_TEST_DESTRUCTIVE=1 tests/upgrade_test.sh OLD.deb NEW.deb
########################################################################
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"
OLD="$1"; NEW="$2"
[ "$MCSOC_TEST_DESTRUCTIVE" = 1 ] && [ -f "$OLD" ] && [ -f "$NEW" ] || { echo "usage: MCSOC_TEST_DESTRUCTIVE=1 $0 OLD.deb NEW.deb"; exit 1; }
export FAKE_DOCKER_DIR=/tmp/fd
sql () { sqlite3 /var/lib/mcsoc/mcsoc.sqlite3 "$@"; }
as () { local u="$1"; shift; runuser -u "$u" -- env PATH="$HERE/shim:/usr/bin:/bin:/usr/sbin:/sbin" TERM=dumb "$@"; }
# --force-confold = pressing Enter at the "user.conf was modified" prompt of an interactive upgrade
dp () { env PATH="$HERE/shim:$PATH" SUDO_USER="$SUDO_AS" dpkg --force-depends --force-confold "$@" 2>&1 | grep -E "^\[|mcsoc|NOTICE|KEEP|Abort|trying script|^  " | grep -v "depends on\|is not installed\|Package \|dependency"; }

# ---- clean slate
dpkg -P mcsoc >/dev/null 2>&1
rm -rf /opt/mcsoc /var/lib/mcsoc /etc/mcsoc /backup /var/log/mcsoc /var/log/mcsocremote /tmp/fd /var/spool/cron/crontabs/*
userdel mcsoc 2>/dev/null; groupdel mcsoc 2>/dev/null
userdel -r legacyop 2>/dev/null
useradd -m legacyop; SUDO_AS=legacyop

section "install the OLD release (1.1.x)"
dp -i "$OLD" >/dev/null
check "old version installed"                 bash -c "dpkg-query -W -f='\${Version}' mcsoc | grep -q '^1\.1'"
check "old layout: everything owned by the installer"  test "$(stat -c %U /var/lib/mcsoc)" = legacyop
check "old /etc/mcsoc/mcsoc.conf exists"      test -f /etc/mcsoc/mcsoc.conf
check_not "no mcsoc group yet"                getent group mcsoc

mkdir -p /tmp/fd; chmod 777 /tmp/fd
"$HERE/shim/root-agent.sh" & AGENT_PID=$!
trap 'kill $AGENT_PID 2>/dev/null' EXIT

section "seed a realistic 1.1.x installation"
sql "insert into container(NAME,EDITION,'HOST PORT',VERSION,BACKUP,MEMORY) values('legacy_a','Java',25570,'1.21.1','Enable','3G'),('legacy_b','Bedrock',19140,'1.21.50','Disable','NO DATA'),('legacy_c','Java',25571,'1.21.1','Enable','1024M');"
sed -i 's/^FULL_BK_PROFILE=.*/FULL_BK_PROFILE=3/;s/^INSTANT_BK_PROFILE=.*/INSTANT_BK_PROFILE=5/' /etc/mcsoc/.config/user.conf
cat > /tmp/legacy.cron <<'EOC'
0 1 * * * echo keep-me
30 6 * * 1 /usr/bin/mcsoc backup full legacy_a
20 3 * * * /usr/bin/mcsoc backup instant legacy_a
40 6 * * 1 /usr/bin/mcsoc backup full legacy_c
EOC
crontab -u legacyop /tmp/legacy.cron
mkdir -p /tmp/fd; chmod 777 /tmp/fd
for n in legacy_a legacy_b legacy_c; do
    d=/var/lib/mcsoc/mcsoc_archive/$n; mkdir -p $d/mcsv/app /var/log/mcsoc/$n /backup/ms/$n/full
    printf 'COMPOSE_PROJECT_NAME=pj-%s\r\nCONTAINER_NAME=%s\r\nHOST_PORT=25570\r\nRESTART_PARAM=always\r\nMS_JAVA_MEM=3G\r\n' $n $n > $d/.env
    echo x > $d/compose.yaml; echo dup > $d/mcsv/app/dup.jar
    mkdir -p /tmp/fd/volcontent.$n/world; echo "LEVEL-$n" > /tmp/fd/volcontent.$n/world/level.dat; echo j > /tmp/fd/volcontent.$n/minecraft_server.1.21.1.jar
    touch /tmp/fd/vol.$n; echo exited > /tmp/fd/$n.state
done
echo running > /tmp/fd/legacy_a.state
echo "old backup" > /backup/ms/legacy_a/full/old.tar.gz
chown -R legacyop:legacyop /var/lib/mcsoc /var/log/mcsoc /backup/ms
check "crontab of legacyop has 3 backup lines"  test "$(crontab -l -u legacyop | grep -c 'mcsoc backup')" = 3

section "UPGRADE to the new release"
# The OLD prerm asks "Continue to uninstall MCSOC? [y/n]" because containers exist: answer n
: > /tmp/fd/calls.log; chmod 666 /tmp/fd/calls.log
printf 'n\n' | dp -i "$NEW" > /tmp/upgrade.out
cat /tmp/upgrade.out | sed 's/^/      | /'
check "new version installed"                   test "$(dpkg-query -W -f='${Version}' mcsoc)" = "$(dpkg-deb -f "$NEW" Version)"
check "old prerm asked its question, we answered n"        grep -q "Abort MCSOC uninstall" /tmp/upgrade.out
check "...the upgrade went on although the old prerm failed" bash -c "grep -q 'trying script from the new package' /tmp/upgrade.out || dpkg-query -W -f='\${Version}' mcsoc | grep -qv '^1\.1'"
check_not "...and NO container was stopped or removed (not even other Docker containers)" grep -qE 'docker (stop|rm|kill) ' /tmp/fd/calls.log
check "...the running server is still running"             test "$(cat /tmp/fd/legacy_a.state)" = running
check "old mcsoc.conf conffile was removed (rm_conffile)"  test ! -e /etc/mcsoc/mcsoc.conf
check "VERSION file written"                    test -s /opt/mcsoc/VERSION
check "old new_install/replica_install dirs gone" test ! -e /opt/mcsoc/docker/new_install
check "previous owner joined the mcsoc group"   bash -c "id -nG legacyop | grep -qw mcsoc"
check "...and the docker group"                 bash -c "id -nG legacyop | grep -qw docker"
check "state ownership moved to the service account" test "$(stat -c %U:%G /var/lib/mcsoc/mcsoc_archive/legacy_a/.env)" = mcsoc:mcsoc
check "old logs/backups are group-writable"     test "$(stat -c %U:%G /backup/ms/legacy_a/full/old.tar.gz)" = mcsoc:mcsoc
check "unrelated crontab line kept"             bash -c "crontab -l -u legacyop | grep -q 'keep-me'"
check_not "old per-user backup cron lines removed" bash -c "crontab -l -u legacyop | grep -q 'mcsoc backup'"
check "old cron-profile DB removed"             test ! -e /var/lib/mcsoc/cron-profile.sqlite3
check "slot columns added to the existing DB"   test "$(sql "select count(*) from pragma_table_info('container') where name in ('FULL_SLOT','INSTANT_SLOT');")" = 2
check "legacy_a (scheduled) got the imported next slots 3/5"  test "$(sql "select FULL_SLOT||'/'||INSTANT_SLOT from container where NAME='legacy_a'")" = "3/5"
check "legacy_c (scheduled) got the following slots 4/6"      test "$(sql "select FULL_SLOT||'/'||INSTANT_SLOT from container where NAME='legacy_c'")" = "4/6"
check "legacy_b (not scheduled) has no slot"    test "$(sql "select FULL_SLOT is null from container where NAME='legacy_b'")" = 1
check "counters continue from there (5/7)"      test "$(sql "select (select VALUE from state where KEY='full_slot_next')||'/'||(select VALUE from state where KEY='instant_slot_next')")" = "5/7"
check "container rows survived"                 test "$(sql "select count(*) from container")" = 3
check "IMAGE_UPDATE column added, default Disable" test "$(sql "select count(*) from container where IMAGE_UPDATE = 'Disable'")" = 3

section "old containers are not usable until migrated (clear message)"
check_not "backup of an unmigrated container is refused" as legacyop mcsoc backup full legacy_a
check "...and tells what to do"                 bash -c "runuser -u legacyop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc backup full legacy_a 2>&1 | grep -q 'mcsoc migrate'"

section "migrate (as the previous owner, now a group member)"
as legacyop mcsoc migrate all > /tmp/migrate.out 2>&1
sed 's/^/      | /' /tmp/migrate.out | head -30
for n in legacy_a legacy_b legacy_c; do
    check "$n: data copied from the old volume"       grep -q "LEVEL-$n" /var/lib/mcsoc/data/$n/world/level.dat
    check "$n: data owned by the service account"      test "$(stat -c %U:%G /var/lib/mcsoc/data/$n/world/level.dat)" = mcsoc:mcsoc
    check "$n: data usable by the group, closed to others" bash -c "[ \"\$(stat -c %a /var/lib/mcsoc/data/$n)\" = 2770 ] && [ -z \"\$(find /var/lib/mcsoc/data/$n ! -type l ! -perm -020 -print -quit)\" ]"
    check "$n: new .env (shared image, service uid)"   grep -q "^MCSOC_UID=$(id -u mcsoc)$" /var/lib/mcsoc/mcsoc_archive/$n/.env
    check "$n: old settings kept for rollback"         bash -c "ls -d /var/lib/mcsoc/mcsoc_archive/old/${n}_legacy_*/compose.yaml"
    check "$n: old Docker volume NOT deleted"          test -f /tmp/fd/vol.$n
done
check "always -> unless-stopped"                grep -q '^RESTART_PARAM=unless-stopped$' /var/lib/mcsoc/mcsoc_archive/legacy_a/.env
check "Java memory carried over (3G)"           grep -q '^MS_JAVA_MEM=3G$' /var/lib/mcsoc/mcsoc_archive/legacy_a/.env
check "the running container is running again"  test "$(cat /tmp/fd/legacy_a.state)" = running
check "the stopped ones stay stopped (created)" test "$(cat /tmp/fd/legacy_b.state)" = created
check "migrate is idempotent"                   bash -c "runuser -u legacyop -- env PATH=$HERE/shim:/usr/bin:/bin mcsoc migrate legacy_a 2>&1 | grep -q 'already migrated'"
check "full backup works after migration"       as legacyop mcsoc backup full legacy_c
check "existing containers keep the image update DISABLED (nothing restarts unannounced)" test "$(sql "select count(*) from container where IMAGE_UPDATE <> 'Disable'")" = 0
check "set works after migration"               as legacyop mcsoc set legacy_c

section "remove: the tool goes, servers and data stay"
echo running > /tmp/fd/legacy_a.state; : > /tmp/fd/calls.log
dp -r mcsoc | sed 's/^/      | /'
check "package removed"                         bash -c "! dpkg -s mcsoc 2>/dev/null | grep -q 'Status: install ok installed'"
check_not "NO container was stopped or removed"   grep -qE 'docker (stop|rm|kill) ' /tmp/fd/calls.log
check "the running server is still running"     test "$(cat /tmp/fd/legacy_a.state)" = running
check "server data is untouched"                test -f /var/lib/mcsoc/data/legacy_a/world/level.dat
check "mcsoc command is gone"                   test ! -e /usr/bin/mcsoc

section "reinstall + purge: worlds and backups are never purged silently"
dp -i "$NEW" >/dev/null
check "reinstall finds the old state (DB + data)" test "$(sql "select count(*) from container")" = 3
dp -P mcsoc | sed 's/^/      | /'
check "purge removed the code and config"       test ! -e /opt/mcsoc -a ! -e /etc/mcsoc
check "purge KEPT the Minecraft data"           test -f /var/lib/mcsoc/data/legacy_a/world/level.dat
check "purge KEPT the backups"                  test -d /backup/ms/legacy_c/full
check "service account kept (it owns the files)" id mcsoc

section "purge with nothing to keep cleans everything"
dp -i "$NEW" >/dev/null
rm -rf /var/lib/mcsoc/data/* /var/lib/mcsoc/mcsoc_archive/old/* /backup/ms/*
dp -P mcsoc >/dev/null
check "state dir removed"                       test ! -e /var/lib/mcsoc
check "service account removed"                 bash -c "! id mcsoc"
check "group removed"                           bash -c "! getent group mcsoc"

summary

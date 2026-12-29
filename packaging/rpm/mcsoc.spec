# Built by packaging/rpm/build_rpm.sh (defines srcroot, mcsoc_version, mcsoc_release)
Name:           mcsoc
Version:        %{mcsoc_version}
Release:        %{mcsoc_release}
Summary:        Management tool of Minecraft server for Container
License:        MIT
URL:            https://github.com/kokoroq/mcsoc
BuildArch:      noarch

Requires:       bash >= 4.4
Requires:       coreutils, findutils, grep, sed, gawk, tar, gzip, util-linux, procps-ng, shadow-utils
Requires:       cronie, sqlite, jq, unzip, wget, openssh-clients
Requires:       (docker-ce or moby-engine)
Requires:       (docker-compose-plugin or docker-compose >= 2)
Requires(pre):  shadow-utils
Requires(post): sqlite, shadow-utils, coreutils, findutils
Recommends:     bash-completion, logrotate

%description
MCSOC is a command line tool that manages a Minecraft server (Bedrock and
Java) running on a container base.
Only root and the members of the "mcsoc" group can run it.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}/usr/bin %{buildroot}/opt/mcsoc/scripts %{buildroot}/opt/mcsoc/lib %{buildroot}/opt/mcsoc/docker \
    %{buildroot}/etc/mcsoc/.config %{buildroot}/etc/cron.d %{buildroot}/etc/logrotate.d \
    %{buildroot}/usr/share/bash-completion/completions %{buildroot}/usr/share/licenses/mcsoc
cp %{srcroot}/packages/bin/* %{buildroot}/usr/bin/
cp %{srcroot}/packages/scripts/*.sh %{buildroot}/opt/mcsoc/scripts/
cp %{srcroot}/packages/lib/* %{buildroot}/opt/mcsoc/lib/
cp -r %{srcroot}/packages/docker/. %{buildroot}/opt/mcsoc/docker/
cp %{srcroot}/packages/etc/.config/* %{buildroot}/etc/mcsoc/.config/
cp %{srcroot}/packages/completions/* %{buildroot}/usr/share/bash-completion/completions/
cp %{srcroot}/debian/mcsoc.cron.d %{buildroot}/etc/cron.d/mcsoc
cp %{srcroot}/debian/mcsoc.logrotate %{buildroot}/etc/logrotate.d/mcsoc
cp %{srcroot}/LICENSE %{buildroot}/usr/share/licenses/mcsoc/
echo "%{version}-%{release}" > %{buildroot}/opt/mcsoc/VERSION
chmod 0755 %{buildroot}/usr/bin/* %{buildroot}/opt/mcsoc/scripts/*.sh \
    %{buildroot}/opt/mcsoc/docker/image/common/mcsoc-ctl \
    %{buildroot}/opt/mcsoc/docker/image/common/entrypoint.sh %{buildroot}/opt/mcsoc/docker/image/common/setup-user.sh
chmod 0644 %{buildroot}/opt/mcsoc/lib/*

%files
%defattr(-,root,root,-)
/usr/bin/mcsoc
/usr/bin/mcsocremote
/opt/mcsoc
%dir /etc/mcsoc
%dir /etc/mcsoc/.config
%config(noreplace) /etc/mcsoc/.config/user.conf
%config(noreplace) /etc/mcsoc/.config/remote.conf
%config(noreplace) %attr(0644,root,root) /etc/cron.d/mcsoc
%config(noreplace) %attr(0644,root,root) /etc/logrotate.d/mcsoc
/usr/share/bash-completion/completions/_mcsoc
/usr/share/bash-completion/completions/_mcsocremote
%license /usr/share/licenses/mcsoc/LICENSE

%pre
getent group mcsoc >/dev/null || groupadd -r mcsoc
getent passwd mcsoc >/dev/null || useradd -r -g mcsoc -d /var/lib/mcsoc -M -s /sbin/nologin -c "MCSOC service account" mcsoc
getent group docker >/dev/null || groupadd -r docker
exit 0

%post
for d in /var/lib/mcsoc /var/lib/mcsoc/data /var/lib/mcsoc/mcsoc_archive /var/lib/mcsoc/mcsoc_archive/old \
         /var/lib/mcsoc/locks /var/log/mcsoc /var/log/mcsocremote /backup /backup/ms; do
    [ -d "$d" ] || install -d "$d"
    chown mcsoc:mcsoc "$d"
    chmod 2770 "$d"
done
chown root:root /backup
chmod 0755 /backup
chgrp mcsoc /etc/mcsoc/.config/user.conf /etc/mcsoc/.config/remote.conf
chmod 0664 /etc/mcsoc/.config/user.conf /etc/mcsoc/.config/remote.conf
/opt/mcsoc/scripts/init_mcsoc_db.sh || echo "[WARN] database setup failed: run /opt/mcsoc/scripts/init_mcsoc_db.sh"
if [ "$1" -eq 1 ]; then
    installer="${SUDO_USER:-$(logname 2>/dev/null || true)}"
    if [ -n "$installer" ] && [ "$installer" != root ] && id "$installer" >/dev/null 2>&1; then
        usermod -aG mcsoc,docker "$installer"
        echo "[JOIN]  $installer added to the groups: mcsoc, docker (log in again to apply)"
    fi
    if [ -d /run/systemd/system ]; then
        systemctl enable --now crond >/dev/null 2>&1 || :
        systemctl enable --now docker >/dev/null 2>&1 || :
    fi
    echo "[DONE]  Add an operator:  sudo usermod -aG mcsoc,docker USER"
fi
exit 0

%preun
if [ "$1" -eq 0 ]; then
    echo "[NOTICE] Containers, Minecraft data (/var/lib/mcsoc) and backups (/backup/ms) are kept."
    echo "         Scheduled backups stop while mcsoc is removed."
fi
exit 0

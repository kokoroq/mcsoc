[日本語](./development_ja.md) / [README](../README.md)

# Development

## Project Structure

```
mcsoc/
├── debian/                     # .deb package (control, rules, maintainer scripts)
│   └── changelog                 # The ONLY place where the version is written
├── packages/
│   ├── bin/                      # mcsoc, mcsocremote
│   ├── lib/                      # mcsoc_common.sh, mcsoc_docker.sh, usage.txt (shared help)
│   ├── scripts/                  # create / remove / backup / update / recreate / image / imageupdate /
│   │                             # migrate / set / fixperms / schedule (cron dispatcher) / init_mcsoc_db
│   ├── docker/
│   │   ├── image/                  # Shared runtime images (java, be)
│   │   │   └── common/               # mcsoc-ctl, entrypoint, setup-user (user mcsoc), tmux.conf
│   │   └── compose/                # One compose template per edition
│   ├── etc/.config/              # user.conf, remote.conf
│   └── completions/              # bash completion
├── tests/                      # Regression tests (use a fake docker, no real Docker needed)
└── docs/                       # usage / upgrade / development (*.md, *_ja.md), README_ja.md
```

## Build the package

### DEB

```bash
sudo apt install debhelper dpkg-dev
dpkg-buildpackage -us -uc -b      # ../mcsoc_X.X.X-1_all.deb
```

### RPM

```bash
packaging/rpm/build_rpm.sh      # ../mcsoc-X.X.X-1.noarch.rpm
```

## Release

`mcsoc self-update` reads the latest GitHub release: tag `vX.Y.Z`, assets `mcsoc_X.Y.Z-1_all.deb` and `mcsoc-X.Y.Z-1.noarch.rpm`. The SHA-256 digest of GitHub is used (or a `SHA256SUMS` asset).

## Version

The version is written **only** in `debian/changelog` (`dch -v X.Y.Z-1`). The build generates `/opt/mcsoc/VERSION` from it, and `mcsoc -v`, `mcsocremote -vr` read that file. Do not write the version anywhere else.

## Tests

`tests/` runs without a real Docker (it uses a fake `docker`). Run them on a **disposable** machine or container:

```bash
sudo dpkg -i --force-depends mcsoc_X.X.X-1_all.deb
sudo tests/run_tests.sh                                                      # features, permissions, scheduler, image update
sudo tests/test_setup_user.sh                                                # the container user (id conflicts of the base image)
sudo MCSOC_TEST_DESTRUCTIVE=1 tests/upgrade_test.sh OLD_1.1.x.deb NEW.deb    # 1.1.x -> new, remove, purge
```

Static checks: `shellcheck -x -P SCRIPTDIR` on the scripts under `packages/`.

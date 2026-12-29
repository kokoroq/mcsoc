[English](./development.md) / [README](./README_ja.md)

# 開発

## プロジェクト構成

```
mcsoc/
├── debian/                     # .debパッケージ (control, rules, メンテナスクリプト)
│   └── changelog                 # バージョンを書く唯一の場所
├── packages/
│   ├── bin/                      # mcsoc, mcsocremote
│   ├── lib/                      # mcsoc_common.sh, mcsoc_docker.sh, usage.txt (共通のヘルプ)
│   ├── scripts/                  # create / remove / backup / update / recreate / image / imageupdate /
│   │                             # migrate / set / fixperms / schedule (cronディスパッチャ) / init_mcsoc_db
│   ├── docker/
│   │   ├── image/                  # 共有ランタイムイメージ (java, be)
│   │   │   └── common/               # mcsoc-ctl, entrypoint, setup-user (mcsocユーザー), tmux.conf
│   │   └── compose/                # エディションごとのcomposeテンプレート
│   ├── etc/.config/              # user.conf, remote.conf
│   └── completions/              # bash補完
├── tests/                      # 回帰テスト (偽のdockerを使用。実際のDockerは不要)
└── docs/                       # 使い方 / アップグレード / 開発 (*.md, *_ja.md)、README_ja.md
```

## パッケージのビルド

### DEB

```bash
sudo apt install debhelper dpkg-dev
dpkg-buildpackage -us -uc -b      # ../mcsoc_X.X.X-1_all.deb
```

### RPM

```bash
packaging/rpm/build_rpm.sh      # ../mcsoc-X.X.X-1.noarch.rpm
```

## リリース

`mcsoc self-update`はGitHubの最新リリースを参照します。タグは`vX.Y.Z`、添付ファイルは`mcsoc_X.Y.Z-1_all.deb`と`mcsoc-X.Y.Z-1.noarch.rpm`です。検証にはGitHubのSHA-256ダイジェスト (なければ`SHA256SUMS`ファイル) を使います。

## バージョン

バージョンは`debian/changelog`**だけ**に記述します (`dch -v X.Y.Z-1`)。ビルド時にここから`/opt/mcsoc/VERSION`を生成し、`mcsoc -v`と`mcsocremote -vr`はそのファイルを読みます。他の場所にバージョンを書かないでください。

## テスト

`tests/`は実際のDockerなしで動作します (偽の`docker`を使用)。**使い捨ての**マシンまたはコンテナで実行してください。

```bash
sudo dpkg -i --force-depends mcsoc_X.X.X-1_all.deb
sudo tests/run_tests.sh                                                      # 機能・権限・スケジューラ・イメージ更新
sudo tests/test_setup_user.sh                                                # コンテナ内ユーザー (ベースイメージとのid衝突)
sudo MCSOC_TEST_DESTRUCTIVE=1 tests/upgrade_test.sh OLD_1.1.x.deb NEW.deb    # 1.1.x→新版、remove、purge
```

静的チェック: `packages/`配下のスクリプトに`shellcheck -x -P SCRIPTDIR`を実行します。

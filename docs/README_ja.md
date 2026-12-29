<!--
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq.
#
#
#                       README - Japanese                     
#
#
#
########################################################################
-->

<div align="center">

# MCSOC tool

**コンテナでMinecraftサーバーを運用・管理**

複数のMinecraftサーバー (Bedrock / Java) の作成、バックアップ、更新、運用を、それぞれ1つのコマンドでコンテナ上で行うコマンドラインツール

[概要](#概要) / 
[主な機能](#主な機能) / 
[インストール](#インストール) / 
[使い方](./usage_ja.md) / 
[開発](./development_ja.md) / 

</div>

---

## 概要

**MCSOC** (Minecraft Complex Server Operator for Container) は、Minecraftサーバーを1台につき1つのコンテナで動かします。コンテナは、同じエディションのすべてのサーバーで共有するランタイムイメージから作成されます。Minecraftのデータはホスト上に保存されるため、コンテナ内のソフトウェアを更新するときなど、コンテナをいつでも削除・再作成できます。バックアップ、アップデート、コンテナ内ソフトウェアの週次更新はMCSOCが自動で実行します。

> [!NOTE]
> Minecraft サーバーを作成すると、[Minecraft EULA](https://aka.ms/MinecraftEULA)に同意したものとみなされます。  
> MicrosoftおよびMinecraftはMicrosoftグループ企業の商標です。本ソフトウェアは独立したプロジェクトであり、Microsoftとは提携・承認・後援の関係にありません。

## 主な機能

| 機能 | 説明 |
|---|---|
| 複数サーバー | 1つのインスタンス上で複数のMinecraftサーバー (Bedrock / Java) を同時に実行。1サーバーにつき1コンテナ |
| 簡単な管理 | サーバーの作成・起動・停止・削除、状態確認、Minecraftコマンドの送信を、それぞれ1つのコマンドで実行 |
| 共有コンテナイメージ | エディションごとに1つのランタイムイメージ (`mcsoc/java`, `mcsoc/be`) を全コンテナで共有。OS・Java・tmuxのみを含み、Minecraftのデータは含まない |
| データはホスト上 | 各サーバーのデータは`/var/lib/mcsoc/data/NAME`に保存され、コンテナへbind mount。コンテナの削除・再作成でデータには触れない |
| 週次のソフトウェア更新 | コンテナ内のOS / Javaを毎週更新。更新がある場合のみ、有効にしたコンテナだけが対象 |
| バックアップ | **FULL** (サーバーを停止) と **INSTANT** (サーバーは動作したまま、先にワールドを保存) を手動またはスケジュールで実行。FULLバックアップは`mcsoc create`で復元可能 |
| サーバーアプリケーションの更新 | Minecraftサーバーアプリケーションをインターネットまたはローカルファイルから更新。旧サーバーのコピーを保持 |
| 複数のオペレータ | rootと`mcsoc`グループのメンバーがMCSOCを操作可能。MCSOCのファイルはすべてグループ全員が利用可能 |
| リモート操作 | `mcsocremote`でSSH経由で他のホストのコマンドを実行 |

## 動作の仕組み

```mermaid
flowchart LR
    A[オペレータ\nroot / mcsocグループ] -->|mcsocコマンド| B[MCSOCスクリプト]
    C[cron.d\n10分ごと] -->|スケジューラ| B
    B -->|docker compose| D[コンテナ\nユーザー mcsoc]
    B -->|ビルド / 更新| E[共有イメージ\nmcsoc/java / mcsoc/be]
    E -.->|から作成| D
    D <-->|bind mount| F[ホスト上のデータ\n/var/lib/mcsoc/data/NAME]
    B -->|tar| G[バックアップ\n/backup/ms]
```

1. `mcsoc`を実行できるのはrootと`mcsoc`グループのメンバーのみ。サーバーは1台ごとに、そのエディションの共有イメージから作成した1つのコンテナ
2. コンテナ内の`mcsoc`ユーザーは、ホストの`mcsoc`サービスアカウントと同じuid/gidを持つため、データディレクトリのファイルはコンテナの内外で同じユーザーのもの
3. データはホストの`/var/lib/mcsoc/data/NAME`にあり、バックアップ・更新・復元はこのディレクトリに対して行う。コンテナを削除してもデータは残る
4. `/etc/cron.d/mcsoc`の1つのエントリが10分ごとにディスパッチャを実行。データベースから各サーバーのスケジュールを読み、実行時刻になったバックアップと週次のイメージ更新を開始
5. コンテナを停止すると (`mcsoc stop`、`docker stop`、ホストのシャットダウン)、先にMinecraftサーバーの`stop`コマンドで停止するため、ワールドは保存される

## 動作要件

**ホスト OS**
- Ubuntu 22.04 / 24.04 / 26.04
- Enterprise Linux 8 or later (RHEL, AlmaLinux, Rocky Linux)
> [!NOTE]
> Enterprise Linuxは未検証のため、非サポートです。

**依存パッケージ**
- [Docker](https://www.docker.com/) (Composeプラグイン含む)
- unzip, wget, cron, SQLite

> [!IMPORTANT]
> Dockerがない場合は依存関係 (`docker.io`) として自動でインストールされます。事前にDocker公式リポジトリから導入することを推奨します。

**対応するMinecraftのバージョン**
- 26.X
- 1.21.X

## インストール

### Ubuntu (DEB)

#### ビルド済みパッケージを使う

[Releases](../../../releases)から`.deb`パッケージをダウンロードしてインストールします。

```bash
sudo apt update
sudo apt install ./mcsoc_X.X.X-1_all.deb
```

#### ソースからビルドする

```bash
# リポジトリをクローン
git clone https://github.com/kokoroq/mcsoc.git
cd mcsoc

# ビルドツールのインストールとビルド
sudo apt install debhelper dpkg-dev
dpkg-buildpackage -us -uc -b
```

パッケージは1つ上のディレクトリに作成されます (`../mcsoc_X.X.X-1_all.deb`)。

### Enterprise Linux系 (RPM)

DockerはEL標準リポジトリに含まれないため、先に[Docker公式リポジトリ](https://docs.docker.com/engine/install/)を追加してから、[Releases](../../../releases)の`.rpm`をインストールします。

```bash
sudo dnf install ./mcsoc-X.X.X-1.noarch.rpm
```

ソースからビルドする場合は`sudo dnf install rpm-build`の後、`packaging/rpm/build_rpm.sh`を実行します (親ディレクトリに作成されます)。

### MCSOCの更新 (1.2.1以降)

```bash
mcsoc self-update --check   # 新しいバージョンの確認
sudo mcsoc self-update      # GitHub Releasesから取得し、検証してインストール
```

1.2.0からの更新は、一度だけパッケージを手動でインストールしてください。

### 実行できるユーザー

- `mcsoc` / `mcsocremote`を実行できるのは、**root**と**`mcsoc`グループ**のメンバーのみです (`-h`と`-v`は誰でも可)。
- インストールを実行したユーザーは、自動的に`mcsoc`と`docker`グループに追加されます。反映には**再ログイン**(または`newgrp mcsoc`)が必要です。
- 別のオペレータを追加する場合:

```bash
sudo usermod -aG mcsoc,docker ユーザー名
```

詳細 (ファイルの所有者とパーミッション、`mcsoc fix-perms`): [使い方](./usage_ja.md#権限)

### MCSOC 1.1.xからのアップグレード

- v1.1.xより前のバージョンからv1.2.0以降へのアップグレードはサポートされていません。
- v1.1.xより前のバージョンを使用している場合は、Minecraftサーバーを保存した後、コンテナを削除し`mcsoc`をアンインストールして、v1.2.0以降の`mcsoc`を新規インストールしてください。

### アンインストール

```bash
sudo apt remove mcsoc     # ツールのみ削除。コンテナとデータには触れません
sudo apt purge mcsoc      # 設定も削除
```

- MCSOCを削除してもサーバーは停止・削除されません。コンテナは通常のDockerコンテナとして動き続けます。
- **purgeはMinecraftデータとバックアップ** (`/var/lib/mcsoc/data`, `/backup/ms`) **を削除せず**、場所を表示します。不要になったら自分で削除してください。残すものがなければ`mcsoc`アカウントを含めすべて削除されます。
- `mcsoc rm`もサーバーのデータを削除**しません**。`mcsoc cache-clear`を実行するまで`/var/lib/mcsoc/mcsoc_archive/old/`に退避されます。

## ドキュメント

| ドキュメント | 内容 |
| --- | --- |
| [使い方](./usage_ja.md) | コマンド、設定、バックアップ、コンテナ内ソフトウェアの更新、リモート操作、権限、ファイルとログ |
| [開発](./development_ja.md) | プロジェクト構成、パッケージのビルド、バージョン、テスト |

## 言語

**[English](../README.md)**

## ライセンス

MCSOCは`MIT License`で配布されています。[LICENSE](../LICENSE)を参照してください。  

<div align="center">
Copyright © 2023 - present <a href="https://github.com/kokoroq">kokoroq</a>
</div>

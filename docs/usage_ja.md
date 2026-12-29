[English](./usage.md) / [README](./README_ja.md)

# 使い方

サービスは`mcsoc`コマンドを通して提供されます。<br><br>

- Minecraftサーバーを作成する場合は、`mcsoc create`コマンドを実行し、画面の指示に従ってください。<br>
コマンド実行時には、**Minecraftサーバーアプリケーション**または、MCSOCのバックアップサービスで作成した**バックアップデータ**の絶対パスを追加してください。<br>

例: Java Editionを作成する場合
```bash:
mcsoc create java /tmp/server.jar
```
<br>

例: Bedrock Editionを作成する場合
```bash:
mcsoc create be /tmp/bedrock-server-X.XX.XX.XX.zip
```
<br>

- 作成したサーバーを起動する場合は、コンテナ名を指定して`mcsoc start`コマンドを使用します。
```bash:
mcsoc start my_server
```
<br>

- 起動中のサーバーを停止する場合は、コンテナ名を指定して`mcsoc stop`コマンドを使用します。
```bash:
mcsoc stop my_server
```
<br>

- 作成したサーバーを削除する場合は、コンテナ名を指定して`mcsoc rm`コマンドを使用します。
```bash:
mcsoc rm my_server
```
<br>

## 機能

- サーバー上でMinecraftコマンドを実行する場合は、`mcsoc com`コマンドを使用します。
```bash:
mcsoc com my_server "say HELLO!"
```
<br>

## 設定

- サーバーの設定の表示・変更は`mcsoc set`コマンドを使用します。
```bash:
mcsoc set my_server                    # 表示
mcsoc set my_server mem 2G             # Javaのメモリ  (コンテナを再作成)
mcsoc set my_server port 25566         # ホストポート  (コンテナを再作成)
mcsoc set my_server autostart yes      # ホスト起動時に自動起動
mcsoc set my_server backup enable      # 定期バックアップ
mcsoc set my_server imageupdate enable # コンテナ内ソフトウェアの週次更新
```
<br>

## バックアップ

- MCSOCのバックアップには2つの方式があります。
    - **FULL**: サーバーのすべてのデータをバックアップします。バックアップ中、サーバーは停止します。
    - **INSTANT**: サーバーの最小限のデータをバックアップします。サーバーは動作したままですが、ファイルをコピーする間、ワールドの保存を行い、自動保存を一時停止するよう依頼します (整合性のあるコピー)。
        - `mcsoc create`でサポートするバックアップデータは**FULL**のみです。

<br>

- 手動でバックアップする場合は、`mcsoc backup`コマンドを使用します。
```bash:
mcsoc backup full my_server
```

<br>

- 定期バックアップは、サーバー作成時、または後から`mcsoc set my_server backup enable`で有効になります。サーバーの数に応じて、サーバーごとに実行時間が割り当てられます。<br>
    - **FULL**: 週1回 / 午前6:00〜7:00の間に1回実行
    - **INSTANT**: 毎日 / 午前3:00〜5:50の間に1回実行
<br>

`mcsoc schedule [NAME]`で、各サーバーのバックアップ時刻と次回の実行日時 (ホストの時刻) を確認できます。`mcsoc backup`は、DBと完全一致 (大文字・小文字を区別) するコンテナ名のみ受け付けます。

## 状態確認
- MCSOCの状態を確認するには、`mcsoc -s`コマンドを使用します。
```bash:
mcsoc -s
```
- 作成したサーバーの詳細情報を確認するには、`mcsoc info`コマンドを使用します。
```bash:
mcsoc info
```

## ヘルプ
- `mcsoc`コマンドの詳細は、ヘルプを確認してください。
```bash:
mcsoc -h
```
<br>

## コンテナ内ソフトウェアの更新

- コンテナ内のOSとJavaは共有イメージに入っています。更新するには、イメージを再ビルドし、そのイメージからコンテナを再作成します。データには触れません。起動中のサーバーは予告のうえ停止し、再度起動します。
```bash:
mcsoc image update               # 今すぐ: 更新があれば再ビルドし、有効にしたコンテナを再作成
mcsoc image update --force       # 更新がなくても再ビルド
mcsoc image build all            # (手動) イメージのビルド。java / be も指定可。--no-cacheで最新パッケージを取得
mcsoc recreate my_server         # (手動) 最新イメージから再作成。all = すべてのサーバー
mcsoc image ls                   # イメージと、各コンテナが使っているイメージ
mcsoc image rm                   # 未使用のMCSOCイメージを削除 (コンテナが使用中のイメージは残ります)
```
<br>

- **週次更新**: サーバーごとに有効にします (サーバー作成時にも確認されます)。
```bash:
mcsoc set my_server imageupdate enable
```
デフォルトでは毎週日曜の2:00に実行されます。先に、現在のイメージのOSにパッケージ更新があるかを確認し、ある場合のみイメージをビルドするため、無駄にサーバーが再起動することはありません。時刻は`/etc/mcsoc/.config/user.conf`の`IMAGE_UPDATE_WEEKDAY` / `IMAGE_UPDATE_HOUR` / `IMAGE_UPDATE_MINUTE`で変更できます (分は10の倍数)。日付タグ付きの最新`IMAGE_KEEP`個のイメージを保持します。
<br>

- **Minecraftサーバーアプリケーション**自体を更新する場合は、`mcsoc update`を使用します。
```bash:
mcsoc update ./server.jar my_server       # ファイルから
```
<br>

## リモート操作

- SSH経由で他のホストのコマンドを実行する場合は、`/etc/mcsoc/.config/remote.conf`にホストを設定して`mcsocremote`を使用します。両方のホストに同じパッケージをインストールします。`mcsocremote -h`と`mcsocremote -hm`も参照してください。
```bash:
mcsocremote --setup-key                   # SSH公開鍵をリモートホストへコピー (初回のみ)
mcsocremote start my_server
mcsocremote com my_server "say HELLO!"
```
<br>

`self-update`は`mcsocremote`から実行できません。対象ホストにログインして実行してください。

## タイムゾーン

コンテナはホストのタイムゾーンを使います。コンテナの作成時に反映されるため、アップグレード後やホストのタイムゾーン変更後は`mcsoc recreate コンテナ名`を実行してください。特定のコンテナだけ別のタイムゾーンにする場合は、`/var/lib/mcsoc/mcsoc_archive/コンテナ名/.env`に`MCSOC_TZ=Europe/London`を追加して作り直します。

## 権限

MCSOCを実行できるユーザーと、オペレータの追加方法は[インストール](./README_ja.md#実行できるユーザー)に記載しています。権限に関するその他の内容はここにまとめます。

> [!NOTE]
> `docker`グループはホスト上でroot相当の権限を持ちます。`mcsoc`グループは「MCSOCを使えるユーザー」と「Minecraftデータ(`/var/lib/mcsoc`, `/backup/ms`)を読み書きできるユーザー」を制御しますが、`docker`グループのメンバーが`docker`を直接使うことまでは防げません。

コンテナは操作したユーザーではなく、システムアカウント`mcsoc`で動作します。そのため、どのオペレータでも全サーバーを管理できます。MCSOCのファイルはすべて`mcsoc`グループに属し、グループ全員が利用できます (ファイルは`660`、ディレクトリは`2770`)。それ以外のユーザーはアクセスできません。`/opt/mcsoc`のスクリプトはrootの所有のままです。

Minecraftサーバーは独自のパーミッションでファイルを作成するため、グループが使えない場合があります。MCSOCはサーバーの削除・更新・バックアップの前に自動で修復します。手動で修復する場合:

```bash:
mcsoc fix-perms my_server      # 1台 (または: mcsoc fix-perms  ですべて)
```

## ファイルとディレクトリ

| パス | 内容 |
|---|---|
| `/var/lib/mcsoc/data/NAME` | 各サーバーのMinecraftデータ (コンテナへbind mount) |
| `/var/lib/mcsoc/mcsoc_archive/NAME` | 各サーバーの設定 (`.env`)。`old/`は削除したサーバーのごみ箱 |
| `/var/lib/mcsoc/mcsoc.sqlite3` | MCSOCのデータベース |
| `/backup/ms/NAME` | バックアップ (`full/`, `instant/`) と`mcsoc update`が作成するコピー |
| `/etc/mcsoc/.config/user.conf` | MCSOCの設定 (バックアップの世代数、予告時間、イメージ更新の時刻など) |
| `/opt/mcsoc` | スクリプト、ライブラリ、イメージ / composeの定義 (rootの所有) |

## ログ

`/var/log/mcsoc/mcsoc.log`には、`mcsoc`コマンドの実行 (日時・ユーザー・結果)、エラー、バックアップ、MCSOC自体の更新が記録されます。`mcsoc log [行数]`で表示できます。

> `mcsoc`グループはMCSOCの設定とデータを変更できます (通常は`docker`グループにも所属します)。ホストの管理者と同等に扱ってください。ログは、このメンバーによる改ざんを防ぐものではありません。

| ファイル | 内容 |
|---|---|
| `/var/log/mcsoc/scheduler.log` | 定期バックアップと週次のイメージ更新 |
| `/var/log/mcsoc/NAME/app_update_<yyyymmdd_hhmmss>.log` | 各サーバーのサーバーアプリケーション更新 |
| `/var/log/mcsocremote/mcsocremote.log` | `mcsocremote` |

ログはlogrotateにより毎週ローテーションされます (8世代)。

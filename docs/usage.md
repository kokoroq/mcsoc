[日本語](./usage_ja.md) / [README](../README.md)

# Usage

Services are provided through `mcsoc` command.<br><br>

- To create a Minecraft server, run the `mcsoc create` command and follow the instructions on the display.<br>
When running the command, add the absolute path to the **Minecraft server application** or **the backup data** created by MCSOC Backup service.<br>

e.g. If you are creating Java Edition
```bash:
mcsoc create java /tmp/server.jar
```
<br>

e.g. If you are creating Bedrock Edition
```bash:
mcsoc create be /tmp/bedrock-server-X.XX.XX.XX.zip
```
<br>

- To start the created server, use the `mcsoc start` command with the container name.
```bash:
mcsoc start my_server
```
<br>

- To stop the running server, use the `mcsoc stop` command with the container name.
```bash:
mcsoc stop my_server
```
<br>

- To delete the created server, use the `mcsoc rm` command with the container name.
```bash:
mcsoc rm my_server
```
<br>

## Function

- To run Minecraft commands on the server, use the `mcsoc com` command.
```bash:
mcsoc com my_server "say HELLO!"
```
<br>

## Settings

- To show or change the settings of a server, use the `mcsoc set` command.
```bash:
mcsoc set my_server                    # show
mcsoc set my_server mem 2G             # Java heap size  (re-creates the container)
mcsoc set my_server port 25566         # host port       (re-creates the container)
mcsoc set my_server autostart yes      # start with the host
mcsoc set my_server backup enable      # scheduled backup
mcsoc set my_server imageupdate enable # weekly update of the software in the container
```
<br>

## Backup

- There are two ways to backup by MCSOC.
    - **FULL**: Backup all data on the server. During backup, the server is stopped.
    - **INSTANT**: Backup minimal data on the server. The server keeps running, but it is asked to flush the world and pause saving while the files are copied (consistent copy).
        - Backup data supported by `mcsoc create` is only for **FULL**.

<br>

- To backup manually, use the `mcsoc backup` command.
```bash:
mcsoc backup full my_server
```

<br>

- Scheduled backup is enabled when you create the server, or later with `mcsoc set my_server backup enable`. Each server gets its own time slot according to the number of servers.<br>
    - **FULL**:  Once a week / One run between 6:00 and 7:00 am.
    - **INSTANT**: Everyday / One run between 3:00 and 5:50 am.
<br>

`mcsoc schedule [NAME]` shows when each server is backed up and the next run of each backup (host time). `mcsoc backup` only accepts a name that matches the database exactly (case sensitive).

## Status
- To check the status of MCSOC, use the `mcsoc -s` command.
```bash:
mcsoc -s
```
- To see detailed information about the server you have created, use the `mcsoc info` command.
```bash:
mcsoc info
```

## Help
- For more information on the `mcsoc` command, check the help.
```bash:
mcsoc -h
```
<br>

## Updating the software in the containers

- The OS and Java inside a container live in the shared image. To update them, the image is rebuilt and the containers are re-created from it. The data is not touched; a running server is warned, stopped, and started again.
```bash:
mcsoc image update               # now: rebuild when updates are available, re-create the containers that enabled it
mcsoc image update --force       # rebuild even if no update is available
mcsoc image build all            # (manual) build the image, java / be can be given. --no-cache gets fresh packages
mcsoc recreate my_server         # (manual) re-create from the latest image. all = every server
mcsoc image ls                   # the images and the image each container uses
mcsoc image rm                   # delete unused MCSOC images (images used by a container are kept)
```
<br>

- **Weekly update**: enable it for each server (it is asked when the server is created).
```bash:
mcsoc set my_server imageupdate enable
```
By default it runs every Sunday at 2:00. It first checks whether the OS in the current image has package updates, and builds the image only if it has, so the servers are not restarted for nothing. Change the time with `IMAGE_UPDATE_WEEKDAY` / `IMAGE_UPDATE_HOUR` / `IMAGE_UPDATE_MINUTE` (the minute must be a multiple of 10) in `/etc/mcsoc/.config/user.conf`. The newest `IMAGE_KEEP` dated images are kept.
<br>

- To update the **Minecraft server application** itself, use `mcsoc update`.
```bash:
mcsoc update ./server.jar my_server       # from a file
```
<br>

## Remote control

- To run the commands on another host over SSH, set the host in `/etc/mcsoc/.config/remote.conf` and use `mcsocremote`. The same package is installed on both hosts. See `mcsocremote -h` and `mcsocremote -hm`.
```bash:
mcsocremote --setup-key                   # copy your SSH public key to the remote host (once)
mcsocremote start my_server
mcsocremote com my_server "say HELLO!"
```
<br>

`self-update` is not available through `mcsocremote`: log in to the host and run it there.

## Time zone

Containers use the time zone of the host. It is applied when a container is created, so run `mcsoc recreate NAME` after upgrading or after changing the host's time zone. To use another zone for one container, add `MCSOC_TZ=Europe/London` to `/var/lib/mcsoc/mcsoc_archive/NAME/.env` and recreate it.

## Permissions

Who may run MCSOC, and how to add an operator, is described in [Installation](../README.md#who-can-run-mcsoc). The rest of the permission model is here.

> [!NOTE]
> The `docker` group is root-equivalent on the host. The `mcsoc` group controls who may use MCSOC and who can read and write the Minecraft data (`/var/lib/mcsoc`, `/backup/ms`), but it cannot stop a member of the `docker` group from using `docker` directly.

The containers run as the system account `mcsoc` (not as the operator), so any operator can manage any server. All MCSOC files belong to the group `mcsoc` and are usable by all of its members (files `660`, directories `2770`); nobody else has access. The scripts in `/opt/mcsoc` stay owned by root.

The Minecraft server creates files with permissions of its own, which the group could not use. MCSOC repairs them by itself before it deletes, updates or backs up a server. To repair them by hand:

```bash:
mcsoc fix-perms my_server      # one server (or: mcsoc fix-perms  for everything)
```

## Files and directories

| Path | Content |
|---|---|
| `/var/lib/mcsoc/data/NAME` | Minecraft data of each server (bind-mounted into the container) |
| `/var/lib/mcsoc/mcsoc_archive/NAME` | Settings of each server (`.env`). `old/` is the trash of deleted servers |
| `/var/lib/mcsoc/mcsoc.sqlite3` | MCSOC database |
| `/backup/ms/NAME` | Backups (`full/`, `instant/`) and the copies made by `mcsoc update` |
| `/etc/mcsoc/.config/user.conf` | MCSOC settings (backup rotation, announcement time, image update time ...) |
| `/opt/mcsoc` | Scripts, libraries and the image / compose definitions (owned by root) |

## Logs

`/var/log/mcsoc/mcsoc.log` records every `mcsoc` command (time, user, result), errors, backups and self-updates. Show it with `mcsoc log [LINES]`.

> The `mcsoc` group can change MCSOC's settings and data (and its members are normally in the `docker` group): treat its members as administrators of the host. The log is not tamper-proof against them.

| File | Content |
|---|---|
| `/var/log/mcsoc/scheduler.log` | Scheduled backups and the weekly image update |
| `/var/log/mcsoc/NAME/app_update_<yyyymmdd_hhmmss>.log` | Server application updates of each server |
| `/var/log/mcsocremote/mcsocremote.log` | `mcsocremote` |

The logs are rotated weekly (8 generations) by logrotate.

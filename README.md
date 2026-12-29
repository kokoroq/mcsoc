<!--
########################################################################
# Minecraft Complex Server Operator for Container (MCSOC)
#
# Copyright (c) 2023-2026 kokoroq.
#
#
#                       README - English                      
#
#
#
########################################################################
-->

<div align="center">

# MCSOC tool

**Run and manage Minecraft servers on containers**

A command line tool that creates, backs up, updates and operates multiple Minecraft servers (Bedrock / Java) in containers, each with a single command

[Overview](#overview) / 
[Features](#key-features) / 
[Installation](#installation) / 
[Usage](./docs/usage.md) / 
[Development](./docs/development.md) / 

</div>

---

## Overview

**MCSOC** (Minecraft Complex Server Operator for Container) runs every Minecraft server in its own container, created from a runtime image that is shared by all servers of the same edition. The Minecraft data stays on the host, so a container can be deleted and re-created at any time, for example to update the software inside it. Backups, updates and the weekly software update of the containers are scheduled by MCSOC itself.

> [!NOTE]
> Creating a Minecraft server means you accept the [Minecraft EULA](https://aka.ms/MinecraftEULA).  
> Microsoft and Minecraft are trademarks of the Microsoft group of companies. This software is an independent project and is not affiliated with, endorsed by, or sponsored by Microsoft.

## Key Features

| Feature | Description |
|---|---|
| Multi servers | Run multiple Minecraft servers (Bedrock / Java) at the same time on a single instance, one container per server |
| Easy management | Create, start, stop and delete servers, check the status and send Minecraft commands with one command each |
| Shared container image | One runtime image per edition (`mcsoc/java`, `mcsoc/be`) is shared by all containers. It contains only the OS, Java and tmux, never Minecraft data |
| Data on the host | The data of each server is kept in `/var/lib/mcsoc/data/NAME` and bind-mounted into the container. Deleting or re-creating a container never touches it |
| Weekly software update | The OS / Java inside the containers is updated every week, only when updates are available, and only for the containers that enabled it |
| Backup | **FULL** (the server stops) and **INSTANT** (the server keeps running, the world is flushed first) backups, manual or scheduled. A FULL backup can be restored with `mcsoc create` |
| Server application update | Update the Minecraft server application from the internet or from a local file. A copy of the old server is kept |
| Multiple operators | Root and the members of the `mcsoc` group can operate MCSOC. Every MCSOC file is usable by the whole group |
| Remote control | Run the commands on another host over SSH with `mcsocremote` |

## How It Works

```mermaid
flowchart LR
    A[Operator\nroot / mcsoc group] -->|mcsoc command| B[MCSOC scripts]
    C[cron.d\nevery 10 minutes] -->|scheduler| B
    B -->|docker compose| D[Container\nuser mcsoc]
    B -->|build / update| E[Shared image\nmcsoc/java / mcsoc/be]
    E -.->|created from| D
    D <-->|bind mount| F[Data on the host\n/var/lib/mcsoc/data/NAME]
    B -->|tar| G[Backups\n/backup/ms]
```

1. Only root and the members of the `mcsoc` group can run `mcsoc`. Every server is one container created from the shared image of its edition
2. The user `mcsoc` inside the container has the same uid/gid as the `mcsoc` service account of the host, so the files in the data directory belong to the same user inside and outside the container
3. The data lives in `/var/lib/mcsoc/data/NAME` on the host. Backups, updates and restores work on that directory; deleting a container keeps it
4. One entry in `/etc/cron.d/mcsoc` runs a dispatcher every 10 minutes. It reads the schedule of every server from the database and starts the backups and the weekly image update that are due
5. When a container is stopped (`mcsoc stop`, `docker stop`, host shutdown), the Minecraft server is stopped with its own `stop` command first, so the world is saved

## Requirements

**Host OS**
- Ubuntu 22.04 / 24.04 / 26.04
- Enterprise Linux 8 or later (RHEL, AlmaLinux, Rocky Linux)
> [!NOTE]
> Enterprise Linux has not been validated and is therefore not supported.

**Dependencies**
- [Docker](https://www.docker.com/) with the Compose plugin
- unzip, wget, cron, SQLite

> [!IMPORTANT]
> Docker is installed as a dependency (`docker.io`) if it is missing. Installing it from the Docker official repository beforehand is recommended.

**Supported Minecraft versions**
- 26.X
- 1.21.X

## Installation

### Ubuntu (DEB)

#### Using the prebuilt package

Download the `.deb` package from [Releases](../../releases) and install it.

```bash
sudo apt update
sudo apt install ./mcsoc_X.X.X-1_all.deb
```

#### Building from source

```bash
# Clone the repository
git clone https://github.com/kokoroq/mcsoc.git
cd mcsoc

# Install the build tools & build
sudo apt install debhelper dpkg-dev
dpkg-buildpackage -us -uc -b
```

The package is created in the parent directory (`../mcsoc_X.X.X-1_all.deb`).

### Enterprise Linux family (RPM)

Docker is not part of the EL repositories: add the [Docker official repository](https://docs.docker.com/engine/install/) first, then install the `.rpm` from [Releases](../../releases).

```bash
sudo dnf install ./mcsoc-X.X.X-1.noarch.rpm
```

To build it from source: `sudo dnf install rpm-build`, then `packaging/rpm/build_rpm.sh` (the package is created in the parent directory).

### Updating MCSOC (1.2.1 or later)

```bash
mcsoc self-update --check   # is there a new version?
sudo mcsoc self-update      # download from GitHub Releases, verify and install
```

Upgrading from 1.2.0 has to be done once by hand with the package.

### Who can run MCSOC

- Only **root** and the members of the **`mcsoc` group** can run `mcsoc` / `mcsocremote` (`-h` and `-v` are open to everyone).
- The user who ran the installation is added to the `mcsoc` and `docker` groups automatically. **Log in again** (or run `newgrp mcsoc`) to apply it.
- To add another operator:

```bash
sudo usermod -aG mcsoc,docker USER_NAME
```

Details (file ownership and permissions, `mcsoc fix-perms`): [Usage](./docs/usage.md#permissions)

### Upgrading from MCSOC 1.1.x

- Upgrading from versions earlier than v1.1.x to v1.2.0 or later is not supported.
- If you are using a version earlier than v1.1.x, please back up your Minecraft server, delete the container, uninstall `mcsoc`, and then perform a fresh installation of `mcsoc` v1.2.0 or later.

### Uninstallation

```bash
sudo apt remove mcsoc     # removes the tool; containers and data are NOT touched
sudo apt purge mcsoc      # also removes the settings
```

- Removing MCSOC never stops or deletes your servers: the containers keep running as plain Docker containers.
- **Purge keeps your Minecraft data and backups** (`/var/lib/mcsoc/data`, `/backup/ms`) and tells you where they are. Delete them yourself when you no longer need them. If there is nothing to keep, everything including the `mcsoc` account is removed.
- `mcsoc rm` does **not** delete the data of a server either. It is moved to `/var/lib/mcsoc/mcsoc_archive/old/` until you run `mcsoc cache-clear`.

## Documentation

| Document | Content |
| --- | --- |
| [Usage](./docs/usage.md) | Commands, settings, backup, updating the software in the containers, remote control, permissions, files and logs |
| [Development](./docs/development.md) | Project structure, building the package, version, tests |

## Language

**[Japanese - 日本語](./docs/README_ja.md)**

## License

MCSOC is distributed under `MIT License`. See [LICENSE](./LICENSE)  

<div align="center">
Copyright © 2023 - present <a href="https://github.com/kokoroq">kokoroq</a>
</div>

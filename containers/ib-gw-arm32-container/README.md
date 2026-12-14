# IB Gateway ARM32 container

The IB Gateway and VNC desktop for a Raspberry Pi with a **32-bit OS on a 64-bit kernel**. Despite the name, the image and its Java are 64-bit. Only the host's OS is 32-bit.

## Host requirements

- 64-bit ARM CPU and a 64-bit kernel: `uname -m` prints `aarch64`. If it prints `armv7l`, add `arm_64bit=1` to `/boot/firmware/config.txt` and reboot.
- Docker Engine with the `docker compose` v2 plugin.
- A synchronised clock (`timedatectl`). Logins fail if the time is wrong.
- Not yet tested on a real Raspberry Pi.

## Run it

Create a `.env` file in this folder (it isn't in git):

```ini
VNC_PASSWORD=choose-a-password
DOWNLOAD_LINK=https://download2.interactivebrokers.com/installers/ibgateway/latest-standalone/ibgateway-latest-standalone-linux-arm.sh
```

```bash
docker compose up -d --build
docker compose logs -f
```

Then connect a VNC client to port 5900 and log in to the Gateway.

## What's different

Compared with [IB Gateway ARM64 container](../ib-gw-arm-container/README.md):

- **`platform: linux/arm64` is required.** A 32-bit Docker would otherwise pick a 32-bit image.
- **The build checks that Java is 64-bit** and stops if it isn't.
- **Own names:** container `hdls-gw-arm32`, network `headless-network-bridge-arm32`, subnet `172.20.1.0/24`. The host ports are the same (4001 live, 4002 paper, 5900 VNC), so it still can't run next to the other containers.

The programs and `entrypoint.sh` are the same.

## Environment variables

| Variable | Set in | Why it's there |
|---|---|---|
| `VNC_PASSWORD` | `.env` | Password for VNC. Compose refuses to start without it. Only the first 8 characters count |
| `VNC_PORT` | compose (5900) | Port x11vnc listens on. If you change it, change `ports:` too |
| `DISPLAY` | Dockerfile (`:1`) | Tells graphical programs to use the Xvfb screen |
| `JAVA_HOME` | Dockerfile | Where the 64-bit ARM Java is unpacked: `/opt/java/zulu-fx-jre` |
| `INSTALL4J_JAVA_HOME_OVERRIDE` | Dockerfile | Makes the installer and the Gateway launcher use that Java |
| `INSTALL4J_DISABLE_BUNDLED_JRE` | Dockerfile (`true`) | Makes the installer skip the Java it brings |

Build arguments, used only while the image is built:

| Argument | Set in | Why it's there |
|---|---|---|
| `DOWNLOAD_LINK` | `.env` | Address of the Gateway installer. The build stops without it |
| `JRE_URL`, `JRE_SHA256` | Dockerfile | Which Java to download, and its checksum |

## Good to know

The `.env` example above uses IBKR's ARM installer, which includes a 64-bit ARM Java 25.0.5 with JavaFX (checked 2026-12-14). The separate Java download is probably no longer needed. Not tested with a build.

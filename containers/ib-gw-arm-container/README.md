# IB Gateway ARM64 container

The same IB Gateway and VNC desktop as [IB Gateway container](../ib-gw-container/README.md), built for 64-bit ARM (Raspberry Pi OS 64-bit).

## Host requirements

- 64-bit ARM CPU and a 64-bit OS: `dpkg --print-architecture` prints `arm64`.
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

- **Platform:** `linux/arm64`. An x86 machine needs QEMU emulation to build or run it.
- **Java:** the build downloads an ARM build of Azul Zulu 25.0.5 with JavaFX, checks its SHA-256, and makes the Gateway use it. The x86-64 installer's own Java can't run on ARM.
- **Installer:** its address comes from `.env` instead of being fixed in the Dockerfile.

The programs, `entrypoint.sh`, ports (4001 live, 4002 paper, 5900 VNC), network and container name (`hdls-gw`) are the same.

## Environment variables

| Variable | Set in | Why it's there |
|---|---|---|
| `VNC_PASSWORD` | `.env` | Password for VNC. Compose refuses to start without it. Only the first 8 characters count |
| `VNC_PORT` | compose (5900) | Port x11vnc listens on. If you change it, change `ports:` too |
| `DISPLAY` | Dockerfile (`:1`) | Tells graphical programs to use the Xvfb screen |
| `JAVA_HOME` | Dockerfile | Where the ARM Java is unpacked: `/opt/java/zulu-fx-jre` |
| `INSTALL4J_JAVA_HOME_OVERRIDE` | Dockerfile | Makes the installer and the Gateway launcher use that Java |
| `INSTALL4J_DISABLE_BUNDLED_JRE` | Dockerfile (`true`) | Makes the installer skip the Java it brings |

Build arguments exist only while the image is built. Changing one needs `docker compose up -d --build`.

| Argument | Set in | Why it's there |
|---|---|---|
| `DOWNLOAD_LINK` | `.env` | Address of the Gateway installer. The build stops without it |
| `JRE_URL`, `JRE_SHA256` | Dockerfile | Which Java to download, and its checksum. Update both when IBKR requires a newer version |

## Good to know

- **IBKR has an ARM installer** (checked 2026-12-14), the one in the `.env` example above. It includes an ARM Java 25.0.5 with JavaFX, so the separate Java download and both `INSTALL4J_*` variables are probably no longer needed. Not tested with a build.

# IB Gateway container

Runs **IB Gateway** (latest channel), the desktop program that TWS API clients connect to. It needs a screen and a manual login, so the container also has a small desktop you reach over VNC.

## Run it

Create a `.env` file in this folder (it isn't in git):

```ini
VNC_PASSWORD=choose-a-password
```

```bash
docker compose up -d --build
docker compose logs -f
```

Then connect a VNC client to port 5900 and log in to the Gateway.

## Software

| Program | Role |
|---|---|
| IB Gateway | Main process, in `/opt/ibgw`. The installer brings its own Java |
| Xvfb, x11vnc | Virtual 1280x800 screen and VNC access to it |
| JWM | Window manager: taskbar and menu, configured in `jwmrc` |
| xterm, Firefox ESR | Terminal and browser on that desktop. xterm reopens if closed |
| Python 3, pip | For manual use. Nothing starts them |
| tini | Docker runs it as PID 1 (`init: true`) to pass on stop signals and clean up dead processes |

## Startup

`entrypoint.sh` starts Xvfb, x11vnc, JWM and xterm in the background, then replaces itself with the Gateway. If the Gateway exits, the container exits and Docker restarts it (`unless-stopped`). Then log in again over VNC.

## Compose settings

- **Ports:** 4001 API live, 4002 API paper, 5900 VNC. All are open on every host interface, and the API has no password.
- **`shm_size: 1g`:** Firefox needs more shared memory than Docker's 64 MB default.
- **Network:** `172.20.0.0/24`.
- **No volumes:** Gateway settings survive a restart but are lost when the container is recreated.

## Environment variables

| Variable | Set in | Why it's there |
|---|---|---|
| `VNC_PASSWORD` | `.env` | Password for VNC, which gives full control of the Gateway. Compose refuses to start without it. VNC uses only the first 8 characters |
| `VNC_PORT` | compose (5900) | Port x11vnc listens on. If you change it, change `ports:` too |
| `DISPLAY` | Dockerfile (`:1`) | Tells graphical programs to use the Xvfb screen. Removed during the install so the installer doesn't look for a screen |

## Good to know

- API clients outside the container don't arrive from `127.0.0.1`. In the Gateway's API settings, turn off "Allow connections from localhost only" or add them as trusted IPs.
- The build downloads the installer from IBKR, so each rebuild without cache gets the current version.
- It can't run next to the other containers in this folder: the ports clash, and some also share the name `hdls-gw`.

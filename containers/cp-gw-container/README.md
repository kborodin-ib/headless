# CP Gateway container

Runs IBKR's **Client Portal Gateway**: a small Java web server that accepts Web API calls on port 5000 and forwards them to `https://api.ibkr.com`. You log in with a browser at `https://<docker host>:5000`. It uses the certificate shipped with the gateway, so the browser warns about it.

## Run it

Create a `.env` file in this folder (it isn't in git):

```ini
VNC_PASSWORD=choose-a-password
IP_ADDRESS=172.20.*
```

```bash
docker compose up -d --build
docker compose logs -f
```

Then log in at `https://<docker host>:5000`.

## Software

| Program | Role |
|---|---|
| Client Portal Gateway | Main process. Downloaded from IBKR at build time into `/opt/cpgw` |
| Java 8 JRE | Runs the gateway. Comes with the base image |
| Xvfb, x11vnc | Virtual screen and VNC access to it |
| tini | Docker runs it as PID 1 (`init: true`) to pass on stop signals and clean up dead processes |

The VNC screen is empty: Firefox and the window manager are commented out, and the gateway has no window. Only port 5000 is needed for normal use.

## Startup

`entrypoint.sh` starts Xvfb and x11vnc, adds `IP_ADDRESS` to the gateway's allow list, then replaces itself with the gateway. If the gateway exits, the container exits and Docker restarts it (`unless-stopped`).

## Compose settings

- **Ports:** 5000 gateway (HTTPS), 5900 VNC. This is plain VNC, not noVNC as the comment in the file says.
- **Network:** fixed subnet `172.20.0.0/24`, so the address to allow is known in advance.
- **`shm_size: 1g`:** meant for Firefox, which isn't installed now.
- **No volumes:** changes inside the container are lost when it's recreated.

## Environment variables

| Variable | Set in | Why it's there |
|---|---|---|
| `VNC_PASSWORD` | `.env` | Password for VNC. The entrypoint stops if it's empty. VNC uses only the first 8 characters |
| `IP_ADDRESS` | `.env` | Client address added to `ips: allow` in `conf.yaml`. By default the gateway accepts only `192.*`, `131.216.*` and `127.0.0.1`, but calls from the Docker host arrive from the bridge network, `172.20.*`. A client on another machine usually keeps its own address, so use that instead |
| `VNC_PORT` | compose (5900) | Port x11vnc listens on. If you change it, change `ports:` too |
| `DISPLAY` | Dockerfile (`:1`) | Tells graphical programs to use the Xvfb screen. The entrypoint also has `:1` hardcoded |
| `CONF` | Dockerfile | Path of the `conf.yaml` the entrypoint edits. The gateway's start command has its own fixed path |

The Dockerfile defaults (`changeme`, `127.0.0.1`) apply only with plain `docker run`. Compose always passes its own values, even empty ones.

## Good to know

- It can't run next to the IB Gateway containers: they share port 5900, and most share the container name `hdls-gw`.

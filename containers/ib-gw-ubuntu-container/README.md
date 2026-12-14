# IB Gateway Ubuntu container

Runs **IB Gateway** (stable channel by default) together with a **stress test** that holds many market data subscriptions until the Gateway fails.

## Run it

The build needs two folders from outside this one (Docker Compose 2.17 or newer):

- `install_ibapi`, two levels up in this repository. Set `IBAPI_INSTALLER_DIR` if it's elsewhere.
- The case folder `gateway_stress_test_ubuntu`, with `gateway_stress_test.py` and `ibkr_stock_contracts_300.json`. **It isn't in this repository.** Get it separately and set `CASES_ROOT` to the folder that contains it.

Copy `.env.example` to `.env`, set `VNC_PASSWORD` and `CASES_ROOT`, then:

```bash
docker compose up -d --build
docker compose logs -f
```

Then connect a VNC client to port 5900 and log in to the Gateway.

## Software

| Program | Role |
|---|---|
| IB Gateway | In `/opt/ibgw`, with its own Java. Installed version is in `/opt/ibgw/VERSION` |
| `gateway_stress_test.py` | The test, in `/opt/case`. Waits for the VNC login, then subscribes |
| ibapi in a Python venv | TWS API client, installed by `install_ibapi/ibapi_case_setup.py` |
| protobuf-compiler | Compiles the API's protobuf files during the build |
| Xvfb, x11vnc, JWM, xterm | Virtual screen, VNC access, window manager, terminal |
| Firefox | From Mozilla's repository, because Ubuntu's package needs snap, which doesn't work in a container |

## Startup

`entrypoint.sh` starts the desktop, writes the Java heap size, then starts the Gateway and the test. Unlike the other containers, it stays running as a supervisor: if the Gateway dies, it logs `GW_EXIT` and the container stays up so the crash can be recorded. The Gateway isn't started again until you restart the container.

## Compose settings

- **Ports:** 4001 API live, 4002 API paper, 5900 VNC.
- **Memory:** hard limit of 1536 MB without swap, like a cloud container.
- **Volume:** the case folder on the Docker host is mounted as the log folder, so logs are kept.
- **Extra build folders:** `installer` (the ibapi setup script) and `case` (the test script and contract list).

## Environment variables

Only `VNC_PASSWORD` is required. The rest have defaults in `compose.yaml` and can be set in `.env`.

### Build time

Changing these needs `docker compose up -d --build`.

| Variable | Default | Why it's there |
|---|---|---|
| `CASE_NAME` | `gateway_stress_test_ubuntu` | Which case folder to build in. Also the image tag |
| `IBAPI_VERSION` | `latest` | TWS API version to install |
| `IBGW_INSTALLER_URL` | stable channel | Which Gateway to install, to compare stable and latest |
| `CASES_ROOT` | `../../../../api/cases` | Where the case folders are. Also used for the log mount |
| `IBAPI_INSTALLER_DIR` | `../../install_ibapi` | Where the ibapi setup script is |

### Desktop and Gateway

| Variable | Default | Why it's there |
|---|---|---|
| `VNC_PASSWORD` | none | Password for VNC. Only the first 8 characters count |
| `VNC_PORT` | 5900 | Port x11vnc listens on. Fixed in compose |
| `TZ` | `UTC` | Time zone of the local times in the logs |
| `IBGW_MEM_LIMIT` | `1536m` | Memory limit of the container. Above it the Gateway is killed |
| `IBGW_JAVA_HEAP` | `250m` | Gateway's maximum Java heap (IBKR ships 768m). `auto` lets Java choose 25% of the limit |
| `KEEP_ALIVE_AFTER_GW_EXIT` | 1 | Keeps the container and VNC up after a crash, to look around |

### Stress test

These are variables so that a test can be changed without a rebuild. Times are in seconds.

| Variable | Default | Why it's there |
|---|---|---|
| `STRESS_ENABLED` | 1 | Start the test with the container. 0 gives a plain Gateway |
| `STRESS_SCRIPT` | `gateway_stress_test.py` | Script to run |
| `STRESS_HOST`, `STRESS_PORT` | `127.0.0.1`, 4002 | Where the API is. 4002 is paper, 4001 live |
| `STRESS_CLIENT_ID` | 101 | API client ID. Must differ from other connected clients |
| `STRESS_CONTRACTS_FILE` | `ibkr_stock_contracts_300.json` | Contracts to subscribe to |
| `STRESS_NUM_REQUESTS` | 300 | Number of subscriptions, i.e. the load |
| `STRESS_MKT_DATA_TYPE` | 3 | 1 live, 2 frozen, 3 delayed, 4 delayed-frozen |
| `STRESS_GENERIC_TICKS` | empty | Extra tick types. Empty means standard level 1 data |
| `STRESS_SUB_RATE` | 40 | Subscriptions per second, kept under IBKR's limit of 50 messages |
| `STRESS_START_DELAY` | 5 | Pause between connecting and subscribing |
| `STRESS_CONNECT_WAIT` | 1800 | Time you have to log in over VNC |
| `STRESS_CONNECT_TIMEOUT` | 20 | Limit for one connection attempt |
| `STRESS_RECONNECT_DELAY` | 10 | Pause between reconnect attempts |
| `STRESS_CRASH_AFTER` | 300 | Failed reconnects for this long count as a crash |
| `STRESS_PROBE_INTERVAL` | 10 | How often to check that the Gateway answers |
| `STRESS_HANG_AFTER` | 120 | No answer for this long counts as a disconnect |
| `STRESS_REPORT_INTERVAL` | 60 | Time between rows in the CSV log |
| `STRESS_STALE_AFTER` | 300 | A contract without ticks for this long counts as stale |
| `STRESS_PASS_HOURS` | 2.5 | Hours the Gateway must last to pass |
| `STRESS_MAX_DURATION` | 0 | Stops the test after this time. 0 means run until a crash |
| `STRESS_LOG_LEVEL` | `INFO` | How much detail is logged |
| `STRESS_LOG_DIR` | `/opt/case/logs` | Log folder, the mounted one. Fixed in compose |
| `STRESS_LOG_UID`, `STRESS_LOG_GID` | 1000 | Owner of the log files, so they don't belong to root on the host |

### Set in the Dockerfile

You don't need to change these.

| Variable | Why it's there |
|---|---|
| `DISPLAY` (`:1`) | Tells graphical programs to use the Xvfb screen |
| `DEBIAN_FRONTEND` | Stops `apt` from asking questions during the build |
| `CASE_DIR` | Fixed path `/opt/case`, whatever the case is called |
| `VIRTUAL_ENV`, `PATH` | Make `python` and `pip` use the case's venv everywhere |

## Good to know

- After the first build, edits to the test script need another `docker compose up -d --build`, because it's copied into the image.
- It can't run next to the other containers in this folder: the ports clash.

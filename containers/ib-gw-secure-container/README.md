# IB Gateway secure container

Runs **IB Gateway** (stable channel by default) that can be reached only through an **SSH tunnel**. The TWS API and VNC ports are open on the container's localhost and nowhere else. SSH is the only port published on the Docker host.

It's based on [IB Gateway Ubuntu container](../ib-gw-ubuntu-container/README.md), without the stress test, ibapi and memory settings.

## How a client connects

```text
client machine                     container
localhost:4002 --- SSH tunnel ---> sshd (port 22) ---> 127.0.0.1:4002 IB Gateway
localhost:5900 --- SSH tunnel ---> sshd (port 22) ---> 127.0.0.1:5900 VNC
```

The SSH server runs inside the container, so the Gateway sees every client as `127.0.0.1`. Its "Allow connections from localhost only" setting can stay on.

## Run it

Copy `.env.example` to `.env` and set at least these two:

```ini
VNC_PASSWORD=choose-a-password
SSH_AUTHORIZED_KEYS="ssh-ed25519 AAAA... you@laptop"
```

`SSH_AUTHORIZED_KEYS` is the content of your public key file, for example `~/.ssh/id_ed25519.pub`. If you have no key, create one with `ssh-keygen -t ed25519`.

```bash
docker compose up -d --build
docker compose logs | grep entrypoint
```

The log shows the fingerprint of the SSH host key. Compare it with the one SSH shows on your first connection.

## Connect

On the client machine, open the tunnel and leave it running:

```bash
ssh -N -p 2222 \
  -L 127.0.0.1:4002:127.0.0.1:4002 \
  -L 127.0.0.1:5900:127.0.0.1:5900 \
  tunnel@DOCKER_HOST
```

1. Connect a VNC client to `localhost:5900` and log in to the Gateway.
2. Connect the API client to `localhost:4002` (paper). For a live account, forward port 4001 instead.

- `-N` is required. The account has no shell, so SSH without it fails.
- Use `127.0.0.1` as the target address, not `localhost`. The server allows only the exact addresses.
- If a local port is taken, change the first number, e.g. `-L 127.0.0.1:14002:127.0.0.1:4002`, and connect to `localhost:14002`.

### Shortcut in the SSH config

To avoid typing the full command, add this to `~/.ssh/config` on the client:

```text
Host gw-secure
    HostName DOCKER_HOST
    Port 2222
    User tunnel
    IdentityFile ~/.ssh/YOUR_KEY
    IdentitiesOnly yes
    LocalForward 127.0.0.1:14002 127.0.0.1:4002
    LocalForward 127.0.0.1:15900 127.0.0.1:5900
```

Replace `DOCKER_HOST` and `YOUR_KEY` (the private key file, without `.pub`). Then open the tunnel with:

```bash
ssh -N gw-secure
```

- VNC is on `127.0.0.1:15900` and the paper API on `127.0.0.1:14002`. The local ports differ from the Gateway's, so they don't clash with a Gateway running on the client.
- For a live account, add `LocalForward 127.0.0.1:14001 127.0.0.1:4001` and use port 14001.
- `IdentitiesOnly yes` makes SSH offer only this key.

## What keeps it closed

| Layer                     | What it does                                                                                                                                                               |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Published ports           | Only SSH is published on the Docker host                                                                                                                                   |
| Firewall in the container | Accepts new connections from outside on port 22 only. This also stops the Docker host and other containers                                                                 |
| x11vnc                    | Listens on `127.0.0.1` only                                                                                                                                                |
| IB Gateway                | Accepts API clients from `127.0.0.1` only (`TrustedIPs`). Reset at every start                                                                                             |
| SSH server                | Key login for the user `tunnel` only. It can forward to ports 4001, 4002 and 5900 on `127.0.0.1`, and nothing else: no shell, commands, file transfer or remote forwarding |

The firewall is needed because IB Gateway has no setting to listen on localhost only. It listens on all interfaces and turns away other addresses after they connect.

## Software

| Program                  | Role                                                                                         |
| ------------------------ | -------------------------------------------------------------------------------------------- |
| IB Gateway               | Main process, in `/opt/ibgw`, with its own Java. Installed version is in `/opt/ibgw/VERSION` |
| OpenSSH server           | The only way in. Configured in `sshd_config`, restarted if it stops                          |
| iptables                 | The firewall inside the container                                                            |
| Xvfb, x11vnc, JWM, xterm | Virtual screen, VNC access, window manager, terminal                                         |
| Firefox                  | Browser on that desktop, from Mozilla's repository                                           |

## Startup

`entrypoint.sh` sets up the firewall first and stops if that fails, so the Gateway never runs unprotected. It then gives up the right to change the firewall, starts the SSH server and the desktop, and replaces itself with the Gateway. If the Gateway exits, the container exits and Docker restarts it (`unless-stopped`). Then log in again over VNC.

## Compose settings

- **Ports:** 2222 on the host to 22 in the container. Don't add 4001, 4002 or 5900.
- **`cap_add: NET_ADMIN`:** needed to create the firewall rules. The Gateway, SSH server and desktop run without it.
- **Volume `ssh-host-keys`:** keeps the server's SSH key when the container is rebuilt, so clients don't get a "host identification has changed" warning.
- **`shm_size: 1g`:** Firefox needs more shared memory than Docker's 64 MB default.
- **Network:** its own, `172.20.2.0/24`. Names and ports differ from the other containers, so it can run next to them.

## Environment variables

| Variable              | Default          | Why it's there                                                                                                                      |
| --------------------- | ---------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| `VNC_PASSWORD`        | none, required   | Second lock after SSH: VNC gives full control of the Gateway. Only the first 8 characters count                                     |
| `SSH_AUTHORIZED_KEYS` | none, required   | Public keys that may open a tunnel, one per line. A variable rather than a mounted file, so it also works with a remote Docker host |
| `SSH_PORT`            | 2222             | SSH port on the Docker host. Not 22, which the host's own SSH server normally uses                                                  |
| `SSH_BIND`            | `0.0.0.0`        | Host address to publish SSH on. Set it to a VPN or LAN address to keep it off the internet                                          |
| `TZ`                  | `UTC`            | Time zone in the container                                                                                                          |
| `DISPLAY`             | `:1`             | Set in the Dockerfile. Tells graphical programs to use the Xvfb screen                                                              |
| `DEBIAN_FRONTEND`     | `noninteractive` | Set in the Dockerfile. Stops `apt` from asking questions during the build                                                           |
| `IBGW_INSTALLER_URL`  | stable channel   | Build time only: which Gateway to install. Changing it needs `docker compose up -d --build`                                         |

## Good to know

- To add or remove a key, edit `.env` and run `docker compose up -d`. This recreates the container, so log in to the Gateway again.
- Gateway settings survive a restart but are lost when the container is recreated.
- Anyone with an allowed key can use the API, which has no password of its own. Give keys only to people who may trade on the account.
- Anyone with a key and the VNC password has a root terminal inside the container.
- Users who can run Docker commands on the host can always get into the container.

## Troubleshooting

### Permission denied (publickey)

The server was reached, but the key your client offered isn't on the list. See which key it offers:

```bash
ssh -v -N -p 2222 tunnel@DOCKER_HOST 2>&1 | grep Offering
```

Compare the fingerprint with the keys the container allows (run on the Docker host):

```bash
docker exec hdls-gw-secure \
  ssh-keygen -l -f /etc/ssh/authorized_keys
```

- **They differ:** SSH picked another key. A common cause is an entry for the same server in `~/.ssh/config` with its own `IdentityFile`. Name the right key with `-i`, or use the `gw-secure` shortcut above.
- **Your key isn't listed:** add its public line to `SSH_AUTHORIZED_KEYS` in `.env` and run `docker compose up -d`.
- **Wrong user:** the user must be `tunnel`.

### Address already in use

Another program on the client, often a local Gateway container, uses port 4002 or 5900. Use other local ports, such as 14002 and 15900.

### The tunnel is open but the API doesn't answer

The API port opens only after you log in to the Gateway over VNC. Also check that the port matches the account: 4002 is paper, 4001 live.

### The ssh command prints nothing

That is normal with `-N`. The tunnel is open until you press Ctrl+C.

## Q&A

### Where does the private key go?

It stays on the client machine, the one you run `ssh` from. The container and the Docker host never need it. They get only the public key, through `SSH_AUTHORIZED_KEYS` in `.env`.

### Should I generate the key on the server?

No, generate it on the client with `ssh-keygen -t ed25519`. A key made on the server would have to be copied to the client, which adds a chance for it to leak.

### The container has a private key too. What is it for?

That is the SSH host key. It proves to clients that they reached the right container. It's created at the first start and kept on the `ssh-host-keys` volume, so you don't need to do anything for it.

### Can anyone who generates a key connect?

No. Only public keys listed in `SSH_AUTHORIZED_KEYS` are accepted. Any other key gets `Permission denied (publickey)`.

### Is it safe to send someone my public key?

Yes. The private key can't be worked out from it. Send only the line from the file ending in `.pub`.

### How do I give access to several people?

Each person creates their own key and sends you the public one. Put one per line inside the quotes in `.env`:

```ini
SSH_AUTHORIZED_KEYS="ssh-ed25519 AAAA... anna@laptop
ssh-ed25519 AAAA... ben@desktop"
```

### A key was lost or someone left. What now?

Delete their line from `.env` and run `docker compose up -d`. This recreates the container, which closes open tunnels. Log in to the Gateway again afterwards.

### How do I protect my private key?

Set a passphrase when `ssh-keygen` asks for one. Without it, anyone who copies the file can connect as you.

### My key isn't in the default location. How do I use it?

Add `-i /path/to/key` to the `ssh` command, or set it as `IdentityFile` in the SSH config shortcut.

### Can strangers still reach the SSH port?

Yes, they can reach port 2222, but they are refused without an allowed key. To hide the port, set `SSH_BIND` to a VPN or LAN address, or limit the source addresses in the server provider's firewall.

## Check it yourself

On the Docker host, only port 22 should answer:

```bash
IP=$(docker inspect hdls-gw-secure -f \
  '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}')
for p in 22 4001 4002 5900; do
  timeout 3 bash -c "</dev/tcp/$IP/$p" 2>/dev/null \
    && echo "$p open" || echo "$p closed"
done
```

Tested on 2026-12-14 with IB Gateway 10.50 (.1k): direct access from the Docker host and from another container was blocked on 4001/4002/5900, and the tunnel worked. The API port opens only after an IBKR login, so a stand-in program on port 4002 was used for that test. A paper trading API session was tested on this container and is working as expected

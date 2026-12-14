# IB Gateway reachable only through an SSH tunnel.
# Based on ib-gw-ubuntu-container, without the stress test and ibapi.
FROM ubuntu:24.04

WORKDIR /opt/ibgw

ENV VNC_PASSWORD="" \
    DISPLAY=:1 \
    DEBIAN_FRONTEND=noninteractive \
    TZ=UTC

# Ubuntu 24.04 ships Firefox only as a snap, which does not work in a container:
# install the .deb from Mozilla's APT repo instead, pinned above Ubuntu's.
# The openssh-server package generates host keys on install; they are deleted so that
# they are not shared by every container made from this image (see entrypoint.sh).
RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates wget && \
    install -d -m 0755 /etc/apt/keyrings && \
    wget -q -O /etc/apt/keyrings/packages.mozilla.org.asc https://packages.mozilla.org/apt/repo-signing-key.gpg && \
    echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" \
        > /etc/apt/sources.list.d/mozilla.list && \
    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' \
        > /etc/apt/preferences.d/mozilla && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
        openssh-server \
        iptables \
        xvfb \
        x11vnc \
        x11-utils \
        fonts-dejavu \
        xterm \
        firefox \
        tzdata \
        procps \
        jwm && \
    rm -rf /var/lib/apt/lists/* && \
    rm -f /etc/ssh/ssh_host_*

# IB Gateway: stable channel by default, see .env.example for the latest channel.
# Docker caches this layer per URL; `docker compose build --no-cache` gets the current build.
ARG IBGW_INSTALLER_URL=https://download2.interactivebrokers.com/installers/ibgateway/stable-standalone/ibgateway-stable-standalone-linux-x64.sh
RUN echo "IB Gateway installer: $IBGW_INSTALLER_URL" && \
    wget -q -O /tmp/ibgw-installer.sh "$IBGW_INSTALLER_URL" && \
    env -u DISPLAY sh /tmp/ibgw-installer.sh -q -dir /opt/ibgw && \
    test -x /opt/ibgw/ibgateway && \
    rm /tmp/ibgw-installer.sh && \
    sed -n 's/.*applicationName="\([^"]*\)" applicationVersion="\([^"]*\)".*/\1 \2/p' \
        /opt/ibgw/.install4j/i4jparams.conf > /opt/ibgw/VERSION && \
    test -s /opt/ibgw/VERSION && \
    echo "IB Gateway installed: $(cat /opt/ibgw/VERSION)"

# Account for the tunnel only: no shell, no password ('*' = key login still allowed).
RUN useradd --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin --password '*' tunnel

COPY jwmrc /root/.jwmrc
COPY sshd_config /etc/ssh/sshd_config
COPY entrypoint.sh /entrypoint.sh
RUN chmod 644 /etc/ssh/sshd_config && chmod +x /entrypoint.sh

# Only SSH. The API (4001, 4002) and VNC (5900) are reached through it.
EXPOSE 22
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]

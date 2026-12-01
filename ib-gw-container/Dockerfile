FROM debian:bookworm-slim

WORKDIR /opt/ibgw

ENV VNC_PASSWORD="changeme" \
    VNC_PORT=5900 \
    DISPLAY=:1 

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates \
        wget \
        tini \
        xvfb \
        x11vnc \
        x11-utils \
        fonts-dejavu \
        xterm \
        firefox-esr \
        fluxbox \
        feh && \
    rm -rf /var/lib/apt/lists/* && \
    wget -q -O /tmp/ibgw-installer.sh https://download2.interactivebrokers.com/installers/ibgateway/latest-standalone/ibgateway-latest-standalone-linux-x64.sh && \
    env -u DISPLAY sh /tmp/ibgw-installer.sh -q -dir /opt/ibgw && \
    test -x /opt/ibgw/ibgateway && \
    rm /tmp/ibgw-installer.sh


COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# 4001 = API live, 4002 = API paper, 5900 = VNC
EXPOSE 4001 4002 5900
#ENTRYPOINT ["/bin/sh", "./bin/run.sh", "./root/conf.yaml"]
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]

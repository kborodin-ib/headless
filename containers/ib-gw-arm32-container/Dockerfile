FROM debian:trixie-slim

# Gateway installer URL: set DOWNLOAD_LINK in .env (passed in by compose.yaml)
ARG DOWNLOAD_LINK

# Host: 32-bit Raspberry Pi OS (armhf userland) on a 64-bit (aarch64) kernel.
# The image is still arm64: the kernel runs it natively, and the JVM is 64-bit
# (sun.arch.data.model=64). See "IB Gateway on ARM32 host - requirements.md".
#
# The IB installer bundles an x86-64 JRE (Zulu 25.0.5 with JavaFX), which cannot
# run on arm64 ("Exec format error"). Use Azul's arm64 build of the same JRE
# instead: the installer only accepts Java 25.0.5.x and Gateway needs JavaFX.
ARG JRE_URL=https://cdn.azul.com/zulu/bin/zulu25.38.201-ca-fx-jre25.0.5.1-linux_aarch64.tar.gz
ARG JRE_SHA256=ccdbab2ac4f692a0c51fa460cb9b39b30143f2505eb551dc137d6a21c597fabb

WORKDIR /opt/ibgw

# INSTALL4J_*: make the installer and the installed ibgateway launcher skip the
# bundled x86-64 JRE and use the arm64 JRE below
ENV VNC_PASSWORD="changeme" \
    VNC_PORT=5900 \
    DISPLAY=:1 \
    JAVA_HOME=/opt/java/zulu-fx-jre \
    INSTALL4J_JAVA_HOME_OVERRIDE=/opt/java/zulu-fx-jre \
    INSTALL4J_DISABLE_BUNDLED_JRE=true

RUN test -n "$DOWNLOAD_LINK" || { echo "DOWNLOAD_LINK build arg not set" >&2; exit 1; } && \
    apt-get update && \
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
        python3 \
        python3-pip \
        jwm && \
    rm -rf /var/lib/apt/lists/* && \
    wget -q -O /tmp/jre.tar.gz "$JRE_URL" && \
    echo "$JRE_SHA256  /tmp/jre.tar.gz" | sha256sum -c - && \
    mkdir -p "$JAVA_HOME" && \
    tar xzf /tmp/jre.tar.gz -C "$JAVA_HOME" --strip-components=1 && \
    rm /tmp/jre.tar.gz && \
    "$JAVA_HOME/bin/java" -version && \
    { "$JAVA_HOME/bin/java" -XshowSettings:properties -version 2>&1 | grep -q "sun.arch.data.model = 64" \
        || { echo "JVM is not 64-bit (sun.arch.data.model != 64)" >&2; exit 1; }; } && \
    wget -q -O /tmp/ibgw-installer.sh "$DOWNLOAD_LINK" && \
    env -u DISPLAY sh /tmp/ibgw-installer.sh -q -dir /opt/ibgw && \
    test -x /opt/ibgw/ibgateway && \
    rm /tmp/ibgw-installer.sh


COPY jwmrc /root/.jwmrc
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# 4001 = API live, 4002 = API paper, 5900 = VNC
EXPOSE 4001 4002 5900
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]

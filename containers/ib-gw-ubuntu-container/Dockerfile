FROM ubuntu:24.04

# Case and ibapi version: set in .env / compose (build args), change = rebuild.
#   CASE_NAME      folder of the case; the script and contract list are copied from it
#   IBAPI_VERSION  stable, latest, 1053 or 1053.01 (must be offered on IBKR's download page)
ARG CASE_NAME=gateway_stress_test_ubuntu
ARG IBAPI_VERSION=latest

WORKDIR /opt/ibgw

ENV VNC_PASSWORD="changeme" \
    VNC_PORT=5900 \
    DISPLAY=:1 \
    DEBIAN_FRONTEND=noninteractive \
    TZ=UTC

# Ubuntu 24.04 ships Firefox only as a snap (the apt "firefox" package is a
# transitional stub that needs snapd, which does not work in a container).
# Install the real .deb from Mozilla's APT repo instead, pinned above Ubuntu's.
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
        tini \
        xvfb \
        x11vnc \
        x11-utils \
        fonts-dejavu \
        xterm \
        firefox \
        python3 \
        python3-pip \
        python3-venv \
        protobuf-compiler \
        tzdata \
        procps \
        jwm && \
    rm -rf /var/lib/apt/lists/*

# ── IB Gateway ───────────────────────────────────────────────────────────
# IBGW_INSTALLER_URL (build arg, set in .env / compose): which standalone installer to use.
#   stable: .../ibgateway/stable-standalone/ibgateway-stable-standalone-linux-x64.sh  (default, 10.50.1j on 2026-12-10)
#   latest: .../ibgateway/latest-standalone/ibgateway-latest-standalone-linux-x64.sh  (10.53.1d on 2026-12-10)
# Both URLs always serve IBKR's current build of that channel. Docker caches this layer per URL,
# so a rebuild with the same URL keeps the old build; use `docker compose build --no-cache` to refresh.
# The installed version is written to /opt/ibgw/VERSION and printed in the build log.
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

# ── ibapi ─────────────────────────────────────────────────────────────────
# ibapi_case_setup.py (build context "installer" = headless/install_ibapi) downloads
# the TWS API, compiles its protobuf files and installs ibapi into
# /opt/cases/<case>/.venv. /opt/case is a fixed alias for that folder.
# protobuf-compiler (apt) is required: without a system protoc the installer falls back
# to grpcio-tools 1.71, which conflicts with the protobuf version it pins.
ENV CASE_NAME=${CASE_NAME} \
    IBAPI_VERSION=${IBAPI_VERSION} \
    CASE_DIR=/opt/case
COPY --from=installer ibapi_case_setup.py /opt/install_ibapi/ibapi_case_setup.py
RUN env -u DISPLAY python3 /opt/install_ibapi/ibapi_case_setup.py setup \
        --case "$CASE_NAME" --api-version "$IBAPI_VERSION" --base-dir /opt/cases && \
    ln -s "/opt/cases/$CASE_NAME" /opt/case && \
    rm -rf /opt/case/downloads && \
    find /opt/case/tws-api -maxdepth 2 -type d -name jre -prune -exec rm -rf {} + && \
    /opt/case/.venv/bin/python -c "import ibapi.client, ibapi; print('ibapi OK:', ibapi.__file__)"

# The venv is "activated" for every process: python/pip in PATH are the venv's.
ENV VIRTUAL_ENV=/opt/case/.venv \
    PATH=/opt/case/.venv/bin:$PATH

# ── case files (build context "case" = the case folder on the host) ──────
# Copied last, so editing the script only rebuilds this layer.
COPY --from=case gateway_stress_test.py ibkr_stock_contracts_300.json /opt/cases/${CASE_NAME}/
RUN mkdir -p /opt/case/logs && \
    printf '%s\n' \
      '# case venv + folder for interactive shells (docker exec, VNC xterm)' \
      '. /opt/case/.venv/bin/activate' \
      'cd /opt/case' \
      >> /root/.bashrc

COPY jwmrc /root/.jwmrc
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# 4001 = API live, 4002 = API paper, 5900 = VNC
EXPOSE 4001 4002 5900
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]

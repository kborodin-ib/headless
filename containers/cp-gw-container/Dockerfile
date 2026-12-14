FROM eclipse-temurin:8-jre-alpine

WORKDIR /opt/cpgw

ENV VNC_PASSWORD="changeme" \
    VNC_PORT=5900 \
    DISPLAY=:1 \
    IP_ADDRESS=127.0.0.1 \
    CONF=/opt/cpgw/root/conf.yaml

RUN apk add --no-cache xvfb x11vnc xdpyinfo ttf-dejavu tini && \
#    apk add --no-cache firefox && \
#    apk add --no-cache fluxbox && \
    apk add --no-cache --virtual .unpack unzip && \
    wget -q https://download2.interactivebrokers.com/portal/clientportal.gw.zip && \
    unzip -q clientportal.gw.zip && \
    rm clientportal.gw.zip && \
    apk del .unpack


COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 5000 5900
#ENTRYPOINT ["/bin/sh", "./bin/run.sh", "./root/conf.yaml"]
ENTRYPOINT ["/bin/sh", "/entrypoint.sh"]

# s&box dedicated server (Steam App ID 1892930)
#
# Base: the official SteamCMD image on Ubuntu 24.04. It provides the distro
# SteamCMD package; the s&box server itself is installed at container start by
# entrypoint.sh so updates are always current.
FROM docker.io/steamcmd/steamcmd:ubuntu-24

# Runtime libraries the dedicated server needs on top of the SteamCMD base.
# The server bundles its own .NET runtime (bin/dotnet), but .NET still requires
# ICU and OpenSSL, and the launcher links fontconfig.
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates \
      tini \
      lib32gcc-s1 \
      libfontconfig1 \
      libicu74 \
      libssl3t64 \
      libuuid1 \
 && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENV SBOX_DIR=/data/server \
    SBOX_APP_ID=1892930 \
    SBOX_GAME=facepunch.sandbox \
    SBOX_MAP=facepunch.flatgrass \
    SBOX_PORT=27015 \
    SBOX_QUERY_PORT=27016

WORKDIR /data/server

# /data/server             -> installed dedicated server (persisted by compose)
# /root/.local/share/Steam -> SteamCMD client + cached login (persisted by compose)
VOLUME ["/data/server", "/root/.local/share/Steam"]

EXPOSE 27015/udp 27016/udp

# tini as PID 1 so SIGTERM is forwarded to sbox-server and zombies are reaped.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]

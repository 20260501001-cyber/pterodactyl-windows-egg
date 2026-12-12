# Pterodactyl Windows (QEMU) image
# QEMU + noVNC + tunnel tools (ngrok, cloudflared, bore)
FROM ubuntu:24.04

ARG BORE_VERSION=v0.6.0
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      qemu-system-x86 qemu-utils ovmf \
      novnc websockify python3 \
      curl wget ca-certificates gnupg jq socat iproute2 procps \
      genisoimage xorriso tini tzdata \
 # ngrok (official apt repo)
 && curl -fsSL https://ngrok-agent.s3.amazonaws.com/ngrok.asc -o /etc/apt/trusted.gpg.d/ngrok.asc \
 && echo "deb https://ngrok-agent.s3.amazonaws.com bookworm main" > /etc/apt/sources.list.d/ngrok.list \
 && apt-get update && apt-get install -y --no-install-recommends ngrok \
 # cloudflared
 && curl -fsSL -o /usr/local/bin/cloudflared https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
 && chmod +x /usr/local/bin/cloudflared \
 # bore
 && curl -fsSL https://github.com/ekzhang/bore/releases/download/${BORE_VERSION}/bore-${BORE_VERSION}-x86_64-unknown-linux-musl.tar.gz | tar -xz -C /usr/local/bin bore \
 && chmod +x /usr/local/bin/bore \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# Pterodactyl runs the server as an unprivileged user with /home/container as data dir.
RUN useradd -m -d /home/container -s /bin/bash container
USER container
ENV USER=container HOME=/home/container
WORKDIR /home/container

COPY --chmod=755 entrypoint.sh /entrypoint.sh
COPY --chmod=755 winvm.sh /usr/local/bin/winvm
COPY --chmod=755 make-unattend.sh /usr/local/bin/make-unattend
COPY --chmod=755 firstboot.ps1 /usr/local/share/ptero/firstboot.ps1

ENTRYPOINT ["/usr/bin/tini", "-g", "--"]
CMD ["/bin/bash", "/entrypoint.sh"]

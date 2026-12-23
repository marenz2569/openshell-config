FROM node:lts-trixie

USER root

RUN apt-get update && apt-get install -y \
    bash \
    ssh \
    git \
    ripgrep \
    fd-find \
    curl \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Debian calls the executable fdfind; Pi expects fd.
RUN ln -s "$(command -v fdfind)" /usr/local/bin/fd

RUN npm install -g @earendil-works/pi-coding-agent

# uv — fast Python package/project manager. Installed into /usr/local/bin so
# it is reachable by the pi runtime user (the installer's default dir is
# $HOME/.local/bin, which would not be on the runtime PATH). The repo ships a
# committed uv project (pyproject.toml) with PyYAML for the python tests;
# nothing is baked here so /work is never touched.
# Fetched at image-build time (needs network on the build machine); latest release.
ADD https://astral.sh/uv/install.sh /uv-installer.sh
RUN UV_INSTALL_DIR=/usr/local/bin sh /uv-installer.sh && rm /uv-installer.sh

# node's passwd home must match /home/pi so that OpenSSH resolves ~ to the
# correct directory (OpenSSH does not honor HOME) and picks up the baked
# /home/pi/.ssh/config (github.com IdentityFile + accept-new). The image
# bakes no known_hosts; the first connection to github.com is trust-on-first-use
# and creates ~/.ssh/known_hosts, so every fresh sandbox gets a usable SSH host.
RUN mkdir -p /home/pi
RUN usermod --shell /bin/bash node \
    && usermod -d /home/pi node

RUN mkdir -p /home/pi/.pi/agent /home/pi/.ssh /work
RUN chmod 755 /home/pi/ /home/pi/.pi/ /home/pi/.pi/agent /work
RUN chmod 700 /home/pi/.ssh
RUN chown -R 1000:1000 /home/pi /work
COPY --chown=1000:1000 rechenknecht-models.json /home/pi/.pi/agent/models.json
COPY --chown=1000:1000 settings.json /home/pi/.pi/agent/settings.json
COPY --chown=1000:1000 ssh.config /home/pi/.ssh/config
RUN chmod 600 /home/pi/.ssh/config

# Git identity: baked as /home/pi/.gitconfig so every fresh instance created
# from this config commits and pushes with this identity. Non-secret.
COPY --chown=1000:1000 git.config /home/pi/.gitconfig
RUN chmod 600 /home/pi/.gitconfig

# System prompt: baked as /home/pi/.pi/agent/APPEND_SYSTEM.md, which pi loads
# on every boot and appends to the default system prompt. Non-secret platform
# context; edit to change how the agent behaves.
COPY --chown=1000:1000 APPEND_SYSTEM.md /home/pi/.pi/agent/APPEND_SYSTEM.md
RUN chmod 644 /home/pi/.pi/agent/APPEND_SYSTEM.md

USER 1000:1000
WORKDIR /home/pi

ENV PATH="/usr/local/bin:/usr/bin:/bin"

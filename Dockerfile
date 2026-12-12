FROM node:lts-trixie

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

RUN useradd -m -s /bin/bash pi

USER pi
WORKDIR /home/pi

RUN mkdir -p /home/pi/.pi/agent /home/pi/.ssh && \
    chown -R pi:pi /home/pi/.pi /home/pi/.ssh
COPY rechenknecht-models.json /home/pi/.pi/agent/models.json
COPY --chown=pi:pi ssh.config /home/pi/.ssh/config
RUN chmod 600 /home/pi/.ssh/config

ENV PATH="/usr/local/bin:/usr/bin:/bin"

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

RUN usermod --shell /bin/bash node

RUN mkdir -p /home/pi/.pi/agent /home/pi/.ssh /work
RUN chmod 755 /home/pi/ /home/pi/.pi/ /home/pi/.pi/agent /work
RUN chmod 700 /home/pi/.ssh
RUN chown -R 1000:1000 /home/pi /work
COPY --chown=1000:1000 rechenknecht-models.json /home/pi/.pi/agent/models.json
COPY --chown=1000:1000 ssh.config /home/pi/.ssh/config
RUN chmod 600 /home/pi/.ssh/config

USER 1000:1000
WORKDIR /home/pi

ENV PATH="/usr/local/bin:/usr/bin:/bin"

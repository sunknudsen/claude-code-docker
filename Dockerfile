FROM debian:trixie-slim AS base

FROM base AS claude

# Install adduser, curl, git and nano
RUN apt-get update && \
    apt-get install --yes adduser curl git nano && \
    apt-get clean && \
    rm --force --recursive /var/lib/apt/lists/*

# Create non-root user
RUN addgroup --gid 1001 --system claude && \
    adduser --home /home/claude --uid 1001 --system claude

# Copy defaults (copied to claude-data volume on first run, see docker-entrypoint.sh)
RUN mkdir --mode=755 /usr/share/claude-code-docker
COPY --chmod=644 assets/CLAUDE.md /usr/share/claude-code-docker/CLAUDE.md
COPY --chmod=644 assets/settings.json /usr/share/claude-code-docker/settings.json

# Copy version (compared to repo version by utilities/run.sh to detect stale image)
COPY --chmod=644 VERSION /usr/share/claude-code-docker/VERSION

# Copy managed settings (read in place from /etc/claude-code, unlike defaults above)
RUN mkdir --mode=755 /etc/claude-code
COPY --chmod=644 assets/managed-settings.json /etc/claude-code/managed-settings.json

# Copy entrypoint
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/

USER claude

# Install Claude Code
RUN curl --fail --location --proto '=https' --show-error --silent https://claude.ai/install.sh | bash

USER root

# Stage .claude.json created by installer as default
RUN cp /home/claude/.claude.json /usr/share/claude-code-docker/.claude.json && \
    chmod 644 /usr/share/claude-code-docker/.claude.json && \
    rm /home/claude/.claude.json

USER claude

# Set path
ENV PATH="/home/claude/.local/bin:${PATH}"

# Disable auto-updates (container is ephemeral, rebuild image to upgrade)
ENV DISABLE_AUTOUPDATER=1

# Set workdir
WORKDIR /home/claude

# Set entry point
ENTRYPOINT ["docker-entrypoint.sh"]

FROM claude AS claude-node

USER root

# Install Node.js
ARG node_version=22.23.2
RUN dpkg_architecture=$(dpkg --print-architecture) && \
    case "${dpkg_architecture}" in \
      amd64) node_architecture="x64" ;; \
      arm64) node_architecture="arm64" ;; \
      *) echo "Error: unsupported architecture: ${dpkg_architecture}" && exit 1 ;; \
    esac && \
    cd /tmp && \
    curl --fail --location --proto '=https' --show-error --silent --remote-name "https://nodejs.org/dist/v${node_version}/node-v${node_version}-linux-${node_architecture}.tar.gz" && \
    curl --fail --location --proto '=https' --show-error --silent --remote-name "https://nodejs.org/dist/v${node_version}/SHASUMS256.txt" && \
    grep " node-v${node_version}-linux-${node_architecture}.tar.gz$" SHASUMS256.txt | sha256sum --check && \
    tar --directory /usr/local --extract --file "node-v${node_version}-linux-${node_architecture}.tar.gz" --no-same-owner --strip-components 1 && \
    rm --force "node-v${node_version}-linux-${node_architecture}.tar.gz" SHASUMS256.txt /usr/local/CHANGELOG.md /usr/local/README.md

USER claude

# Set npm prefix so npm install --global works as non-root user
ENV NPM_CONFIG_PREFIX=/home/claude/.local

# Ignore lifecycle scripts (preinstall, postinstall, prepare, etc…) so npm install behaves like npm install --ignore-scripts
ENV NPM_CONFIG_IGNORE_SCRIPTS=true

# Default to claude stage (use --target claude-node to include Node.js)
FROM claude
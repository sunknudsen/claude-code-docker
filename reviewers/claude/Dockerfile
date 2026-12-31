FROM debian:trixie-slim

# Install adduser, curl, git and nano
RUN apt-get update && \
    apt-get install --yes adduser curl git nano && \
    apt-get clean && \
    rm --force --recursive /var/lib/apt/lists/*

# Create non-root user
RUN addgroup --gid 1001 --system claude && \
    adduser --home /home/claude --uid 1001 --system claude

# Copy version (compared to repo version by utilities/run.sh to detect stale image)
RUN mkdir --mode=755 /usr/share/claude-code-docker
COPY --chmod=644 VERSION /usr/share/claude-code-docker/VERSION

# Copy managed settings (read in place from /etc/claude-code)
RUN mkdir --mode=755 /etc/claude-code
COPY --chmod=644 reviewers/claude/managed-settings.json /etc/claude-code/managed-settings.json

# Copy entrypoint
COPY --chmod=755 reviewers/claude/docker-entrypoint.sh /usr/local/bin/

USER claude

# Set path
ENV PATH="/home/claude/.local/bin:${PATH}"

# Disable auto-updates (container is ephemeral, rebuild image to upgrade)
ENV DISABLE_AUTOUPDATER=1

# Install Claude Code
RUN curl --fail --location --proto '=https' --show-error --silent https://claude.ai/install.sh | bash

# Copy instructions and settings (no volume is mounted, so files are read in place)
RUN mkdir --parents /home/claude/.claude
COPY --chmod=644 --chown=claude reviewers/claude/CLAUDE.md /home/claude/.claude/CLAUDE.md
COPY --chmod=644 --chown=claude assets/settings.json /home/claude/.claude/settings.json

# Set workdir
WORKDIR /home/claude

# Set entry point (signs out when container exits)
ENTRYPOINT ["docker-entrypoint.sh"]

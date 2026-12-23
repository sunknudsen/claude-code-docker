FROM debian:trixie-slim

# Install adduser, curl, git and nano
RUN apt-get update && \
    apt-get install --yes adduser curl git nano && \
    apt-get clean && \
    rm --force --recursive /var/lib/apt/lists/*

# Create non-root user
RUN addgroup --gid 1001 --system opencode && \
    adduser --home /home/opencode --uid 1001 --system opencode

# Copy version (compared to repo version by utilities/run.sh to detect stale image)
RUN mkdir --mode=755 /usr/share/claude-code-docker
COPY --chmod=644 VERSION /usr/share/claude-code-docker/VERSION

USER opencode

# Set path
ENV PATH="/home/opencode/.opencode/bin:${PATH}"

# Disable auto-updates (container is ephemeral, rebuild image to upgrade)
ENV OPENCODE_DISABLE_AUTOUPDATE=1

# Install OpenCode
RUN curl --fail --location --proto '=https' --show-error --silent https://opencode.ai/v2/install | bash -s -- --no-modify-path

# Copy config and instructions
RUN mkdir --parents /home/opencode/.config/opencode
COPY --chmod=644 --chown=opencode reviewers/opencode/AGENTS.md /home/opencode/.config/opencode/AGENTS.md
COPY --chmod=644 --chown=opencode reviewers/opencode/opencode.json /home/opencode/.config/opencode/opencode.json

# Set workdir
WORKDIR /home/opencode
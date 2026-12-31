FROM debian:trixie-slim

# Install adduser, curl, git and nano
RUN apt-get update && \
    apt-get install --yes adduser curl git nano && \
    apt-get clean && \
    rm --force --recursive /var/lib/apt/lists/*

# Create non-root user
RUN addgroup --gid 1001 --system codex && \
    adduser --home /home/codex --uid 1001 --system codex

# Copy version (compared to repo version by utilities/run.sh to detect stale image)
RUN mkdir --mode=755 /usr/share/claude-code-docker
COPY --chmod=644 VERSION /usr/share/claude-code-docker/VERSION

# Copy config (read in place from /etc/codex)
RUN mkdir --mode=755 /etc/codex
COPY --chmod=644 reviewers/codex/config.toml /etc/codex/config.toml

# Copy entrypoint
COPY --chmod=755 reviewers/codex/docker-entrypoint.sh /usr/local/bin/

USER codex

# Set path
ENV PATH="/home/codex/.local/bin:${PATH}"

# Install Codex (temp directory left by installer is removed given Codex cannot clean it up once part of image and
# warns on every command)
RUN curl --fail --location --proto '=https' --show-error --silent https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=true sh && \
    rm --force --recursive /home/codex/.codex/tmp

# Copy instructions
RUN mkdir --parents /home/codex/.codex
COPY --chmod=644 --chown=codex reviewers/codex/AGENTS.md /home/codex/.codex/AGENTS.md

# Set workdir
WORKDIR /home/codex

# Set entry point (signs out when container exits)
ENTRYPOINT ["docker-entrypoint.sh"]
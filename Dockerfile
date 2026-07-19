FROM debian:bookworm-slim AS base

FROM base AS claude

# Create non-root user
RUN addgroup --gid 1001 --system  claude && \
    adduser --home /home/claude --uid 1001 --system claude

# Install curl and git
RUN apt-get update && \
    apt-get install --yes curl git nano && \
    apt-get clean && \
    rm --force --recursive /var/lib/apt/lists/*

# Copy assets
RUN mkdir --mode=755 /etc/claude
COPY --chmod=644 CLAUDE.md /etc/claude/CLAUDE.md
COPY --chmod=755 docker-entrypoint.sh /usr/local/bin/

USER claude

# Install Claude Code
RUN curl --fail --location --show-error --silent https://claude.ai/install.sh | bash

USER root

RUN cp /home/claude/.claude.json /etc/claude/.claude.json && \
    chmod 644 /etc/claude/.claude.json && \
    rm /home/claude/.claude.json

USER claude

# Set path
ENV PATH="/home/claude/.local/bin:${PATH}"

# Set workdir
WORKDIR /home/claude

# Set entry point
ENTRYPOINT ["docker-entrypoint.sh"]
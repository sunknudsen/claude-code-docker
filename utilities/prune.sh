#!/bin/bash

set -o errexit
set -o pipefail

bold=$(tput bold)
red=$(tput setaf 1)
normal=$(tput sgr0)

colima_profile=claude-code

show_help() {
  cat << EOF
Usage: prune.sh [options]

Reclaim disk space used by Docker in claude-code Colima profile.

Options:
  -h, --help    Show this help message

Description:
  This script reclaims disk space by:
  1. Starting Colima using claude-code profile (or joining running
     Colima, for example while Claude Code is running in another
     terminal)
  2. Removing dangling images (claude-code:latest is tagged so it is
     kept, even when no container is running)
  3. Removing build cache (session images and claude-code image
     rebuilds recreate it on demand)
  4. Releasing freed space to macOS (Colima disk is sparse file)
  5. Stopping Colima when done (unless it was already running)

  claude-data volume is never touched (it holds Claude Code data and
  is detached, hence “unused” to Docker, whenever no container is
  running).
EOF
}

while [[ $# -gt 0 ]]; do
  case "${1}" in
    -h|--help)
      show_help
      exit 0
      ;;
    *)
      echo "${bold}${red}Error: unknown option: ${1}${normal}" >&2
      exit 1
      ;;
  esac
done

minimum_colima_version=0.10.0
colima_version=$(colima version 2> /dev/null | head -n 1 | grep --extended-regexp --only-matching '[0-9]+\.[0-9]+\.[0-9]+' || true)
if [[ "$(printf '%s\n' "${minimum_colima_version}" "${colima_version}" | sort --version-sort | head -n 1)" != "${minimum_colima_version}" ]]; then
  echo "${bold}${red}Error: Colima ${minimum_colima_version} or later is required${normal}" >&2
  exit 1
fi

export DOCKER_HOST="unix://${HOME}/.colima/${colima_profile}/docker.sock"

stop_colima=false
if ! colima --profile "${colima_profile}" status > /dev/null 2>&1; then
  colima --profile "${colima_profile}" start \
    --cpu 2 \
    --disk 20 \
    --memory 4 \
    --mount none \
    --save-config=false
  stop_colima=true
fi

docker image prune --force

docker builder prune --all --force

colima --profile "${colima_profile}" ssh -- sudo fstrim --all --verbose

if [[ "${stop_colima}" == true ]]; then
  colima --profile "${colima_profile}" stop
fi

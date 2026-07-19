#!/bin/bash

set -o errexit
set -o pipefail

red=$(tput setaf 1)
normal=$(tput sgr0)

default_cpu=2
default_disk=20
default_memory=4

project_directory=$(cd "$(dirname "${0}")" && cd ../ && pwd)

if [[ "${1}" == "-h" || "${1}" == "--help" ]]; then
  cat << EOF
Usage: run.sh [options] <mount> [<mount>...]

Run Claude Code using Colima and Docker.

Arguments:
  <mount>       Absolute path to directory to mount as volume
                (can be specified multiple times)

Options:
  --no-stop     Do not stop Colima when exiting container
  -h, --help    Show this help message

Description:
  This script starts Claude Code by:
  1. Starting Colima with bind mount(s) using claude-code profile
  2. Running Claude Code Docker container with bind mount(s) as volume(s)
  3. Stopping Colima when done (unless --no-stop is set)
EOF
  exit 0
fi

mount_paths=()
stop_colima=true

while [[ $# -gt 0 ]]; do
  case "${1}" in
    --no-stop)
      stop_colima=false
      shift
      ;;
    -h|--help)
      shift
      ;;
    -*)
      echo "${red}Error: unknown option: ${1}${normal}" >&2
      exit 1
      ;;
    *)
      mount_paths+=("${1}")
      shift
      ;;
  esac
done

if [[ ${#mount_paths[@]} -eq 0 ]]; then
  echo "${red}Error: at least one bind mount path is required${normal}" >&2
  exit 1
fi

for mount_path in "${mount_paths[@]}"; do
  if [[ ! -d "${mount_path}" ]]; then
    echo "${red}Error: ${mount_path} does not exist${normal}" >&2
    exit 1
  fi
done

colima_mount_args=()
docker_volume_args=()

for mount_path in "${mount_paths[@]}"; do
  mount_name=$(basename "${mount_path}")
  colima_mount_args+=(--mount "${mount_path}:w")
  docker_volume_args+=(--volume "${mount_path}:/home/claude/${mount_name}")
done

colima start \
  --cpu "${default_cpu}" \
  --disk "${default_disk}" \
  --memory "${default_memory}" \
  "${colima_mount_args[@]}" \
  --mount-type virtiofs \
  --profile claude-code

env_file_args=()
if [[ -f "${project_directory}/.env" ]]; then
  env_file_args=(--env-file "${project_directory}/.env")
fi

docker run \
  --cap-drop ALL \
  --env LC_TERMINAL \
  --env LC_TERMINAL_VERSION \
  --env TERM_PROGRAM \
  --env TERM_PROGRAM_VERSION \
  "${env_file_args[@]}" \
  --interactive \
  --rm \
  --security-opt no-new-privileges:true \
  --tty \
  --volume claude-data:/home/claude/.claude \
  "${docker_volume_args[@]}" \
  claude-code:latest \
  /bin/bash

if [[ "${stop_colima}" == true ]]; then
  colima stop --profile claude-code
fi

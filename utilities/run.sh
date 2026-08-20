#!/bin/bash

set -o errexit
set -o pipefail

red=$(tput setaf 1)
normal=$(tput sgr0)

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
  --package <package>
                Install session package in ephemeral claude-code:session
                image (can be specified multiple times)
  --publish <port>[:<port>]
                Publish container port to host using <host>:<container>
                notation (defaults to same port on both ends, can be
                specified multiple times)
  -h, --help    Show this help message

Description:
  This script starts Claude Code by:
  1. Starting Colima with bind mount(s) using claude-code profile
  2. Building claude-code:session image (if --package is set)
  3. Running Claude Code Docker container with bind mount(s) as volume(s)
  4. Removing claude-code:session image when done (if --package is set)
  5. Stopping Colima when done (unless --no-stop is set)
EOF
  exit 0
fi

mount_paths=()
packages=()
publish_ports=()
stop_colima=true

while [[ $# -gt 0 ]]; do
  case "${1}" in
    --no-stop)
      stop_colima=false
      shift
      ;;
    --package)
      if [[ -z "${2:-}" ]]; then
        echo "${red}Error: missing package name${normal}" >&2
        exit 1
      fi
      if [[ ! "${2}" =~ ^[a-z0-9][a-z0-9.+-]+$ ]]; then
        echo "${red}Error: invalid package name: ${2}${normal}" >&2
        exit 1
      fi
      packages+=("${2}")
      shift 2
      ;;
    --publish)
      if [[ -z "${2:-}" ]]; then
        echo "${red}Error: missing publish port${normal}" >&2
        exit 1
      fi
      if [[ ! "${2}" =~ ^[0-9]+(:[0-9]+)?$ ]]; then
        echo "${red}Error: invalid publish port: ${2}${normal}" >&2
        exit 1
      fi
      if [[ "${2}" == *:* ]]; then
        publish_ports+=("${2}")
      else
        publish_ports+=("${2}:${2}")
      fi
      shift 2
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
docker_publish_args=()
docker_volume_args=()

for mount_path in "${mount_paths[@]}"; do
  mount_name=$(basename "${mount_path}")
  colima_mount_args+=(--mount "${mount_path}:w")
  docker_volume_args+=(--volume "${mount_path}:/home/claude/${mount_name}")
done

for publish_port in "${publish_ports[@]}"; do
  docker_publish_args+=(--publish "${publish_port}")
done

colima start \
  --cpu 2 \
  --disk 20 \
  --memory 4 \
  "${colima_mount_args[@]}" \
  --mount-type virtiofs \
  --profile claude-code

cleanup() {
  if [[ "${image:-}" == "claude-code:session" ]]; then
    docker image rm --force claude-code:session > /dev/null 2>&1 || true
  fi
  if [[ "${stop_colima}" == true ]]; then
    colima stop --profile claude-code
  fi
}
trap cleanup EXIT

env_file_args=()
if [[ -f "${project_directory}/.env" ]]; then
  env_file_args=(--env-file "${project_directory}/.env")
fi

image=claude-code:latest
if [[ ${#packages[@]} -gt 0 ]]; then
  image=claude-code:session
  docker build \
    --build-arg packages="${packages[*]}" \
    --tag "${image}" \
    - < "${project_directory}/Dockerfile.session"
fi

docker run \
  --cap-drop ALL \
  --env LC_TERMINAL \
  --env LC_TERMINAL_VERSION \
  --env TERM_PROGRAM \
  --env TERM_PROGRAM_VERSION \
  "${env_file_args[@]}" \
  --interactive \
  "${docker_publish_args[@]}" \
  --rm \
  --security-opt no-new-privileges:true \
  --tty \
  --volume claude-data:/home/claude/.claude \
  "${docker_volume_args[@]}" \
  "${image}" \
  /bin/bash

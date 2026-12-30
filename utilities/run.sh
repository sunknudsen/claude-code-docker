#!/bin/bash

set -o errexit
set -o pipefail

bold=$(tput bold)
red=$(tput setaf 1)
normal=$(tput sgr0)

project_directory=$(cd "$(dirname "${0}")" && cd ../ && pwd)

version=$(cat "${project_directory}/VERSION")

colima_profile=claude-code

show_help() {
  cat << EOF
Usage: run.sh [options] [<mount>[:ro|:rw]...]

Run Claude Code using Colima and Docker.

Arguments:
  <mount>       Path to directory to mount as volume, append :ro to
                mount read-only or :rw to mount read-write (defaults
                to :rw, or :ro when --reviewer is set) (can be
                specified multiple times, omit to run without bind
                mounts)

Options:
  --allow-env <path|pattern>
                Bypass safeguard for .env files matching absolute
                path (file or directory) or glob pattern (can be
                specified multiple times)
  --package <package>
                Install package in ephemeral session image
                (can be specified multiple times)
  --publish <port>[:<port>]
                Publish container port to host (bound to 127.0.0.1)
                using <host>:<container> notation (defaults to same
                port on both ends, can be specified multiple times)
  --reviewer <name>
                Run reviewer (codex or opencode) instead of Claude
                Code using its own image, without claude-data volume
  -h, --help    Show this help message
  -v, --version Show version

Description:
  This script starts Claude Code by:
  1. Making sure firewall rules and icc setting are found in
     colima.yaml
  2. Starting Colima with bind mounts (if any) using claude-code
     Colima profile (or joining running Colima if paths are already
     mounted)
  3. Making sure firewall rules are enforced by virtual machine,
     inter-container communication is disabled by Docker and home
     directory is not shared with virtual machine
  4. Making sure claude-code AppArmor profile is installed and loaded
     by virtual machine and docker-default AppArmor profile loaded by
     Docker is identical to apparmor/docker-default
  5. Building ephemeral session image (if --package is set)
  6. Running Claude Code Docker container with bind mounts as volumes
     using claude-code AppArmor profile (.git and node_modules of
     read-write bind mounts are mounted read-only)
  7. Removing ephemeral session image when done (if --package is set)
  8. Stopping Colima when done (unless another instance is running)

  When --reviewer is set, reviewer container is run instead (same
  checks apply, bind mounts default to read-only and nothing stored
  outside read-write bind mounts persists when exiting container).
EOF
}

allow_env_values=()
mount_modes=()
mount_paths=()
packages=()
publish_ports=()
reviewer=""

while [[ $# -gt 0 ]]; do
  case "${1}" in
    --allow-env)
      if [[ -z "${2:-}" ]]; then
        echo "${bold}${red}Error: missing allow-env path or pattern${normal}" >&2
        exit 1
      fi
      allow_env_values+=("${2}")
      shift 2
      ;;
    --package)
      if [[ -z "${2:-}" ]]; then
        echo "${bold}${red}Error: missing package name${normal}" >&2
        exit 1
      fi
      if [[ ! "${2}" =~ ^[a-z0-9][a-z0-9.+-]+$ ]]; then
        echo "${bold}${red}Error: invalid package name: ${2}${normal}" >&2
        exit 1
      fi
      packages+=("${2}")
      shift 2
      ;;
    --publish)
      if [[ -z "${2:-}" ]]; then
        echo "${bold}${red}Error: missing publish port${normal}" >&2
        exit 1
      fi
      if [[ ! "${2}" =~ ^[0-9]+(:[0-9]+)?$ ]]; then
        echo "${bold}${red}Error: invalid publish port: ${2}${normal}" >&2
        exit 1
      fi
      if [[ "${2}" == *:* ]]; then
        publish_ports+=("${2}")
      else
        publish_ports+=("${2}:${2}")
      fi
      shift 2
      ;;
    --reviewer)
      if [[ -z "${2:-}" ]]; then
        echo "${bold}${red}Error: missing reviewer name${normal}" >&2
        exit 1
      fi
      if [[ ! "${2}" =~ ^[a-z0-9]+$ || ! -f "${project_directory}/reviewers/${2}/Dockerfile" ]]; then
        echo "${bold}${red}Error: invalid reviewer name: ${2}${normal}" >&2
        exit 1
      fi
      reviewer="${2}"
      shift 2
      ;;
    -h|--help)
      show_help
      exit 0
      ;;
    -v|--version)
      echo "claude-code-docker version ${version}"
      exit 0
      ;;
    -*)
      echo "${bold}${red}Error: unknown option: ${1}${normal}" >&2
      exit 1
      ;;
    *)
      case "${1}" in
        *:ro)
          mount_modes+=(ro)
          mount_paths+=("${1%:ro}")
          ;;
        *:rw)
          mount_modes+=(rw)
          mount_paths+=("${1%:rw}")
          ;;
        *)
          mount_modes+=(default)
          mount_paths+=("${1}")
          ;;
      esac
      shift
      ;;
  esac
done

# Reviewers run using their own image, user and .env, without claude-data volume, and bind mounts default to
# read-only
if [[ -n "${reviewer}" ]]; then
  container_env_file="${project_directory}/reviewers/${reviewer}/.env"
  container_user="${reviewer}"
  default_mount_mode=ro
  docker_data_volume_args=()
  image_name="claude-code-reviewer-${reviewer}"
else
  container_env_file="${project_directory}/.env"
  container_user=claude
  default_mount_mode=rw
  docker_data_volume_args=(--volume claude-data:/home/claude/.claude)
  image_name=claude-code
fi

for index in "${!mount_modes[@]}"; do
  if [[ "${mount_modes[${index}]}" == default ]]; then
    mount_modes[${index}]="${default_mount_mode}"
  fi
done

home_directory=$(cd "${HOME}" && pwd -P)
envs_directory="${home_directory}/.envs"
if [[ -d "${envs_directory}" ]]; then
  envs_directory=$(cd "${envs_directory}" && pwd -P)
fi

normalized_mount_paths=()
for mount_path in "${mount_paths[@]}"; do
  if [[ ! -d "${mount_path}" ]]; then
    echo "${bold}${red}Error: ${mount_path} does not exist${normal}" >&2
    exit 1
  fi
  # Path that differs from its physical path (path is symlink, is reached through symlink or uses different letter
  # case) is refused given symlink planted by compromised session could otherwise have directory user did not name
  # mounted
  logical_mount_path=$(cd "${mount_path}" && pwd)
  physical_mount_path=$(cd "${mount_path}" && pwd -P)
  if [[ "${logical_mount_path}" != "${physical_mount_path}" ]]; then
    echo "${bold}${red}Error: ${mount_path} resolves to ${physical_mount_path}${normal}" >&2
    echo >&2
    echo "Use ${physical_mount_path} to mount that directory (symlinks are not followed)" >&2
    exit 1
  fi
  # AppArmor rules protecting .git and node_modules do not apply to bind mounts whose name starts with dot (see
  # apparmor/claude-code)
  if [[ "$(basename "${physical_mount_path}")" == .* ]]; then
    echo "${bold}${red}Error: ${mount_path} name starts with dot${normal}" >&2
    exit 1
  fi
  # AppArmor rules only see path in container, so bind mounts located in .git or node_modules would not be protected
  # (node_moduleſ is spelling macOS file system treats as identical to node_modules, see apparmor/claude-code)
  if grep --extended-regexp --ignore-case --quiet '/(\.git|node_modules|node_moduleſ)(/|$)' <<< "${physical_mount_path}"; then
    echo "${bold}${red}Error: ${mount_path} is located in .git or node_modules${normal}" >&2
    exit 1
  fi
  # Home directory and ${HOME}/.envs hold secrets (physical paths are used so symlinks cannot work around check)
  if [[ "${home_directory}" == "${physical_mount_path}" || "${home_directory}" == "${physical_mount_path%/}"/* ]]; then
    echo "${bold}${red}Error: ${mount_path} is home directory or one of its parents${normal}" >&2
    exit 1
  fi
  if [[ "${physical_mount_path}" == "${envs_directory}" || "${physical_mount_path}" == "${envs_directory}"/* ]]; then
    echo "${bold}${red}Error: ${mount_path} is ${HOME}/.envs or one of its subdirectories${normal}" >&2
    exit 1
  fi
  normalized_mount_paths+=("${physical_mount_path}")
done
mount_paths=("${normalized_mount_paths[@]}")

env_file_allowed() {
  local allowed
  for allowed in "${allow_env_values[@]}"; do
    if [[ -d "${allowed}" ]]; then
      allowed="${allowed%/}/*"
    fi
    if [[ "${1}" == ${allowed} ]]; then
      return 0
    fi
  done
  return 1
}

allow_env_args=()
for allow_env_value in "${allow_env_values[@]}"; do
  allow_env_args+=(--allow-env "${allow_env_value}")
done

# Make sure bind mounts do not contain .env files (which may contain secrets)
# find does not descend into starting point that is symlink unless -H is used (bind mounts given as symlink are
# refused above, -H makes sure check would not pass without scanning should that change)
# Names are matched regardless of case given .ENV is opened as .env on case-insensitive file systems
for mount_path in "${mount_paths[@]}"; do
  env_files=""
  while IFS= read -r env_file; do
    if [[ -z "${env_file}" ]]; then
      continue
    fi
    if ! env_file_allowed "${env_file}"; then
      env_files+="${env_file}"$'\n'
    fi
  done < <(find -H "${mount_path}" -type f \( -iname ".env" -o -iname ".env.*" \) ! -iname ".env.sample" ! -iname ".env.example" | sort)
  env_files="${env_files%$'\n'}"
  if [[ -n "${env_files}" ]]; then
    echo "${bold}${red}Error: following .env files in ${mount_path} may contain secrets${normal}" >&2
    echo >&2
    echo "${env_files}" >&2
    echo >&2
    if [[ -t 0 ]]; then
      read -r -p "Move files to ${HOME}/.envs/$(basename "${mount_path}") and replace files with symlinks? [y/N] " reply || reply=""
      if [[ "${reply}" == "y" || "${reply}" == "Y" ]]; then
        "${project_directory}/utilities/relocate-dotenv.sh" "${allow_env_args[@]}" "${mount_path}"
        continue
      fi
    fi
    echo "Relocate files using utilities/relocate-dotenv.sh or use --allow-env to bypass safeguard" >&2
    exit 1
  fi
done

colima_mount_args=()
docker_publish_args=()
docker_volume_args=()

for index in "${!mount_paths[@]}"; do
  mount_path="${mount_paths[${index}]}"
  mount_mode="${mount_modes[${index}]}"
  mount_name=$(basename "${mount_path}")
  colima_mount_args+=(--mount "${mount_path}:w")
  docker_volume_args+=(--volume "${mount_path}:/home/${container_user}/${mount_name}:${mount_mode}")
  # Mount .git and node_modules found at root of bind mount read-only (AppArmor rules cover those created
  # afterwards or nested in subdirectories) and refuse symlinks (AppArmor rules would not protect their targets)
  if [[ "${mount_mode}" == rw ]]; then
    for protected_name in .git node_modules; do
      if [[ -L "${mount_path}/${protected_name}" ]]; then
        echo "${bold}${red}Error: ${mount_path}/${protected_name} is symlink${normal}" >&2
        exit 1
      elif [[ -e "${mount_path}/${protected_name}" ]]; then
        docker_volume_args+=(--volume "${mount_path}/${protected_name}:/home/${container_user}/${mount_name}/${protected_name}:ro")
      fi
    done
  fi
done

if [[ ${#colima_mount_args[@]} -eq 0 ]]; then
  colima_mount_args=(--mount none)
fi

for publish_port in "${publish_ports[@]}"; do
  docker_publish_args+=(--publish "127.0.0.1:${publish_port}")
done

# Make sure Colima supports --mount none
minimum_colima_version=0.10.0
colima_version=$(colima version 2> /dev/null | head -n 1 | grep --extended-regexp --only-matching '[0-9]+\.[0-9]+\.[0-9]+' || true)
if [[ "$(printf '%s\n' "${minimum_colima_version}" "${colima_version}" | sort --version-sort | head -n 1)" != "${minimum_colima_version}" ]]; then
  echo "${bold}${red}Error: Colima ${minimum_colima_version} or later is required${normal}" >&2
  exit 1
fi

export DOCKER_HOST="unix://${HOME}/.colima/${colima_profile}/docker.sock"

colima_config="${HOME}/.colima/${colima_profile}/colima.yaml"
firewall_chain=CLAUDE_CODE
firewall_counter="counter packets [0-9]+ bytes [0-9]+"

if [[ ! -f "${colima_config}" ]]; then
  echo "${bold}${red}Error: cannot find ${colima_config} (see colima.yaml.sample)${normal}" >&2
  exit 1
fi

# Make sure firewall rules are found in colima.yaml (rules are provisioned when virtual machine starts)
firewall_ranges="10\.0\.0\.0/8, 100\.64\.0\.0/10, 169\.254\.0\.0/16, 172\.16\.0\.0/12, 192\.168\.0\.0/16"

firewall_config_rules=(
  "nft insert rule ip filter DOCKER-USER iifname docker0 jump ${firewall_chain}"
  "nft add rule ip filter ${firewall_chain} ip daddr \{ ${firewall_ranges} \} counter drop"
  "nft insert rule ip6 filter DOCKER-USER jump ${firewall_chain}"
  "nft add rule ip6 filter ${firewall_chain} counter drop"
)

for firewall_config_rule in "${firewall_config_rules[@]}"; do
  if ! grep --extended-regexp --quiet "^[[:space:]]+${firewall_config_rule}$" "${colima_config}"; then
    echo "${bold}${red}Error: cannot find firewall rules in ${colima_config} (see colima.yaml.sample)${normal}" >&2
    exit 1
  fi
done

# Make sure communication between containers is disabled in colima.yaml (traffic between containers is not
# forwarded by virtual machine, so firewall rules do not apply to it)
if ! grep --extended-regexp --quiet "^[[:space:]]+icc: false$" "${colima_config}"; then
  echo "${bold}${red}Error: cannot find icc: false in ${colima_config} (see colima.yaml.sample)${normal}" >&2
  exit 1
fi

# Make sure bind mounts are disabled in colima.yaml (null disables bind mounts while [] mounts home directory as
# writable) so starting Colima without --mount shares nothing with virtual machine (Colima is started using
# --save-config=false so bind mounts are not saved to colima.yaml)
if ! grep --extended-regexp --quiet "^mounts: null$" "${colima_config}"; then
  echo "${bold}${red}Error: cannot find mounts: null in ${colima_config} (see colima.yaml.sample)${normal}" >&2
  exit 1
fi

# Print rules of given chain from nft list table output
chain_rules() {
  awk -v chain="${1}" '$1 == "chain" && $2 == chain { found = 1; next } found && $1 == "}" { exit } found { print }'
}

firewall_enforced() {
  local ipv4 ipv4_chain ipv4_docker_user ipv6 ipv6_chain ipv6_docker_user
  ipv4=$(colima --profile "${colima_profile}" ssh -- sudo nft list table ip filter 2> /dev/null || true)
  ipv6=$(colima --profile "${colima_profile}" ssh -- sudo nft list table ip6 filter 2> /dev/null || true)
  ipv4_chain=$(chain_rules "${firewall_chain}" <<< "${ipv4}")
  ipv4_docker_user=$(chain_rules DOCKER-USER <<< "${ipv4}")
  ipv6_chain=$(chain_rules "${firewall_chain}" <<< "${ipv6}")
  ipv6_docker_user=$(chain_rules DOCKER-USER <<< "${ipv6}")
  grep --extended-regexp --quiet "^[[:space:]]*iifname \"?docker0\"? jump ${firewall_chain}$" <<< "${ipv4_docker_user}" &&
    grep --extended-regexp --quiet "^[[:space:]]*ip daddr \{ ${firewall_ranges} \} ${firewall_counter} drop$" <<< "${ipv4_chain}" &&
    grep --extended-regexp --quiet "^[[:space:]]*jump ${firewall_chain}$" <<< "${ipv6_docker_user}" &&
    grep --extended-regexp --quiet "^[[:space:]]*${firewall_counter} drop$" <<< "${ipv6_chain}"
}

mount_covered() {
  colima --profile "${colima_profile}" ssh -- findmnt --noheadings --target "$(printf "%q" "${1}")" --types virtiofs > /dev/null 2>&1
}

cleanup() {
  if [[ -n "${session_image:-}" ]]; then
    docker image rm --force "${session_image}" > /dev/null 2>&1 || true
  fi
  if [[ -n "$(docker ps --filter label=claude-code-docker --quiet 2> /dev/null)" ]]; then
    echo "Colima left running (used by another instance)"
  else
    colima --profile "${colima_profile}" stop
  fi
}

# Make sure bind mounts are shared with virtual machine when Colima is running (bind mounts cannot be added
# until Colima is stopped)
if colima --profile "${colima_profile}" status > /dev/null 2>&1; then
  missing_mount_paths=""
  for mount_path in "${mount_paths[@]}"; do
    if ! mount_covered "${mount_path}"; then
      missing_mount_paths+="${mount_path}"$'\n'
    fi
  done
  missing_mount_paths="${missing_mount_paths%$'\n'}"
  if [[ -n "${missing_mount_paths}" ]]; then
    echo "${bold}${red}Error: following paths are not mounted${normal}" >&2
    echo >&2
    echo "${missing_mount_paths}" >&2
    echo >&2
    echo "Given bind mounts cannot be added while Colima is running, exit other instances or use paths that are already mounted" >&2
    exit 1
  fi
else
  # Stop Colima when start fails or is interrupted (bind mounts may already be shared with virtual machine)
  trap cleanup EXIT
  colima --profile "${colima_profile}" start \
    --cpu 2 \
    --disk 20 \
    --memory 4 \
    "${colima_mount_args[@]}" \
    --save-config=false
fi

trap cleanup EXIT

# Make sure firewall rules are enforced by virtual machine
if ! firewall_enforced; then
  echo "${bold}${red}Error: firewall rules are not enforced by virtual machine${normal}" >&2
  echo >&2
  echo "Exit other instances and stop Colima using colima --profile ${colima_profile} stop so firewall rules are provisioned on next start" >&2
  exit 1
fi

# Make sure communication between containers is disabled by Docker
if [[ "$(docker network inspect bridge --format '{{index .Options "com.docker.network.bridge.enable_icc"}}' 2> /dev/null || true)" != false ]]; then
  echo "${bold}${red}Error: inter-container communication is not disabled by Docker${normal}" >&2
  echo >&2
  echo "Exit other instances and stop Colima using colima --profile ${colima_profile} stop so Docker config is applied on next start" >&2
  exit 1
fi

# Make sure home directory (or one of its parents) and ${HOME}/.envs (or one of its subdirectories) are not shared
# with virtual machine (failsafe should Colima share them regardless of mounts: null or should running Colima not
# have been started using this script), checked is printed last so check fails when virtual machine cannot be reached
shared_paths=$(colima --profile "${colima_profile}" ssh -- sh -c "findmnt --list --noheadings --output TARGET --types 9p,fuse.sshfs,virtiofs; echo checked" 2> /dev/null | tr -d "\r" || true)
if [[ "$(tail -n 1 <<< "${shared_paths}")" != checked ]]; then
  echo "${bold}${red}Error: cannot list directories shared with virtual machine${normal}" >&2
  exit 1
fi
while IFS= read -r shared_path; do
  if [[ "${shared_path}" != /* ]]; then
    continue
  fi
  if [[ "${home_directory}" == "${shared_path}" || "${home_directory}" == "${shared_path%/}"/* || "${shared_path}" == "${envs_directory}" || "${shared_path}" == "${envs_directory}"/* ]]; then
    echo "${bold}${red}Error: ${shared_path} is shared with virtual machine${normal}" >&2
    echo >&2
    echo "Exit other instances and stop Colima using colima --profile ${colima_profile} stop so only given bind mounts are shared on next start" >&2
    exit 1
  fi
done <<< "${shared_paths}"

apparmor_directory="${project_directory}/apparmor"
apparmor_profile=claude-code

# Make sure apparmor/claude-code is apparmor/docker-default renamed and extended using deny rules (so profile
# cannot be weaker than docker-default profile): every line of diff has to be hunk header of added lines, deny
# rule, comment or empty line (both counts differ when grep fails or when nothing was added)
apparmor_expected_changes='^([0-9]+a[0-9,]+|> (  deny [^[:space:]]+ wl,|  # [A-Z].*)?)$'
apparmor_changes=$(diff <(sed "s/\"docker-default/\"${apparmor_profile}/g" "${apparmor_directory}/docker-default") "${apparmor_directory}/${apparmor_profile}" || true)
if [[ "$(grep --count --extended-regexp "${apparmor_expected_changes}" <<< "${apparmor_changes}" || true)" != "$(grep --count "" <<< "${apparmor_changes}" || true)" ]]; then
  echo "${bold}${red}Error: apparmor/${apparmor_profile} is not apparmor/docker-default extended using deny rules${normal}" >&2
  exit 1
fi

# Make sure files installed in virtual machine are identical to apparmor/docker-default and apparmor/claude-code
apparmor_hashes=$(shasum --algorithm 256 "${apparmor_directory}/docker-default" "${apparmor_directory}/${apparmor_profile}" | cut -d " " -f 1)
apparmor_installed_hashes=$(colima --profile "${colima_profile}" ssh -- sha256sum /etc/claude-code-docker/docker-default "/etc/apparmor.d/${apparmor_profile}" 2> /dev/null | cut -d " " -f 1 | tr -d "\r" || true)
if [[ "${apparmor_hashes}" != "${apparmor_installed_hashes}" ]]; then
  echo "${bold}${red}Error: AppArmor profile installed in virtual machine differs from apparmor/${apparmor_profile}${normal}" >&2
  echo >&2
  echo "Start Colima and install AppArmor profile using setup section of README" >&2
  exit 1
fi

# Make sure profile is loaded and identical to installed profile and that docker-default profile loaded by Docker
# is identical to apparmor/docker-default
apparmor_output=$(colima --profile "${colima_profile}" ssh -- sudo sh -s < "${apparmor_directory}/check.sh" 2>&1 || true)
apparmor_result=$(tail -n 1 <<< "${apparmor_output}" | tr -d "\r")
if [[ "${apparmor_result}" == missing ]]; then
  echo "${bold}${red}Error: AppArmor profile is not loaded by virtual machine${normal}" >&2
  echo >&2
  echo "Start Colima and install AppArmor profile using setup section of README" >&2
  exit 1
elif [[ "${apparmor_result}" == outdated ]]; then
  echo "${bold}${red}Error: AppArmor profile loaded by virtual machine differs from installed profile${normal}" >&2
  echo >&2
  echo "Exit other instances and stop Colima using colima --profile ${colima_profile} stop so installed profile is loaded on next start" >&2
  exit 1
elif [[ "${apparmor_result}" == different ]]; then
  echo "${bold}${red}Error: docker-default AppArmor profile loaded by Docker differs from apparmor/docker-default${normal}" >&2
  echo >&2
  echo "Exit other instances and stop Colima using colima --profile ${colima_profile} stop (virtual machine packages may have been updated since it started), and update Docker and upgrade claude-code-docker using upgrade section of README if error persists (Docker is likely older or newer than apparmor/docker-default)" >&2
  exit 1
elif [[ "${apparmor_result}" != loaded ]]; then
  echo "${bold}${red}Error: cannot check AppArmor profile${normal}" >&2
  echo >&2
  echo "${apparmor_output}" >&2
  exit 1
fi

env_file_args=()
if [[ -f "${container_env_file}" ]]; then
  env_file_args=(--env-file "${container_env_file}")
fi

# Make sure image was built using same version as repo (so safeguards that depend on image are not outdated)
image_version=$(docker run --entrypoint cat --pull never --rm "${image_name}:latest" /usr/share/claude-code-docker/VERSION 2> /dev/null || true)
if [[ "${image_version}" != "${version}" ]]; then
  echo "${bold}${red}Error: ${image_name} image version (${image_version:-unknown}) does not match repo version (${version})${normal}" >&2
  echo >&2
  echo "Start Colima and rebuild image using upgrade section of README" >&2
  exit 1
fi

image="${image_name}:latest"
if [[ ${#packages[@]} -gt 0 ]]; then
  session_image="${image_name}:session-$$"
  docker build \
    --build-arg image="${image}" \
    --build-arg packages="${packages[*]}" \
    --build-arg user="${container_user}" \
    --tag "${session_image}" \
    - < "${project_directory}/Dockerfile.session"
  image="${session_image}"
fi

docker run \
  --cap-drop ALL \
  --env LC_TERMINAL \
  --env LC_TERMINAL_VERSION \
  --env TERM_PROGRAM \
  --env TERM_PROGRAM_VERSION \
  "${env_file_args[@]}" \
  --interactive \
  --label claude-code-docker \
  "${docker_publish_args[@]}" \
  --pull never \
  --rm \
  --security-opt "apparmor=${apparmor_profile}" \
  --security-opt no-new-privileges:true \
  --tty \
  "${docker_data_volume_args[@]}" \
  "${docker_volume_args[@]}" \
  "${image}" \
  /bin/bash

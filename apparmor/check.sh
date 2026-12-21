#!/bin/sh

# Runs as root in virtual machine (see utilities/run.sh) and prints one of:
# - loaded: claude-code profile is loaded and identical to installed claude-code profile and docker-default
#   reference is identical to docker-default profile loaded by Docker
# - missing: claude-code profile is not loaded
# - outdated: loaded claude-code profile differs from installed claude-code profile
# - different: docker-default reference differs from docker-default profile loaded by Docker
# - error: hash could not be computed

profile=claude-code
installed=/etc/apparmor.d/claude-code
reference=/etc/claude-code-docker/docker-default

# Print hash of profile as loaded in kernel
loaded_hash() {
  cat /sys/kernel/security/apparmor/policy/profiles/"${1}".*/raw_sha256
}

# Print hash of profile file as compiled by parser (without loading it)
compiled_hash() {
  apparmor_parser --skip-cache --skip-kernel-load --stdout "${1}" | sha256sum | cut -d " " -f 1
}

# Succeed when argument is exactly one hash
is_hash() {
  [ "$(echo "${1}" | grep --count --extended-regexp "^[0-9a-f]{64}$")" = 1 ] && [ "$(echo "${1}" | wc -l)" -eq 1 ]
}

if ! grep --quiet "^${profile} (enforce)$" /sys/kernel/security/apparmor/profiles; then
  echo "missing"
  exit
fi

profile_loaded=$(loaded_hash "${profile}")
profile_installed=$(compiled_hash "${installed}")
reference_loaded=$(loaded_hash docker-default)
reference_installed=$(compiled_hash "${reference}")

for hash in "${profile_loaded}" "${profile_installed}" "${reference_loaded}" "${reference_installed}"; do
  if ! is_hash "${hash}"; then
    echo "error"
    exit
  fi
done

# Hash of empty input, which parser yields when it fails to compile file
if [ "${profile_installed}" = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 ] || [ "${reference_installed}" = e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 ]; then
  echo "error"
  exit
fi

if [ "${profile_installed}" != "${profile_loaded}" ]; then
  echo "outdated"
  exit
fi

if [ "${reference_installed}" != "${reference_loaded}" ]; then
  echo "different"
  exit
fi

echo "loaded"

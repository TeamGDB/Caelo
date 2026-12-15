#!/usr/bin/env bash
# A shared runner may hit Maven's request limit while fetching Gradle
# dependencies. Retry only an explicit HTTP 429 and keep the original
# command's exit status on other failures.
set -euo pipefail

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for delay in 0 30 90; do
  if (( delay > 0 )); then
    echo "Gradle dependency download rate-limited. Retrying in ${delay}s."
    sleep "$delay"
  fi
  if "$@" 2>&1 | tee "$log"; then
    exit 0
  else
    status=$?
  fi
  if ! grep -Eq 'Received status code 429|HTTP (error )?429' "$log"; then
    exit "$status"
  fi
done
exit "$status"

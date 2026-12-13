#!/usr/bin/env bash
# Runs once per container start, after the base image's /start.sh has started sshd.
#
# It prepares the LyricLoom folders on /workspace and, when LYRICLOOM_DOWNLOAD_MODELS=1, downloads
# the default models (about 5 GB) in the background so SSH is usable at once. Downloads are verified
# and resumable, and models already on the volume are not downloaded again, so this is safe on every
# start. Progress: /workspace/lyricloom/logs/models-download.log
set -uo pipefail

data="${LYRICLOOM_DATA_DIR:-/workspace/lyricloom}"
logs="$data/logs"
mkdir -p "$logs" "${LYRICLOOM_POD_LIBRARY:-/workspace/music}"

# Prepares settings (the library) once; prints the installation check into the start log.
/usr/local/bin/lyricloom-pod doctor > "$logs/doctor.log" 2>&1 || echo "lyricloom doctor failed; see $logs/doctor.log"

if [ "${LYRICLOOM_DOWNLOAD_MODELS:-0}" = "1" ]; then
  echo "LyricLoom: downloading the default models in the background ($logs/models-download.log)"
  nohup /usr/local/bin/lyricloom-pod models download all-defaults >> "$logs/models-download.log" 2>&1 &
fi

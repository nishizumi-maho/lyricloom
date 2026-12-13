#!/usr/bin/env bash
# Processes a local music folder with LyricLoom on a Runpod GPU Pod and brings the .lrc files back.
# The Linux/macOS twin of scripts/runpod-sync.ps1; see docs/runpod.md.
#
#   scripts/runpod-sync.sh --host 203.0.113.10 --port 22044 --path ~/Music/Artist/Album \
#       [--user root] [--identity ~/.ssh/id_ed25519] [--remote-library /workspace/music] \
#       [--force] [--no-cloud] [--remove-remote-audio]
#
# 1. Packs the folder as a ZIP (UTF-8 names, file times kept) and uploads it over SSH.
# 2. Runs `lyricloom-pod process` on the Pod and shows its output.
# 3. Downloads only the .lrc files and puts them next to the audio. A local .lrc that would change
#    is kept first as .lrc.bak (.lrc.bak1, ... when a backup exists), as LyricLoom itself does.
#
# Your audio is uploaded to the Pod and stays in the remote library (so a second run reuses the
# cache) unless you pass --remove-remote-audio. Needs ssh, scp and python3.
set -euo pipefail

host="" port="" path="" user="root" identity="" remote_library="/workspace/music"
force=0 no_cloud=0 remove_remote=0
usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
while [ "$#" -gt 0 ]; do
  case "$1" in
    --host) host="$2"; shift 2 ;;
    --port) port="$2"; shift 2 ;;
    --path) path="$2"; shift 2 ;;
    --user) user="$2"; shift 2 ;;
    --identity) identity="$2"; shift 2 ;;
    --remote-library) remote_library="$2"; shift 2 ;;
    --force) force=1; shift ;;
    --no-cloud) no_cloud=1; shift ;;
    --remove-remote-audio) remove_remote=1; shift ;;
    -h|--help) usage ;;
    *) echo "unknown option: $1" >&2; usage ;;
  esac
done
[ -n "$host" ] && [ -n "$port" ] && [ -n "$path" ] || usage
for tool in ssh scp python3; do
  command -v "$tool" > /dev/null || { echo "$tool was not found" >&2; exit 1; }
done
[ -d "$path" ] || { echo "--path must be a folder: $path" >&2; exit 1; }

source_dir="$(cd "$path" && pwd -P)"
parent="$(dirname "$source_dir")"
name="$(basename "$source_dir")"
[ "$source_dir" != "/" ] || { echo "choose a folder, not /" >&2; exit 1; }

# One POSIX shell word for the remote command line.
q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

ssh_opts=(-p "$port")
scp_opts=(-P "$port")
if [ -n "$identity" ]; then ssh_opts+=(-i "$identity"); scp_opts+=(-i "$identity"); fi
target="$user@$host"
id="$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
remote_dir="$remote_library/$name"
remote_upload="/tmp/lyricloom-upload-$id.zip"
remote_lyrics="/tmp/lyricloom-lyrics-$id.zip"
transfer="python3.11 /opt/lyricloom/pod_transfer.py"

echo "Packing $source_dir ..."
python3 - "$parent" "$name" "$temp/upload.zip" <<'EOF'
import os, sys, zipfile
parent, name, out = sys.argv[1:]
with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as z:
    for folder, _dirs, files in os.walk(os.path.join(parent, name)):
        for f in files:
            full = os.path.join(folder, f)
            if os.path.isfile(full) and not os.path.islink(full):
                z.write(full, os.path.relpath(full, parent).replace(os.sep, "/"))
EOF

echo "Uploading to $target ..."
scp "${scp_opts[@]}" "$temp/upload.zip" "$target:$remote_upload"
ssh "${ssh_opts[@]}" "$target" "$transfer unpack $(q "$remote_upload") $(q "$remote_library"); status=\$?; rm -f $(q "$remote_upload"); exit \$status"

echo "Processing on the Pod (this can take a while) ..."
cmd="lyricloom-pod process $(q "$remote_dir")"
[ "$force" = 1 ] && cmd+=" --force"
[ "$no_cloud" = 1 ] && cmd+=" --no-cloud"
set +e
ssh "${ssh_opts[@]}" "$target" "$cmd"
process_exit=$?
set -e
case "$process_exit" in
  0) ;;
  2) echo "lyricloom process refused the folder (exit 2); see the message above." >&2; exit 2 ;;
  255) echo "The SSH connection failed while processing." >&2; exit 255 ;;
  *) echo "warning: some tracks failed (exit $process_exit). The lyrics that were written are still downloaded." >&2 ;;
esac

echo "Downloading the lyrics ..."
ssh "${ssh_opts[@]}" "$target" "$transfer pack-lrc $(q "$remote_library") $(q "$name") $(q "$remote_lyrics")"
scp "${scp_opts[@]}" "$target:$remote_lyrics" "$temp/lyrics.zip"
ssh "${ssh_opts[@]}" "$target" "rm -f $(q "$remote_lyrics")" || true

python3 - "$temp/lyrics.zip" "$parent" "$name" <<'EOF'
import hashlib, os, shutil, sys, zipfile
from pathlib import Path, PurePosixPath
archive, parent, name = sys.argv[1:]
source = (Path(parent) / name).resolve()
written = unchanged = backed_up = 0
with zipfile.ZipFile(archive) as z:
    for info in z.infolist():
        parts = PurePosixPath(info.filename.replace("\\", "/")).parts
        if info.is_dir() or not info.filename.endswith(".lrc"):
            continue
        dest = Path(parent).joinpath(*parts).resolve()
        if source not in dest.parents or ".." in parts:
            print(f"skipped a path outside the folder: {info.filename}", file=sys.stderr)
            continue
        data = z.read(info)
        if dest.is_file():
            if hashlib.sha256(dest.read_bytes()).digest() == hashlib.sha256(data).digest():
                unchanged += 1
                continue
            backup, n = Path(f"{dest}.bak"), 1
            while backup.exists():
                backup, n = Path(f"{dest}.bak{n}"), n + 1
            shutil.copy2(dest, backup)
            backed_up += 1
        dest.parent.mkdir(parents=True, exist_ok=True)
        part = dest.with_name(dest.name + ".lyricloom-part")
        part.write_bytes(data)
        os.replace(part, dest)
        written += 1
print(f"Lyrics: {written} written, {unchanged} unchanged, {backed_up} previous files kept as .bak.")
EOF

if [ "$remove_remote" = 1 ]; then
  echo "Removing $remote_dir from the Pod ..."
  ssh "${ssh_opts[@]}" "$target" "rm -rf -- $(q "$remote_dir")"
fi
exit "$process_exit"

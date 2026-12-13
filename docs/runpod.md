# Run LyricLoom on a Runpod GPU

No suitable graphics card? You can run LyricLoom's processing on a rented GPU at
[Runpod](https://www.runpod.io) instead. A **Pod** (a GPU machine you rent by the hour) runs the
LyricLoom engine. A script on your computer uploads a music folder to it, runs LyricLoom there and
brings the `.lrc` files back next to your songs. Your library and MusicBee stay on your computer.

This is optional and separate from the desktop app: the app never connects to Runpod.

> **Privacy:** this uploads your audio files to a machine you rent from Runpod. They stay on the
> Pod's volume until you delete them (`-RemoveRemoteAudio` / `--remove-remote-audio`) or delete the
> Pod and its volume. Runpod's own terms and privacy policy apply to that machine.

## What you need

- A Runpod account with credit. You pay Runpod for the GPU while the Pod runs and for its disk
  while it exists.
- An SSH key pair on your computer, with the **public** key added in Runpod under
  **Settings > SSH Public Keys**. On Windows 10/11 the OpenSSH client is built in: create a key
  with `ssh-keygen -t ed25519` if you have none.
- The LyricLoom image, built from this repository and pushed to a registry you can use (see
  [Build the image](#build-the-image)).
- On Linux/macOS, `ssh`, `scp` and `python3` for `scripts/runpod-sync.sh`.

## 1. Build the image

The image is described by [`packaging/runpod/Dockerfile`](../packaging/runpod/Dockerfile). It
contains the engine command line, CUDA PyTorch 2.4.1 and a CUDA build of whisper.cpp v1.9.5, on
top of Runpod's official `runpod/pytorch:2.4.0-py3.11-cuda12.4.1-devel-ubuntu22.04` image, which
provides SSH and the web terminal. It contains no models and no music.

From the repository root, on a machine with Docker:

```bash
docker build --platform=linux/amd64 -f packaging/runpod/Dockerfile -t <your-registry>/lyricloom-runpod:2.3.0 .
docker push <your-registry>/lyricloom-runpod:2.3.0
```

A private registry works too: add its login under Runpod's **Settings > Container Registry Auth**
and choose it in the template.

## 2. Create a template and a Pod

In Runpod, create a **Pod template** with:

| Field | Value |
|---|---|
| Container image | `<your-registry>/lyricloom-runpod:2.3.0` |
| Container disk | 20 GB |
| Volume disk | 30 GB or more, mounted at `/workspace` (models ~5 GB, the work cache and your uploaded music) |
| Expose TCP ports | `22` |
| Environment variables | `LYRICLOOM_DOWNLOAD_MODELS=1` (downloads the default models on the first start) |

Then deploy a Pod from it. Any NVIDIA GPU with 8 GB of video memory or more works for the default
models; an RTX A4000/A5000, RTX 4090, L4 or A40 is plenty. Leave the start command empty: the image
keeps Runpod's start script, which installs your SSH key.

Everything LyricLoom keeps (settings, models, the work cache, kept vocals) lives in
`/workspace/lyricloom`, and uploaded music in `/workspace/music`. A **stopped** Pod keeps its volume,
so the models are not downloaded again when you start it next time. A Runpod **network volume**
mounted at `/workspace` also works and can be reused by a new Pod.

## 3. Wait for the models

On the first start the Pod downloads about 5 GB of models in the background (verified, resumable).
Connect with the Pod's **Connect > SSH over exposed TCP** command and follow the progress:

```bash
tail -f /workspace/lyricloom/logs/models-download.log
lyricloom-pod models status
lyricloom-pod doctor
```

`lyricloom-pod` is LyricLoom's engine command line (`lyricloom`) with the Pod's folders set. A song
processed before the models are ready fails with a message naming the missing model.

## 4. Process a folder

Each run opens several SSH connections. If your key has a passphrase, load it into the SSH agent
first so you are asked once: on Windows start the **OpenSSH Authentication Agent** service
(`Get-Service ssh-agent | Set-Service -StartupType Manual; Start-Service ssh-agent`) and run
`ssh-add`; on Linux/macOS run `ssh-add`.

Find the Pod's public IP and the port mapped to 22 under **Connect > SSH over exposed TCP**
(`ssh root@<IP> -p <PORT>`). Then, on Windows:

```powershell
.\scripts\runpod-sync.ps1 -PodHost <IP> -Port <PORT> -Path "D:\Music\Artist\Album"
```

On Linux or macOS:

```bash
scripts/runpod-sync.sh --host <IP> --port <PORT> --path ~/Music/Artist/Album
```

The script:

1. packs the folder as a ZIP (file names in UTF-8, file times kept) and uploads it to
   `/workspace/music/<folder name>` on the Pod;
2. runs `lyricloom-pod process` there and shows its output;
3. downloads only the `.lrc` files LyricLoom wrote (the main one, `.original.lrc`, `.japanese.lrc`,
   `.romaji.lrc`) and puts them next to your audio files.

A local `.lrc` that would change is kept first as `.lrc.bak` (or `.lrc.bak1`, ...), as LyricLoom
does. Your audio files are never changed.

Options:

| PowerShell | Bash | Effect |
|---|---|---|
| `-IdentityFile <key>` | `--identity <key>` | Private key to use (default: ssh's own choice). |
| `-User <name>` | `--user <name>` | SSH user (default `root`). |
| `-Force` | `--force` | Reprocess songs that already have LyricLoom lyrics. |
| `-NoCloud` | `--no-cloud` | Never use AssemblyAI on the Pod for this run. |
| `-RemoveRemoteAudio` | `--remove-remote-audio` | Delete the folder's audio from the Pod afterwards. |
| `-RemoteLibrary <dir>` | `--remote-library <dir>` | The Pod's LyricLoom library, where uploads go (default `/workspace/music`). It must match the library on the Pod (`LYRICLOOM_POD_LIBRARY`); LyricLoom refuses folders outside it. |

The exit code is LyricLoom's: 0 when every song is done, review or skipped, 1 when a song failed
(the lyrics that were written are still downloaded), 2 when LyricLoom refused the folder.

Upload the same folder again later and LyricLoom on the Pod reuses its cache: songs that already
have current lyrics are skipped, and a changed song is processed again.

## 5. Stop the Pod

When you are done, **stop** the Pod in Runpod so the GPU stops billing. The volume (models, cache,
uploaded music) is still billed while it exists; **terminate** the Pod, and delete any network
volume, to remove everything.

## What runs on the GPU

| Stage | On the Pod |
|---|---|
| Vocal separation (Mel-Band RoFormer) | CUDA |
| Whisper transcription | CUDA (whisper.cpp built with `GGML_CUDA`) |
| MMS forced alignment | CUDA |
| English singing model (MTL) | CPU, as on every Linux install in 2.3.0 |

Lyrics search runs on the Pod and contacts the same public providers as the app
(see [privacy.md](privacy.md#lyrics-search)).

## Troubleshooting

- **`Permission denied (publickey)`:** the public key in Runpod's settings must match the private key
  you use; pass it with `-IdentityFile` / `--identity`. A Pod reads the keys when it starts, so
  restart it after adding a key.
- **`Host key verification failed` / `REMOTE HOST IDENTIFICATION HAS CHANGED`:** a new Pod reused an
  IP and port your computer remembers. Remove the old entry with `ssh-keygen -R "[<IP>]:<PORT>"`.
- **A song fails with a missing model:** the background download has not finished; check
  `/workspace/lyricloom/logs/models-download.log` and run `lyricloom-pod models download all-defaults`.
- **whisper-cli fails on a new GPU:** the image builds whisper.cpp for compute capabilities 7.5 to 9.0
  (T4 to H100, RTX 20 to 40 series). For other cards, rebuild with
  `--build-arg CUDA_ARCHITECTURES=<value>`.
- **Logs:** each song's log is `/workspace/lyricloom/work/<hash>/log.txt`; `lyricloom-pod doctor`
  prints the folders in use.

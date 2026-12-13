# syntax=docker/dockerfile:1.7
#
# LyricLoom on a Runpod GPU Pod: the engine command line (`lyricloom process`, `models`, `doctor`)
# with CUDA PyTorch and a CUDA build of whisper.cpp. No desktop app: the Pod is driven over SSH,
# usually by scripts/runpod-sync.ps1 or scripts/runpod-sync.sh. See docs/runpod.md.
#
# Build from the repository root (x86_64 only; Runpod hosts are x86_64):
#   docker build --platform=linux/amd64 -f packaging/runpod/Dockerfile -t <registry>/lyricloom-runpod:2.2.1 .
#
# The base is an official Runpod image with Python 3.11 (LyricLoom requires >=3.11,<3.12), CUDA 12.4
# and Runpod's /start.sh, which installs $PUBLIC_KEY, starts sshd and the web terminal, then runs
# /post_start.sh. Its CMD is kept, so SSH keeps working.
# Pinned: runpod/pytorch:2.4.0-py3.11-cuda12.4.1-devel-ubuntu22.04
#   digest sha256:61a4aafb0094cd773f11eefa378929d5a687bd775febeb78eac62fc824141fb5 (checked 2026-12-12)
ARG BASE_IMAGE=runpod/pytorch:2.4.0-py3.11-cuda12.4.1-devel-ubuntu22.04@sha256:61a4aafb0094cd773f11eefa378929d5a687bd775febeb78eac62fc824141fb5

# ---------------------------------------------------------------------------------------------
# whisper.cpp with CUDA. The version matches docs/install-linux.md. Static ggml libraries, so the
# binary needs only the CUDA runtime libraries that the base image already has.
FROM ${BASE_IMAGE} AS whisper
ARG WHISPER_CPP_VERSION=v1.9.5
# Turing (T4) through Hopper (H100) and Ada (L4, L40S, RTX 4090); Blackwell needs a newer CUDA base.
ARG CUDA_ARCHITECTURES="75;80;86;89;90"
RUN apt-get update \
 && apt-get install -y --no-install-recommends git cmake ninja-build \
 && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "${WHISPER_CPP_VERSION}" https://github.com/ggml-org/whisper.cpp /src/whisper.cpp \
 && cmake -S /src/whisper.cpp -B /src/build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=1 -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHITECTURES}" -DWHISPER_BUILD_TESTS=OFF \
 && cmake --build /src/build --target whisper-cli -j"$(nproc)" \
 && install -D -m 0755 /src/build/bin/whisper-cli /out/whisper-cli

# ---------------------------------------------------------------------------------------------
FROM ${BASE_IMAGE}

# LYRICLOOM_DATA_DIR: settings, work cache, kept vocals and the ~5 GB of models live on the Pod's
# /workspace volume, so a stopped Pod (or a network volume) keeps them between sessions.
# LYRICLOOM_POD_LIBRARY: where the sync scripts put the music; the start hook makes it the library.
ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    LYRICLOOM_DATA_DIR=/workspace/lyricloom \
    LYRICLOOM_WHISPER_CLI=/opt/lyricloom/bin/whisper-cli \
    LYRICLOOM_POD_LIBRARY=/workspace/music

# ffmpeg and libsndfile for decoding and the separator (docs/install-linux.md).
RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg libsndfile1 \
 && rm -rf /var/lib/apt/lists/*

# The torch/torchaudio pair LyricLoom pins, as CUDA 12.4 wheels. The base ships torch 2.4.0 with a
# matching torchvision; torchvision is moved to the build that matches torch 2.4.1 so no mismatched
# pair is left behind. The constraints file keeps later installs from replacing any of them.
RUN printf 'torch==2.4.1\ntorchaudio==2.4.1\ntorchvision==0.19.1\n' > /opt/lyricloom-constraints.txt \
 && python3.11 -m pip install -c /opt/lyricloom-constraints.txt torch torchaudio torchvision \
      --index-url https://download.pytorch.org/whl/cu124

# LyricLoom's dependencies, read from pyproject.toml so this list cannot drift from the project.
# Left out: torch/torchaudio (above) and PySide6 (the desktop app only; the engine has no Qt imports).
COPY pyproject.toml /opt/lyricloom/src/pyproject.toml
RUN python3.11 - <<'EOF' > /tmp/requirements.txt
import re, tomllib
deps = tomllib.load(open("/opt/lyricloom/src/pyproject.toml", "rb"))["project"]["dependencies"]
skip = {"torch", "torchaudio", "pyside6"}
print("\n".join(d for d in deps if re.split(r"[\[<>=!~ ;]", d, maxsplit=1)[0].strip().lower() not in skip))
EOF
RUN python3.11 -m pip install -c /opt/lyricloom-constraints.txt -r /tmp/requirements.txt && rm /tmp/requirements.txt

# The package itself, last, so a code change does not reinstall the dependency layers.
COPY lyricloom /opt/lyricloom/src/lyricloom
COPY README.md LICENSE /opt/lyricloom/src/
RUN python3.11 -m pip install --no-deps /opt/lyricloom/src \
 && python3.11 -c "import lyricloom, torch, torchaudio, torchvision; \
assert torch.__version__.startswith('2.4.1') and torchaudio.__version__.startswith('2.4.1'), torch.__version__; \
print('lyricloom', lyricloom.VERSION, 'torch', torch.__version__, 'torchvision', torchvision.__version__)"

COPY --from=whisper /out/whisper-cli /opt/lyricloom/bin/whisper-cli
COPY packaging/runpod/lyricloom-pod /usr/local/bin/lyricloom-pod
COPY packaging/runpod/post_start.sh /post_start.sh
COPY packaging/runpod/pod_transfer.py /opt/lyricloom/pod_transfer.py
# A Windows checkout may have turned the scripts' line endings into CRLF; bash needs LF.
# whisper-cli is not run here: it loads the CUDA driver library, which only a GPU host provides.
# post_start.sh runs `lyricloom-pod doctor` on the Pod instead.
RUN sed -i 's/\r$//' /usr/local/bin/lyricloom-pod /post_start.sh \
 && chmod 0755 /usr/local/bin/lyricloom-pod /post_start.sh

# No CMD: the base image's /start.sh runs SSH, the web terminal and then /post_start.sh.

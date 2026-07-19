# syntax=docker/dockerfile:1
# Forge Neo | NVIDIA GPU

ARG CUDA_VERSION=12.6.3

FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu22.04

# See: https://download.pytorch.org/whl/
ARG TORCH_INDEX=cu126

# Pinned: official PyTorch wheels dropped Pascal (compute capability 6.x,
# e.g. Quadro P6000) support starting with the 2.8 series. Unpinned installs
# silently lose Pascal GPU support on every rebuild once a newer release
# lands on the index. 2.7.1/0.22.1 is the last pair confirmed working on
# Pascal via this index.
ARG TORCH_VERSION=2.7.1
ARG TORCHVISION_VERSION=0.22.1

# git ref (branch or tag) of Haoming02/sd-webui-forge-classic to clone.
# Defaults to the moving `neo` branch for local builds; CI pins this to a
# release tag (e.g. 2.27) so published images are reproducible.
ARG FORGE_REF=neo

ENV DEBIAN_FRONTEND=noninteractive \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    UV_PYTHON_DOWNLOADS=automatic \
    UV_NO_CACHE=1 \
    TORCH_INDEX_URL=https://download.pytorch.org/whl/${TORCH_INDEX}

# uv binary
COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv

# Dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential \
        curl \
        ffmpeg \
        git \
        libgl1 \
        libglib2.0-0 \
        libgomp1 \
        libtcmalloc-minimal4 \
    && rm -rf /var/lib/apt/lists/*

# User baked at Unraid's own nobody:users identity (99:100). The container
# starts as root and entrypoint.sh remaps forge to $PUID/$PGID at runtime
# (Unraid's PUID/PGID convention), so these build args just seed the account
# used to install into the venv below — they don't need to match any host.
ARG uid=99
ARG gid=100
ARG user=forge
ARG group=forge
RUN groupadd -g ${gid} ${group} 2>/dev/null || true \
    && useradd -u ${uid} -g ${gid} -d /home/forge -m -s /bin/bash ${user}

WORKDIR /home/forge/sd-webui

# Clone at build time
RUN git clone --branch ${FORGE_REF} --depth 1 --filter blob:none \
        https://github.com/Haoming02/sd-webui-forge-classic.git . \
    && chown -R ${uid}:${gid} /home/forge

USER ${uid}:${gid}

# Python 3.13 Virtual ENVironment
RUN uv venv venv --python 3.13 --seed

ENV VIRTUAL_ENV="/home/forge/sd-webui/venv" \
    PATH="/home/forge/sd-webui/venv/bin:$PATH" \
    PYTHON="/home/forge/sd-webui/venv/bin/python3.13"

# PyTorch Pre-Install
RUN uv pip install torch==${TORCH_VERSION} torchvision==${TORCHVISION_VERSION} \
    --index-url "https://download.pytorch.org/whl/${TORCH_INDEX}"

# Persistent Data Directories
RUN mkdir -p \
        models/Stable-diffusion \
        models/VAE \
        models/Lora \
        models/ControlNet \
        models/embeddings \
        extensions \
        config \
        output \
        tmp
# ^ tmp: not bind-mounted (webui root isn't persisted), but the default
# `temp_dir` config setting points here and gradio doesn't create it lazily
# when a custom temp_dir is configured — without it, the UI (not the API)
# throws FileNotFoundError saving gallery thumbnails on a fresh container.

# Runtime
COPY --chown=${uid}:${gid} entrypoint.sh /home/forge/sd-webui/entrypoint.sh
RUN chmod +x /home/forge/sd-webui/entrypoint.sh

# Back to root: entrypoint.sh needs it to remap forge to $PUID/$PGID before
# dropping privileges (via setpriv) to actually run the webui.
USER root

EXPOSE 7860

# extra time for prepare_environment() to run on first start
HEALTHCHECK --interval=30s --timeout=10s --start-period=300s --retries=15 \
    CMD curl -f http://localhost:7860/ || exit 1

ENTRYPOINT ["/home/forge/sd-webui/entrypoint.sh"]

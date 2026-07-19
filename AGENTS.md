# AGENTS.md

This file provides guidance to AI coding agents (Claude Code, etc.) when working with code in this repository.

## Project

A Dockerized deployment of **Stable Diffusion WebUI Forge Neo** (`Haoming02/sd-webui-forge-classic`, `neo` branch) for a home GPU host. This is infrastructure/config, not application code — there's no test suite; "correctness" here means the image builds and the container serves the webui with GPU access.

## Commands

```bash
docker compose up            # build (if needed) + start
docker compose up -d         # start detached
docker compose logs -f forge # follow webui startup logs
docker compose down           # stop and remove the container
```

One-time **host** setup (not part of the image, and not this repo's responsibility): the NVIDIA Container Toolkit must already be installed and configured on the Docker host for GPU passthrough to work. Users install/configure it themselves per NVIDIA's own instructions.

No lint/test commands — verification is: does `docker build` succeed, does the container pass its `HEALTHCHECK` (`curl http://localhost:7860/`), does the webui show existing models/extensions.

## Architecture

**Build-time (`Dockerfile`):** base image `nvidia/cuda:12.6.3-runtime-ubuntu22.04`. Python is managed by `uv`, not apt — a 3.13 venv is created at build time and only `torch`/`torchvision` (cu126 wheels) are pre-installed into it, pinned via `ARG TORCH_VERSION`/`ARG TORCHVISION_VERSION` (currently `2.7.1`/`0.22.1`) — **do not remove the pin**: official PyTorch wheels dropped Pascal-architecture (compute capability 6.x — e.g. Quadro P6000) GPU support starting with the 2.8 series, so an unpinned `uv pip install torch torchvision` silently loses Pascal support on the next rebuild. Symptom on an unsupported combo: sampling fails and gets logged as "Encountered Out of Memory during Sampling" even with VRAM free, because Forge's error handler mislabels the underlying "no kernel image available" CUDA error as OOM. The webui itself is `git clone --branch ${FORGE_REF}` of `Haoming02/sd-webui-forge-classic` at build time (not a submodule, not vendored); `FORGE_REF` defaults to the moving `neo` branch for local builds, but CI (see below) pins it to a release tag. All other Python deps (webui requirements, extension requirements) are **not** installed at build time — they're resolved by the webui's own `prepare_environment()` the first time the container starts, via `uv`. This means the first `docker compose up` after a build takes several minutes longer than subsequent starts.

**CI (`.github/workflows/build.yml`):** a daily scheduled workflow polls `Haoming02/sd-webui-forge-classic`'s latest GitHub release (there's no webhook option for a repo we don't own, so polling is the only mechanism). When a new tag shows up that isn't already published, it builds this Dockerfile with `FORGE_REF=<tag>` and pushes `ghcr.io/jairbj/forge-docker:<tag>` and `:latest` to GHCR. It's idempotent on the schedule trigger — it checks the registry for the tag before building, so re-runs are cheap. It can also be triggered manually (`workflow_dispatch`) with an optional `tag` input; leave it blank to build the latest release, or set it to rebuild/backfill a specific one — manual runs always build, bypassing the already-published check. `docker-compose.yml`'s `image:` field points at the published `:latest` tag; `docker compose pull` fetches it, while `build:` remains as a local-build fallback.

**User/permissions:** the container always starts as **root**; `entrypoint.sh` remaps a baked-in `forge` account to `$PUID`/`$PGID` at runtime (via `usermod -o`/`groupmod -o`) before dropping privileges with `setpriv` to actually run `launch.py`. This is Unraid's own PUID/PGID convention (its docker UI has dedicated fields for exactly this), so the same published image works unmodified on Unraid or any other host — no rebuild needed to match a host's uid/gid. Default is Unraid's `nobody:users` identity (`99:100`) if `PUID`/`PGID` aren't set; `docker-compose.yml` overrides them to `1000:100` to match this host. The `ARG uid`/`ARG gid` build args in the Dockerfile only seed the account used for build-time steps (creating the venv, etc.) — they're baked at `99:100` and aren't meant to be overridden per host anymore.

**Runtime (`entrypoint.sh`):** after the PUID/PGID remap above, reads `COMMANDLINE_ARGS` from the environment (compose sets `--enable-insecure-extension-access`; `--listen` is hardcoded in the script itself), symlinks `config.json`, `ui-config.json`, `styles.csv`, `user.css` from the `config/` bind mount into the webui root, re-chowns anything under the webui root not already owned by `$PUID:$PGID` (cheap on repeat starts — already-correct files are only `stat`'d), then `exec`s `launch.py` as `forge` via `setpriv`. The symlink step is what makes webui settings survive `docker compose down && up` — without it they'd reset because the webui root itself isn't persisted, only `config/` is.

**Volume layout (`docker-compose.yml`)** — note the paths that *don't* match their host folder name 1:1:

| Host path | Container path |
|---|---|
| `./output` | `/home/forge/sd-webui/output` |
| `./models` | `/home/forge/sd-webui/models` |
| `./extensions` | `/home/forge/sd-webui/extensions` |
| `./embeddings` | `/home/forge/sd-webui/models/embeddings` (neo defaults `--embeddings-dir` under `models/`, not the webui root) |
| `./config` | `/home/forge/sd-webui/config` (holds `config.json`, `ui-config.json`, `styles.csv`, `user.css` — see entrypoint note above) |

`./models` already contains the `Stable-diffusion/ VAE/ Lora/ ControlNet/` subfolder layout the webui expects — this is standard across A1111-family forks, so it round-trips without transformation.

`./extensions` holds plain git checkouts (`sd-civitai-browser-plus`, `sd-webui-civbrowser`, `sd-webui-infinite-image-browsing`) that the webui loads at runtime; they are not referenced anywhere in the Dockerfile.

**GPU requirement:** CUDA 12.6.3 / PyTorch cu126 requires host NVIDIA driver **560+**. If the container builds but crashes on CUDA init, check the host driver version before assuming a Dockerfile problem. Separately, GPU *architecture* matters independent of driver version: pre-Turing cards (Pascal, compute capability 6.x — Quadro P6000, GTX 10-series) need the pinned `TORCH_VERSION`/`TORCHVISION_VERSION` above; a newer unpinned PyTorch will load and even report the GPU correctly, then fail at sampling time with a misleading OOM-looking error.

## History

`docs/superpowers/specs/2026-07-14-forge-neo-migration-design.md` and `docs/superpowers/plans/2026-07-14-forge-neo-migration.md` document the migration from the old (unmaintained) `lllyasviel/stable-diffusion-webui-forge` setup to this one, including the reasoning behind the uid/gid defaults and volume remapping above.

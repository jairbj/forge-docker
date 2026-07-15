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

**Build-time (`Dockerfile`):** base image `nvidia/cuda:12.6.3-runtime-ubuntu22.04`. Python is managed by `uv`, not apt — a 3.13 venv is created at build time and only `torch`/`torchvision` (cu126 wheels) are pre-installed into it. The webui itself is `git clone --branch neo` of `Haoming02/sd-webui-forge-classic` at build time (not a submodule, not vendored). All other Python deps (webui requirements, extension requirements) are **not** installed at build time — they're resolved by the webui's own `prepare_environment()` the first time the container starts, via `uv`. This means the first `docker compose up` after a build takes several minutes longer than subsequent starts.

**User/permissions:** the container runs as a non-root `forge` user, created from `ARG uid`/`ARG gid` build args (`docker-compose.yml` passes `uid: "1000"`, `gid: "100"` — this matches the actual host user, not upstream's Unraid-oriented default of `99:100`). If deploying on a different host, update these build args to that host's uid/gid, or bind-mounted folders will hit permission errors instead of chown-ing data around it.

**Runtime (`entrypoint.sh`):** reads `COMMANDLINE_ARGS` from the environment (compose sets `--enable-insecure-extension-access`; `--listen` is hardcoded in the script itself), then symlinks `config.json`, `ui-config.json`, `styles.csv`, `user.css` from the `config/` bind mount into the webui root before exec-ing `launch.py`. This symlink step is what makes webui settings survive `docker compose down && up` — without it they'd reset because the webui root itself isn't persisted, only `config/` is.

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

**GPU requirement:** CUDA 12.6.3 / PyTorch cu126 requires host NVIDIA driver **560+**. If the container builds but crashes on CUDA init, check the host driver version before assuming a Dockerfile problem.

## History

`docs/superpowers/specs/2026-07-14-forge-neo-migration-design.md` and `docs/superpowers/plans/2026-07-14-forge-neo-migration.md` document the migration from the old (unmaintained) `lllyasviel/stable-diffusion-webui-forge` setup to this one, including the reasoning behind the uid/gid defaults and volume remapping above.

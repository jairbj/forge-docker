# forge-docker

Dockerized deployment of [Stable Diffusion WebUI Forge Neo](https://github.com/Haoming02/sd-webui-forge-classic) (`neo` branch) for a home GPU host.

## Requirements

- A Linux host with an **NVIDIA GPU**.
- **NVIDIA driver 560+** (this image is built on CUDA 12.6.3 / PyTorch cu126; older drivers will fail at CUDA init even if the container starts).
- **Docker** and **Docker Compose**.
- **NVIDIA Container Toolkit**, so Docker can pass the GPU through to containers. See below.

## 1. Install the NVIDIA Container Toolkit

Docker does not have GPU access by default — you need the **NVIDIA Container Toolkit** installed and configured on the host yourself (not inside any container) before building/running this project. Follow NVIDIA's official installation instructions for your distro, then configure the Docker runtime (`nvidia-ctk runtime configure --runtime=docker`) and restart Docker.

### Verify it works

Run a throwaway container that just calls `nvidia-smi`:

```bash
docker run --rm --gpus all nvidia/cuda:12.2.0-base-ubuntu22.04 nvidia-smi
```

If everything is set up correctly, you'll see the standard `nvidia-smi` table listing your GPU, driver version, and CUDA version. If this command fails (missing GPU, "unknown runtime", permission errors, etc.), fix that before trying to build/run this project — it's not a problem with this repo's Dockerfile.

## 2. Clone and set up folders

```bash
git clone <this-repo-url> forge-docker
cd forge-docker
```

The following folders are bind-mounted into the container and are intentionally **empty on a fresh clone** (only a `.gitkeep` placeholder is tracked, so the folders exist with your user's ownership instead of Docker creating them as `root`):

- `models/` — put your checkpoints under `models/Stable-diffusion/`, VAEs under `models/VAE/`, LoRAs under `models/Lora/`, ControlNet models under `models/ControlNet/`, etc.
- `embeddings/` — textual inversion embeddings.
- `extensions/` — plain `git clone` checkouts of any extensions you want loaded at startup, e.g.:
  ```bash
  git clone <extension-repo-url> extensions/<extension-name>
  ```
- `output/` — generated images land here.
- `config/` — holds your personal webui settings (`config.json`, `ui-config.json`, `styles.csv`, `user.css`). These are created automatically the first time the webui starts and persist across `docker compose down && up` (see [Config persistence](#config-persistence) below).

### uid/gid

The container always starts as root and remaps its internal user to `PUID`/`PGID` at runtime (Unraid's own PUID/PGID convention — the same env vars its docker UI already has fields for), then drops privileges to run the webui. `docker-compose.yml` sets `PUID: "1000"` / `PGID: "100"`, matching a typical single-user Linux desktop. If your host user has a different uid/gid, just change those two environment values — no rebuild needed, and the same prebuilt image (see below) works as-is. If unset, it defaults to Unraid's own `nobody:users` identity (`99`/`100`).

## 3. Build and run

```bash
docker compose up        # build (if needed) and start, attached
docker compose up -d      # start detached
docker compose logs -f forge  # follow startup logs
```

**Heads up on first run:** only `torch`/`torchvision` are pre-installed at build time. All other Python dependencies (webui requirements, extension requirements) are resolved by the webui itself the first time it starts, via `uv`. This means the **first** `docker compose up` after a build takes several minutes longer than subsequent starts — watch the logs, don't assume it's hung.

### Using the prebuilt image instead of building locally

A GitHub Actions workflow (`.github/workflows/build.yml`) polls upstream daily and, whenever a new
Forge Neo release is tagged, builds this Dockerfile pinned to that tag and publishes it to
`ghcr.io/jairbj/forge-docker`. `docker-compose.yml` already points `image:` at that tag, so instead
of building locally you can just pull:

```bash
docker compose pull      # fetch the latest published image
docker compose up -d
```

`docker compose up` still builds locally from your working tree if the image isn't present yet
(`build:` stays in `docker-compose.yml` as a fallback) — the two aren't mutually exclusive, `pull`
just gets you the upstream-tracked version without waiting on a local build. Because uid/gid are
resolved at runtime (see [above](#uidgid)), the same published image works on any host regardless
of its uid/gid — just set `PUID`/`PGID`.

The workflow can also be triggered manually from the **Actions** tab (`Run workflow`), with an
optional `tag` input — leave it blank to build whatever the latest upstream release is, or set it
to build/rebuild a specific one (e.g. to backfill an older release or pick up a local Dockerfile
change). Manual runs always build, even if that tag was already published.

Once healthy, open:

```
http://localhost:7860
```

## 4. Stop

```bash
docker compose down
```

## Config persistence

`config.json`, `ui-config.json`, `styles.csv`, and `user.css` live in `./config` on the host and are symlinked into the webui root at container start. This is what makes webui settings (including things like API keys for extensions) survive `docker compose down && up` — the webui root itself is not persisted, only `./config` is.

Because this folder can contain API keys or other personal settings, it is excluded via `.gitignore` and never committed. Keep your own backup of `./config` if you want to preserve your settings outside of this checkout.

## Volume layout

| Host path | Container path |
|---|---|
| `./output` | `/home/forge/sd-webui/output` |
| `./models` | `/home/forge/sd-webui/models` |
| `./extensions` | `/home/forge/sd-webui/extensions` |
| `./embeddings` | `/home/forge/sd-webui/models/embeddings` |
| `./config` | `/home/forge/sd-webui/config` |

## More details

See [AGENTS.md](AGENTS.md) for a deeper architectural breakdown (build-time vs. runtime behavior, why the volume paths are mapped the way they are, etc.), and `docs/superpowers/` for the design history of this setup.

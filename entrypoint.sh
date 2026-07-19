#!/bin/bash
set -euo pipefail

# TCMalloc reduces memory fragmentation under large model workloads
export LD_PRELOAD=/usr/lib/x86_64-linux-gnu/libtcmalloc_minimal.so.4

# Container starts as root so uid/gid can be remapped at runtime (Unraid's
# PUID/PGID convention). Default to Unraid's own nobody:users identity;
# override via environment to match a different host.
PUID="${PUID:-99}"
PGID="${PGID:-100}"

if [[ "$(id -u forge)" != "$PUID" ]]; then
    usermod -o -u "$PUID" forge
fi
if [[ "$(id -g forge)" != "$PGID" ]]; then
    groupmod -o -g "$PGID" forge
fi

# Read COMMANDLINE_ARGS then unset it
RAW_ARGS="${COMMANDLINE_ARGS:-}"
unset COMMANDLINE_ARGS

EXTRA_ARGS=()
if [[ -n "$RAW_ARGS" ]]; then
    read -ra EXTRA_ARGS <<< "$RAW_ARGS"
fi

# Symlink settings files into the config bind-mount so they persist across container recreations
for f in config.json ui-config.json styles.csv user.css; do
    ln -sf /home/forge/sd-webui/config/$f /home/forge/sd-webui/$f
done

# Re-own anything not already matching PUID/PGID. On repeat starts this is
# cheap: files already owned correctly are only stat'd, not chowned.
find /home/forge/sd-webui \( \! -uid "$PUID" -o \! -gid "$PGID" \) -exec chown -h "$PUID:$PGID" {} +

# setpriv doesn't reset $HOME: the container starts as root, and Docker sets
# HOME=/root for that root process, which would otherwise leak into the
# dropped-privilege launch.py process even though it runs as forge (uid
# $PUID). Tools that cache under ~ (e.g. triton) would then fail with
# EACCES trying to write into /root. --reset-env would fix this too, but it
# also clobbers PATH, breaking the venv-first PATH set at image build time.
export HOME=/home/forge

exec setpriv --reuid="$PUID" --regid="$PGID" --clear-groups \
    python /home/forge/sd-webui/launch.py \
    --listen \
    "${EXTRA_ARGS[@]}" \
    "$@"

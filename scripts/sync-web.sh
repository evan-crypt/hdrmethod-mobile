#!/usr/bin/env bash
# Copies the web app and the FFmpeg cores into a native project.
set -euo pipefail

dest="${1:?usage: sync-web.sh <dest>}"
root="$(cd "$(dirname "$0")/.." && pwd)"
version="0.12.10"
cache="${CORE_CACHE:-$root/.core-cache}"

rm -rf "$dest"
mkdir -p "$dest"
cp "$root/index.html" "$root/icon.svg" "$dest/"
cp -R "$root/css" "$root/js" "$dest/"

for pkg in core-mt core; do
  dir="$cache/$pkg-$version"
  if [ ! -f "$dir/ffmpeg-core.wasm" ]; then
    tmp="$(mktemp -d)"
    (cd "$tmp" && npm pack --silent "@ffmpeg/$pkg@$version" >/dev/null)
    tar -xzf "$tmp"/*.tgz -C "$tmp"
    mkdir -p "$dir"
    cp "$tmp"/package/dist/esm/ffmpeg-core.* "$dir/"
    rm -rf "$tmp"
  fi
  mkdir -p "$dest/js/vendor/core/$pkg"
  cp "$dir"/ffmpeg-core.* "$dest/js/vendor/core/$pkg/"
done

echo "Synced web app to $dest"

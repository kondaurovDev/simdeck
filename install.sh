#!/bin/sh
# Installs the latest simdeck release: curl -fsSL https://raw.githubusercontent.com/kondaurovDev/simdeck/main/install.sh | sh
set -eu
[ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ] || { echo "simdeck runs on Apple silicon Macs only" >&2; exit 1; }
dir="${SIMDECK_INSTALL_DIR:-$HOME/.local/bin}"
tag=$(curl -fsSL https://api.github.com/repos/kondaurovDev/simdeck/releases/latest | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p')
[ -n "$tag" ] || { echo "no simdeck release found" >&2; exit 1; }
version="${tag#v}"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "https://github.com/kondaurovDev/simdeck/releases/download/$tag/simdeck-$version-macos-arm64.tar.gz" | tar -xz -C "$tmp"
mkdir -p "$dir"
install -m 755 "$tmp/simdeck" "$dir/simdeck"
echo "simdeck $version → $dir/simdeck"
case ":$PATH:" in *":$dir:"*) ;; *) echo "add $dir to your PATH" ;; esac

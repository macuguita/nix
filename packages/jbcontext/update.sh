#!/usr/bin/env bash
# Update packages/jbcontext/default.nix to the latest Air Context CLI release.
# Reads the channel's version.txt pointer (the same source of truth as the
# official install.sh), then re-prefetches the binary hash for every platform.
# Requires curl, jq and nix on PATH.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pkg="$here/default.nix"

version=$(curl -fsSL "https://download.jetbrains.com/jetbrains-context/release/version.txt" | tr -d '[:space:]')

# install.sh accepts only dotted-integer versions; mirror that here so an
# HTML error page never gets written into the package.
if ! printf '%s' "$version" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
  echo "could not parse version.txt" >&2
  exit 1
fi

echo "latest jbcontext: $version"

for p in linux-x64 linux-arm64 macos-x64 macos-arm64; do
  url="https://download.jetbrains.com/jetbrains-context/builds/v${version}/context-native-${p}-${version}"
  hash=$(nix store prefetch-file --json "$url" | jq -r .hash)
  sed -i.bak -E \
    -e "s|\"${p}\" = \"sha256-[^\"]*\";|\"${p}\" = \"${hash}\";|" \
    "$pkg"
done

sed -i.bak -E \
  -e "s|version = \"[^\"]*\";|version = \"${version}\";|" \
  "$pkg"

rm "$pkg.bak"
echo "updated $pkg -> $version"

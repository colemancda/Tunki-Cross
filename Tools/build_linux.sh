#!/bin/bash
# usage: Tools/build_linux.sh [x86_64|aarch64]
# Builds Tunki Cross for Linux and packs tunki-cross-linux-<arch>.tar.gz in .build/dist. Run it on Linux, or from
# macOS through Docker:
#   docker build -t tunkicross-linux Tools/Linux
#   docker run --rm -v "$PWD":/src -w /src tunkicross-linux Tools/build_linux.sh
# (add `--platform linux/amd64` to `docker build` and `docker run` for x86_64.)
#
# The Swift runtime, Foundation and every package are linked in (--static-swift-stdlib). SDL3 and SDL3_mixer, which
# distributions don't all have in the versions needed, are copied beside the binary and found through an $ORIGIN
# rpath. What's left to load from the machine is glibc, libstdc++ and what SDL
# and Cairo load: the GPU driver, X11 or Wayland, and the sound server.
set -euo pipefail
cd "$(dirname "$0")/.."

arch="${1:-$(uname -m)}"
[ "$arch" = "$(uname -m)" ] || { echo "build $arch on an $arch machine or container (this is $(uname -m))" >&2; exit 1; }

swift build -c release --static-swift-stdlib -Xlinker -rpath -Xlinker '$ORIGIN/lib'
bin="$(swift build -c release --show-bin-path)"

name="tunki-cross-linux-$arch"
out=".build/dist/$name"
rm -rf "$out" && mkdir -p "$out/lib"
cp "$bin/TunkiCross" "$out/tunki-cross"
strip "$out/tunki-cross"
cp -R "$bin/TunkiCross_TunkiCross.bundle" "$out/"
for lib in $(ldd "$out/tunki-cross" | awk '/libSDL3(_mixer)?\.so/ { print $3 }'); do
    cp -L "$lib" "$out/lib/"
done
cp LICENSE "$out/"

echo "== needed libraries"
readelf -d "$out/tunki-cross" | awk '/NEEDED/ { print $5 }'
echo "== glibc floor"
objdump -T "$out/tunki-cross" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1

tar -C .build/dist -czf ".build/dist/$name.tar.gz" "$name"
echo "== $(du -h ".build/dist/$name.tar.gz" | cut -f1) .build/dist/$name.tar.gz"

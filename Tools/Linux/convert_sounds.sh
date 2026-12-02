#!/bin/bash
# usage: Tools/Linux/convert_sounds.sh
# Makes the Linux build's sounds: an Ogg Vorbis copy of each m4a in TunkiCross.swiftpm/Resources/Sounds, in
# Resources/Linux/Sounds. SDL_mixer can't read AAC, and Ogg Vorbis loops without a gap. Run it again when a sound
# changes. It needs an ffmpeg with libvorbis (Homebrew's has only the experimental encoder), such as Debian's:
#   docker run --rm -v "$PWD":/src -w /src debian:trixie sh -c \
#     'apt-get update -qq && apt-get install -y -qq --no-install-recommends ffmpeg >/dev/null && Tools/Linux/convert_sounds.sh'
set -euo pipefail
cd "$(dirname "$0")/../.."

out=Resources/Linux/Sounds
rm -rf "$out" && mkdir -p "$out"
for file in TunkiCross.swiftpm/Resources/Sounds/*.m4a; do
    name="$(basename "$file" .m4a)"
    ffmpeg -hide_banner -loglevel error -i "$file" -map_metadata -1 -c:a libvorbis -q:a 4 "$out/$name.ogg"
done
du -sh "$out"

# Builds and runs Tunki Cross for Linux: Swift with SDL3, Cairo and Mesa, and for headless runs a virtual display
# and xdotool to press keys in it.
#   docker build -t tunkicross-linux Tools/Linux
#   docker run --rm -v "$PWD":/src -w /src tunkicross-linux swift build
FROM swift:6.4-trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        cmake ninja-build pkg-config file xvfb xauth xdotool fonts-dejavu-core \
        libcairo2-dev libfontconfig-dev libfreetype-dev \
        libgl1 libegl1 libgles2 libgl1-mesa-dri mesa-utils \
        libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev libxi-dev libxss-dev \
        libxtst-dev libxkbcommon-dev libwayland-dev wayland-protocols libdrm-dev libgbm-dev \
        libegl-dev libgl-dev libgles-dev libpulse-dev libasound2-dev libdbus-1-dev libudev-dev \
    && rm -rf /var/lib/apt/lists/*

# SDL3_mixer plays the game's sounds. Debian doesn't package it, and it needs SDL 3.4 where Debian has 3.2, so both
# are built here, into /usr/local. SDL_mixer only gets the decoders it carries itself (Ogg Vorbis through
# stb_vorbis, WAV, MP3, FLAC), so it needs no other libraries. Tools/build_linux.sh ships both beside the game.
ARG SDL=3.4.20
ADD https://github.com/libsdl-org/SDL/releases/download/release-${SDL}/SDL3-${SDL}.tar.gz /tmp/
RUN tar -xzf /tmp/SDL3-${SDL}.tar.gz -C /tmp \
    && cmake -S /tmp/SDL3-${SDL} -B /tmp/sdl -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_STATIC=OFF \
    && cmake --build /tmp/sdl && cmake --install /tmp/sdl && ldconfig \
    && rm -rf /tmp/SDL3-${SDL} /tmp/SDL3-${SDL}.tar.gz /tmp/sdl
ARG SDL_MIXER=3.2.6
ADD https://github.com/libsdl-org/SDL_mixer/releases/download/release-${SDL_MIXER}/SDL3_mixer-${SDL_MIXER}.tar.gz /tmp/
RUN tar -xzf /tmp/SDL3_mixer-${SDL_MIXER}.tar.gz -C /tmp \
    && cmake -S /tmp/SDL3_mixer-${SDL_MIXER} -B /tmp/sdl-mixer -G Ninja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr/local -DSDLMIXER_VENDORED=OFF -DSDLMIXER_TESTS=OFF -DSDLMIXER_EXAMPLES=OFF \
        -DSDLMIXER_FLAC_LIBFLAC=OFF -DSDLMIXER_GME=OFF -DSDLMIXER_MOD=OFF -DSDLMIXER_MP3_MPG123=OFF \
        -DSDLMIXER_MIDI=OFF -DSDLMIXER_OPUS=OFF -DSDLMIXER_VORBIS_VORBISFILE=OFF -DSDLMIXER_WAVPACK=OFF \
    && cmake --build /tmp/sdl-mixer && cmake --install /tmp/sdl-mixer && ldconfig \
    && rm -rf /tmp/SDL3_mixer-${SDL_MIXER} /tmp/SDL3_mixer-${SDL_MIXER}.tar.gz /tmp/sdl-mixer

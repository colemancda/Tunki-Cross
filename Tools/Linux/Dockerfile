# Builds and runs Tunki Cross for Linux: Swift with SDL3, Cairo and Mesa, and for headless runs a virtual display
# and xdotool to press keys in it.
#   docker build -t tunkicross-linux Tools/Linux
#   docker run --rm -v "$PWD":/src -w /src tunkicross-linux swift build
FROM swift:6.4-trixie
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        cmake ninja-build pkg-config file xvfb xauth xdotool fonts-dejavu-core \
        libsdl3-dev libcairo2-dev libfontconfig-dev libfreetype-dev \
        libgl1 libegl1 libgles2 libgl1-mesa-dri mesa-utils \
        libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev libxi-dev libxss-dev \
        libxtst-dev libxkbcommon-dev libwayland-dev wayland-protocols libdrm-dev libgbm-dev \
        libegl-dev libgl-dev libgles-dev libpulse-dev libasound2-dev libdbus-1-dev libudev-dev \
    && rm -rf /var/lib/apt/lists/*

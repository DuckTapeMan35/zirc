#!/usr/bin/env bash
# Makes screenshots.png without a Cardputer. Needs ImageMagick.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/screenshots
# musl comes with Zig, so it does not matter where the system keeps its libc.
target="$(uname -m)-linux-musl"
zig build-obj main/app.zig -target "$target" -OReleaseSafe -femit-bin=build/screenshots/app.o
cd build/screenshots
zig cc -target "$target" ../../tools/screenshots.c app.o -o zirc
./zirc

# Bigger, but still sharp, in two rows of two.
magick montage screenshot-*.ppm -filter point -resize 300% -tile 2x2 -geometry +12+12 \
  -background none -strip -define png:compression-level=9 ../../screenshots.png

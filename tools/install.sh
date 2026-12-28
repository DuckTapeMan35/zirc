#!/usr/bin/env bash
# Builds the app and installs it through Launcher.
set -e
port=/dev/ttyACM0

idf.py build
stty -F "$port" raw -echo -hupcl
printf L >"$port" # ask the running app to open Launcher
python tools/serial_flasher.py -p "$port" -f build/cardputer-irc.bin \
  --overwrite --no-reset --boot-timeout 30

#!/bin/bash
# Prints the SDKCONFIG_DEFAULTS list for a beta board, lowest priority first:
# upstream's shared defaults, then this repo's board file. Upstream's files are
# relative to snapclient-develop/, where idf.py runs. IDF adds
# sdkconfig.defaults.esp32s3 (which turns PSRAM on) by itself.
#
# Usage: idf.py -D SDKCONFIG_DEFAULTS="$(../configs-beta/layers.sh hifi-esp32)" build
set -e
board_file="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sdkconfig.defaults.$1"
if [ ! -f "$board_file" ]; then
    echo "Error: no beta config for '$1': $board_file" >&2
    exit 1
fi
if grep -q '^CONFIG_IDF_TARGET="esp32"$' "$board_file"; then
    echo "sdkconfig.defaults;sdkconfig.defaults_psram;$board_file"
else
    echo "sdkconfig.defaults;$board_file"
fi

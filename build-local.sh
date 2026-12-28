#!/bin/bash

# Local build script that mimics the GitHub Actions workflow.
# Builds every configuration for one or both firmware channels and
# refreshes the matching binaries and manifests under docs/artifacts.
#
# Usage:
#   ./build-local.sh                 # stable channel only (default)
#   ./build-local.sh beta            # beta channel only
#   ./build-local.sh stable beta     # both channels
#   ./build-local.sh all             # both channels
#
# Channels:
#   stable -> snapclient/         (upstream master)
#   beta   -> snapclient-develop/ (upstream develop)
#
# stable uses the full sdkconfigs in configs/; beta uses upstream's own defaults
# plus the board files in configs-beta/.

set -e  # Exit on error

# Get the script directory (project root)
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
cd "$SCRIPT_DIR"

# ---- Resolve requested channels ------------------------------------------
CHANNELS=()
if [ "$#" -eq 0 ]; then
    CHANNELS=(stable)
else
    for arg in "$@"; do
        case "$arg" in
            all)    CHANNELS=(stable beta) ;;
            stable) CHANNELS+=(stable) ;;
            beta)   CHANNELS+=(beta) ;;
            -h|--help)
                sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'
                exit 0
                ;;
            *)
                echo "Error: unknown channel '$arg' (expected stable, beta, or all)."
                exit 1
                ;;
        esac
    done
fi

echo "=========================================="
echo "Local Build Script for Snapcast Binaries"
echo "=========================================="
echo "Channels: ${CHANNELS[*]}"
echo ""

# Check if docker is running
if ! docker info > /dev/null 2>&1; then
    echo "Error: Docker is not running. Please start Docker and try again."
    exit 1
fi

# Generate date string
datestring=$(date '+%Y-%m-%d')
echo "Build date: $datestring"
echo ""

mkdir -p docs/artifacts/binaries

for channel in "${CHANNELS[@]}"; do
    if [ "$channel" = "beta" ]; then
        src_dir="snapclient-develop"
        IDF_IMAGE="espressif/idf:v5.5.5"  # the version upstream develop is built with
        # beta artifacts carry a -beta marker so they never collide with stable
        slug_suffix="-beta"
        tpl_suffix="-beta"
    else
        src_dir="snapclient"
        IDF_IMAGE="espressif/idf:v5.5.1"
        slug_suffix=""
        tpl_suffix=""
    fi

    if [ ! -d "$SCRIPT_DIR/$src_dir" ]; then
        echo "Error: $src_dir/ is missing. Run:"
        echo "  git submodule sync --recursive && git submodule update --init --recursive"
        exit 1
    fi

    echo "=========================================="
    echo "Channel: $channel  (source: $src_dir)"
    echo "Revision: $(git -C "$src_dir" rev-parse HEAD)"
    echo "=========================================="
    echo ""
    echo "Starting Docker container with ESP-IDF ${IDF_IMAGE#*:}..."
    echo ""

    docker run --rm \
        -v "$SCRIPT_DIR/$src_dir:/project" \
        -v "$SCRIPT_DIR/configs:/project/configs" \
        -v "$SCRIPT_DIR/configs-beta:/project/configs-beta" \
        -v "$SCRIPT_DIR/docs/artifacts:/project/artifacts" \
        -w /project \
        "$IDF_IMAGE" \
        /bin/bash -c "
            set -e
            . /opt/esp/idf/export.sh

            echo 'Building all configurations...'
            echo ''

            for config_file in configs/sdkconfig.*; do
                config=\${config_file#configs/sdkconfig.}

                # Skip old configs
                if [[ \"\$config\" == \"old\" ]]; then
                    continue
                fi

                echo '=========================================='
                echo \"Building: \$config ($channel)\"
                echo '=========================================='

                # Use separate build directory for each config
                build_dir=\"build-$channel-\$config\"

                # Build with custom build directory
                if [ \"$channel\" = beta ]; then
                    rm -f sdkconfig
                    layers=\$(bash configs-beta/layers.sh \"\$config\")
                    idf.py -B \$build_dir -D SDKCONFIG_DEFAULTS=\"\$layers\" build
                else
                    cp \$config_file sdkconfig
                    idf.py -B \$build_dir build
                fi

                # Copy binaries to artifacts (same four parts the manifests reference)
                prefix=\"artifacts/binaries/\$config-snapclient$slug_suffix-$datestring\"
                cp \$build_dir/snapclient.bin \$prefix-snapclient.bin
                cp \$build_dir/ota_data_initial.bin \$prefix-ota_data_initial.bin
                cp \$build_dir/bootloader/bootloader.bin \$prefix-bootloader.bin
                cp \$build_dir/partition_table/partition-table.bin \$prefix-partition-table.bin

                rm -rf \$build_dir sdkconfig

                echo \"✓ Build completed for \$config ($channel)\"
                echo ''
            done

            echo '=========================================='
            echo 'All builds completed successfully!'
            echo '=========================================='
        "

    # Update manifest files for this channel only
    echo ""
    echo "Updating $channel manifest files..."
    for config_file in configs/sdkconfig.*; do
        config="${config_file#configs/sdkconfig.}"
        [ "$config" = "old" ] && continue

        template="docs/artifacts/templates/manifest-$config$tpl_suffix-template.json"
        manifest="docs/artifacts/manifest-$config$tpl_suffix-latest.json"

        if [ -f "$template" ]; then
            sed -e "s/latest/$datestring/g" "$template" > "$manifest"
            echo "✓ Updated $(basename "$manifest")"
        else
            echo "! No template for $config ($channel): $template"
        fi
    done
    echo ""
done

# Record which upstream revision each channel was built from
{
    echo "{"
    echo "  \"built\": \"$datestring\","
    printf '  "stable": { "branch": "master", "revision": "%s" },\n' \
        "$(git -C snapclient rev-parse HEAD 2>/dev/null)"
    printf '  "beta": { "branch": "develop", "revision": "%s" }\n' \
        "$(git -C snapclient-develop rev-parse HEAD 2>/dev/null)"
    echo "}"
} > docs/artifacts/revisions.json

echo "=========================================="
echo "Build completed successfully!"
echo "=========================================="
echo ""
echo "Channels built: ${CHANNELS[*]}"
echo "Binaries are in: docs/artifacts/binaries/"
echo "Manifests updated with date: $datestring"
echo ""
echo "To commit these changes:"
echo "  git add docs/artifacts"
echo "  git commit -m 'Update binaries - $datestring'"
echo "  git push"
echo ""

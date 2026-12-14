#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Renders the island's pages to PNG without a window and checks each render.
#
# The test binary (./build.sh --test) compiles a chosen subset of Sources against
# test doubles, which cannot host a whole page and its services. This harness
# compiles the full Openbar module (minus main.swift) with its own entry point
# instead, draws each page with sample data through NSHostingView and
# cacheDisplay, and exits non-zero when a check fails.
#
#   Tests/NotchPageRenders/render.sh                 checks only
#   OPENBAR_NOTCH_PAGES_RENDER_DIR=<dir> Tests/NotchPageRenders/render.sh
#                                                    also writes <dir>/<page>.png
#
# Pages read sample values the harness sets (System reads the Mac's own
# readings), preferences are registered in memory, and no service is synced
# with the app's preferences, so nothing starts watching, polling or capturing.
set -euo pipefail
cd "$(dirname "$0")/../.."

PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
if [[ -z "${DEVELOPER_DIR:-}" && -d "$PINNED_SDK" ]]; then
    SDK="$PINNED_SDK"
    COMPAT=(-Xfrontend -interface-compiler-version -Xfrontend 6.3.2)
else
    SDK="$(xcrun --show-sdk-path)"
    COMPAT=()
fi

OBJ="build/objects/notch-page-renders"
mkdir -p "$OBJ"
SOURCES=(${(f)"$(find Sources/Openbar -name '*.swift' ! -path 'Sources/Openbar/main.swift' | sort)"})
SOURCES+=(Sources/IslandProtocol/*.swift Tests/NotchPageRenders/*.swift)
MAP="$OBJ/output-file-map.json"
{
    print -r -- "{"
    print -r -- "  \"\": { \"swift-dependencies\": \"$OBJ/master.swiftdeps\" }"
    for f in "${SOURCES[@]}"; do
        a="${f//\//__}"; a="${a%.swift}"
        print -r -- ", \"$f\": { \"object\": \"$OBJ/$a.o\", \"swift-dependencies\": \"$OBJ/$a.swiftdeps\" }"
    done
    print -r -- "}"
} > "$MAP"

echo "▸ Compiling the page renders against $(basename "$SDK")…"
swiftc -Onone -suppress-warnings -incremental -enable-batch-mode -j "$(sysctl -n hw.logicalcpu)" -module-name OpenbarPageRenders -D OPENBAR_DEVELOPMENT \
    -output-file-map "$MAP" -target arm64-apple-macosx14.0 -sdk "$SDK" "${COMPAT[@]}" \
    -I Sources/VMStatisticsCompat -I Sources/HIDEventSystem -I Sources/CArchive \
    "${SOURCES[@]}" -o build/notch-page-renders

# Some services run helpers on first use (Keep Awake asks `sudo -n pmset`,
# Now Playing starts perl) and a few pages could reach the network. The pages
# only need sample data, so the renders run with those denied.
PROFILE='(version 1)
(allow default)
(deny process-exec (literal "/usr/bin/sudo") (literal "/usr/bin/pmset") (literal "/usr/bin/osascript")
    (literal "/usr/bin/perl") (literal "/usr/bin/open") (literal "/usr/bin/gh") (literal "/opt/homebrew/bin/gh"))
(deny network-outbound (remote ip))'

echo "▸ Rendering the island's pages…"
/usr/bin/sandbox-exec -p "$PROFILE" ./build/notch-page-renders "$@"

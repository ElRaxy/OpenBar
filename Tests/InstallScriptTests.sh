#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

# Runs Tools/install.sh, the curl one-liner's script, against a GitHub stand-in
# (Tests/Fixtures/install-sh/server.py) with releases of a fixture app signed
# by a throwaway Ed25519 key. Everything goes into a temporary folder under
# its own bundle id: the real /Applications/Openbar.app and a running Openbar
# are never read, quit or replaced.
#
#   Tests/InstallScriptTests.sh          the fixture tests (Xcode's swiftc and python3)
#   Tests/InstallScriptTests.sh --real   also installs the real newest release
#                                        from GitHub into a temporary folder
set -euo pipefail
cd "$(dirname "$0")/.."
REPO_ROOT=$PWD
SCRIPT=$REPO_ROOT/Tools/install.sh
FIXTURES=$REPO_ROOT/Tests/Fixtures/install-sh
# Its own id per run, so two runs at once don't share an app or settings.
TEST_ID=com.openbar.install-test.$$
PORT=${OPENBAR_TEST_PORT:-18408}
REAL=0
[[ "${1:-}" == "--real" ]] && REAL=1

rig=$(mktemp -d "${TMPDIR:-/tmp}/openbar-install-test.XXXXXX")
rig=${rig:A}
srv=$rig/srv
apps=$rig/Applications
server_pid=""
failures=0
passes=0

fixture_pids() {
    osascript -l JavaScript -e 'ObjC.import("AppKit");
        function run(argv) {
            const a = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(argv[0]);
            const out = [];
            for (let i = 0; i < a.count; i++) out.push(a.objectAtIndex(i).processIdentifier);
            return out.join(" ");
        }' "$TEST_ID" </dev/null
}

cleanup() {
    local pid
    for pid in ${=$(fixture_pids 2>/dev/null)}; do kill -9 "$pid" 2>/dev/null || true; done
    [[ -n "$server_pid" ]] && kill "$server_pid" 2>/dev/null || true
    defaults delete "$TEST_ID" >/dev/null 2>&1 || true
    # cfprefsd can write an emptied domain back once; give it a moment.
    for _ in 1 2 3; do rm -f "$HOME/Library/Preferences/$TEST_ID.plist"; sleep 0.3; done
    local lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
    for app in "$apps"/*.app(N) "$rig"/build/*/Openbar.app(N); do "$lsregister" -u "$app" >/dev/null 2>&1 || true; done
    chmod -R u+w "$rig" 2>/dev/null
    command rm -rf "$rig"
}
trap cleanup EXIT

pass() { passes=$((passes + 1)); print "ok   $1"; }
flunk() {
    failures=$((failures + 1))
    print -u2 "FAIL $1"
    [[ -f "$rig/out" ]] && sed 's/^/     | /' "$rig/out" >&2 || true
}
check() { # check <name> <condition...>
    local name=$1; shift
    if "$@"; then pass "$name"; else flunk "$name"; fi
}

print "▸ Building the fixture app and the signer"
mkdir -p "$rig/bin" "$srv" "$apps" "$rig/tmp" "$rig/build"
xcrun swiftc -O "$FIXTURES/FixtureApp.swift" -o "$rig/bin/Openbar" 2>/dev/null
xcrun swiftc -O Tools/sign-update.swift -o "$rig/bin/sign-update" 2>/dev/null
export OPENBAR_UPDATE_KEY=$(head -c 32 /dev/urandom | base64)
test_key=$("$rig/bin/sign-update" --public-key)

# release <version> [corrupt] — a signed DMG and .sig where GitHub keeps them.
release() {
    local version=$1 app=$rig/build/$1/Openbar.app
    local out=$srv/gh/wrr-studio/OpenBar/releases/download/v$version
    mkdir -p "$app/Contents/MacOS" "$out"
    cp "$rig/bin/Openbar" "$app/Contents/MacOS/Openbar"
    cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$TEST_ID</string>
<key>CFBundleExecutable</key><string>Openbar</string>
<key>CFBundleName</key><string>Openbar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - "$app" 2>/dev/null
    hdiutil create -quiet -volname Openbar -srcfolder "$app" -format UDZO -ov "$out/Openbar-$version.dmg"
    "$rig/bin/sign-update" "$out/Openbar-$version.dmg" >/dev/null
    if [[ "${2:-}" == corrupt ]]; then
        # One byte changed after signing, as a tampered mirror would serve it.
        printf 'X' | dd of="$out/Openbar-$version.dmg" bs=1 seek=4096 conv=notrunc 2>/dev/null
    fi
}

# api <json> — what GitHub's releases list answers.
api() {
    mkdir -p "$srv/api/repos/wrr-studio/OpenBar"
    print -r -- "$1" >"$srv/api/repos/wrr-studio/OpenBar/releases"
}
mac_release() { # JSON for a published Mac release with its two files
    print -r -- "{\"tag_name\":\"v$1\",\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\"Openbar-$1.dmg\"},{\"name\":\"Openbar-$1.dmg.sig\"}]}"
}

if curl -s -o /dev/null "http://127.0.0.1:$PORT/"; then
    print -u2 "Port $PORT is taken; run with OPENBAR_TEST_PORT=<a free port>."
    exit 1
fi
python3 "$FIXTURES/server.py" "$srv" "$PORT" &
server_pid=$!
for _ in {1..50}; do [[ -s "$srv/requests.log" ]] && break; curl -s -o /dev/null "http://127.0.0.1:$PORT/ready" || true; sleep 0.1; done
[[ -s "$srv/requests.log" ]] || { print -u2 "The fixture server didn't start on port $PORT."; exit 1; }

# install [env...] — runs the script as the one-liner does (curl | sh), with
# the test switches. Output in $rig/out, status in $install_status.
install_status=0
install() {
    : >"$srv/requests.log"
    install_status=0
    env OPENBAR_INSTALL_DIR="$apps" OPENBAR_GITHUB="http://127.0.0.1:$PORT/gh" \
        OPENBAR_API="http://127.0.0.1:$PORT/api" OPENBAR_PUBLIC_KEY="$test_key" \
        OPENBAR_BUNDLE_ID="$TEST_ID" OPENBAR_QUIT_TIMEOUT=6 TMPDIR="$rig/tmp/" "$@" \
        sh -c 'curl -q -fsSL "file://$0" | ${OPENBAR_TEST_SHELL:-/bin/sh}' "${SCRIPT// /%20}" >"$rig/out" 2>&1 \
        || install_status=$?
}
installed_version() {
    local plist=$apps/Openbar.app/Contents/Info.plist
    if [[ -f "$plist" ]]; then /usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist"; else print none; fi
}
said() { grep -qF -- "$1" "$rig/out"; }
no_leftovers() {
    [[ -z "$(ls -A "$rig/tmp")" ]] && [[ -z "$(ls -A "$apps" | grep -v '^Openbar.app$' || true)" ]] \
        && ! mount | grep -qF "$rig/tmp"
}
wait_report() { # wait_report <line> — the fixture app writes it when it starts or quits
    for _ in {1..100}; do grep -qxF -- "$1" "$rig/report" 2>/dev/null && return 0; sleep 0.1; done
    return 1
}
running() { [[ -n "$(fixture_pids)" ]]; }

defaults write "$TEST_ID" reportPath "$rig/report"

print "▸ The Ed25519 check (RFC 8032 test vectors, run by the script's own verifier)"
sed -n "/<<'OPENBAR_JS'$/,/^OPENBAR_JS$/p" "$SCRIPT" | sed '1d;$d' >"$rig/helper.js"
vector() { # vector <public key hex> <message hex> <signature hex> <ok|bad>
    local key=$(print -n "$1" | xxd -r -p | base64)
    print -n "$3" | xxd -r -p | base64 >"$rig/vector.sig"
    print -n "$2" | xxd -r -p >"$rig/vector.msg"
    osascript -l JavaScript "$rig/helper.js" prefix "$rig/vector.sig" "$key" "$rig/vector.prefix" >/dev/null </dev/null
    local hash=$(cat "$rig/vector.prefix" "$rig/vector.msg" | openssl dgst -sha512 -binary | od -An -v -tx1 | tr -d ' \n')
    [[ "$(osascript -l JavaScript "$rig/helper.js" verify "$rig/vector.sig" "$key" "$hash" </dev/null)" == "$4" ]]
}
check "RFC 8032 test 1 (empty message)" vector \
    d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a "" \
    e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b ok
check "RFC 8032 test 2 (one byte)" vector \
    3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c 72 \
    92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00 ok
check "RFC 8032 test 3 (two bytes)" vector \
    fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025 af82 \
    6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a ok
check "a changed message fails" vector \
    3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c 73 \
    92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00 bad
# S + L: the same signature in a form CryptoKit refuses, and so must the script.
check "a signature with S above the group order fails" vector \
    d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a "" \
    e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155$(python3 -c '
s = int.from_bytes(bytes.fromhex("5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"), "little")
print((s + 2**252 + 27742317777372353535851937790883648493).to_bytes(32, "little").hex())') bad
check "the script's key is the in-app updater's" [ \
    "$(sed -n 's/^PUBLIC_KEY="\(.*\)"$/\1/p' "$SCRIPT")" = \
    "$(sed -n 's/.*publicKeyBase64 = "\(.*\)".*/\1/p' Sources/Openbar/Services/Update/UpdateSignature.swift)" ]

print "▸ Building fixture releases"
for v in 9.9.0 9.9.1 9.9.3 9.9.4 9.9.5 9.9.6 9.9.7 9.9.8; do release $v; done
release 9.9.2 corrupt

print "▸ Refusals before anything is downloaded"
install OPENBAR_FAKE_ARCH=x86_64
check "an Intel Mac is refused" [ "$install_status" -ne 0 ]
check "  with a message naming Apple silicon" said "needs a Mac with Apple silicon"
check "  before any request" [ ! -s "$srv/requests.log" ]
install OPENBAR_FAKE_MACOS=13.6.1
check "macOS 13 is refused" [ "$install_status" -ne 0 ]
check "  with a message naming macOS 14" said "needs macOS 14 Sonoma or later, and this Mac has macOS 13.6.1"
check "  before any request" [ ! -s "$srv/requests.log" ]
check "  and nothing is installed" [ "$(installed_version)" = none ]

print "▸ A first install"
api "[$(mac_release 9.9.0)]"
install
check "installs (status $install_status)" [ "$install_status" -eq 0 ]
check "  version 9.9.0" [ "$(installed_version)" = 9.9.0 ]
check "  says the signature was checked" said "Signature checked"
check "  no quarantine flag on the app" [ -z "$(xattr -r "$apps/Openbar.app" | grep quarantine || true)" ]
check "  the code signature holds" codesign --verify --deep --strict "$apps/Openbar.app"
check "  and the app opened" wait_report "launch 9.9.0 -"
check "  no temporary files, staging copies or mounts left" no_leftovers
print "     spctl: $(spctl --assess --type execute "$apps/Openbar.app" 2>&1 || true)"

print "▸ The same line again, over a running copy, with settings to keep"
defaults write "$TEST_ID" marker kept-408
mkdir -p "$rig/support" && print settings >"$rig/support/file"
api "[$(mac_release 9.9.1),$(mac_release 9.9.0)]"
install
check "updates (status $install_status)" [ "$install_status" -eq 0 ]
check "  the old copy was asked to quit, and quit" wait_report "quit 9.9.0"
check "  version 9.9.1 in the same place" [ "$(installed_version)" = 9.9.1 ]
check "  the new copy opened and read the old copy's settings" wait_report "launch 9.9.1 kept-408"
check "  settings untouched" [ "$(defaults read "$TEST_ID" marker)" = kept-408 ]
check "  no temporary files, staging copies or mounts left" no_leftovers

print "▸ A DMG that doesn't match its signature"
api "[$(mac_release 9.9.2)]"
install
check "is refused" [ "$install_status" -ne 0 ]
check "  with a message" said "doesn't match its signature, so nothing was installed"
check "  the installed copy stays" [ "$(installed_version)" = 9.9.1 ]
check "  and keeps running" running
check "  no temporary files, staging copies or mounts left" no_leftovers

print "▸ A .sig that isn't a signature"
print "not a signature" >"$srv/gh/wrr-studio/OpenBar/releases/download/v9.9.3/Openbar-9.9.3.dmg.sig.bad"
cp "$srv/gh/wrr-studio/OpenBar/releases/download/v9.9.3/Openbar-9.9.3.dmg.sig" "$rig/good.sig"
cp "$srv/gh/wrr-studio/OpenBar/releases/download/v9.9.3/Openbar-9.9.3.dmg.sig.bad" \
    "$srv/gh/wrr-studio/OpenBar/releases/download/v9.9.3/Openbar-9.9.3.dmg.sig"
api "[$(mac_release 9.9.3)]"
install
check "is refused" [ "$install_status" -ne 0 ]
check "  with a message" said "isn't a valid signature, so nothing was installed"
check "  the installed copy stays" [ "$(installed_version)" = 9.9.1 ]
cp "$rig/good.sig" "$srv/gh/wrr-studio/OpenBar/releases/download/v9.9.3/Openbar-9.9.3.dmg.sig"
install OPENBAR_PUBLIC_KEY=hPt7FvEZxr1a3NEPutYc8pqndrXEoiIypPNrF6rDJWk=
check "a signature by another key (here the real one) is refused" [ "$install_status" -ne 0 ]
check "  the installed copy stays" [ "$(installed_version)" = 9.9.1 ]

print "▸ GitHub's API refuses (rate limit)"
touch "$srv/api-refused"
print v9.9.3 >"$srv/latest"
install
check "the release GitHub marks as latest is used (status $install_status)" [ "$install_status" -eq 0 ]
check "  version 9.9.3" [ "$(installed_version)" = 9.9.3 ]
print windows-v1.10.0 >"$srv/latest"
cat >"$srv/gh/wrr-studio/OpenBar/releases.atom" <<'ATOM'
<feed><entry><link rel="alternate" type="text/html" href="https://github.com/wrr-studio/OpenBar/releases/tag/windows-v1.10.0"/></entry>
<entry><link rel="alternate" type="text/html" href="https://github.com/wrr-studio/OpenBar/releases/tag/linux-v1.8.0"/></entry>
<entry><link rel="alternate" type="text/html" href="https://github.com/wrr-studio/OpenBar/releases/tag/v9.9.4"/></entry>
<entry><link rel="alternate" type="text/html" href="https://github.com/wrr-studio/OpenBar/releases/tag/v9.9.3"/></entry></feed>
ATOM
install
check "when latest is Windows', the newest v-tag in the feed (status $install_status)" [ "$install_status" -eq 0 ]
check "  version 9.9.4" [ "$(installed_version)" = 9.9.4 ]
print '<feed></feed>' >"$srv/gh/wrr-studio/OpenBar/releases.atom"
install
check "no Mac release anywhere is a clear failure" [ "$install_status" -ne 0 ]
check "  with a message" said "find the newest Openbar release"
check "  the installed copy stays" [ "$(installed_version)" = 9.9.4 ]
rm "$srv/api-refused" "$srv/latest"

print "▸ Picking from GitHub's list"
api "[{\"tag_name\":\"v99.0.0\",\"draft\":true,\"prerelease\":false,\"assets\":[{\"name\":\"Openbar-99.0.0.dmg\"},{\"name\":\"Openbar-99.0.0.dmg.sig\"}]},
{\"tag_name\":\"v98.0.0\",\"draft\":false,\"prerelease\":true,\"assets\":[{\"name\":\"Openbar-98.0.0.dmg\"},{\"name\":\"Openbar-98.0.0.dmg.sig\"}]},
{\"tag_name\":\"v9.9.10-beta.1\",\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\"Openbar-9.9.10-beta.1.dmg\"},{\"name\":\"Openbar-9.9.10-beta.1.dmg.sig\"}]},
{\"tag_name\":\"windows-v100.0.0\",\"draft\":false,\"prerelease\":false,\"assets\":[]},
{\"tag_name\":\"linux-v100.0.0\",\"draft\":false,\"prerelease\":false,\"assets\":[]},
{\"tag_name\":\"v9.9.11\",\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\"Openbar-9.9.11.dmg\"}]},
$(mac_release 9.9.5),$(mac_release 9.9.6),$(mac_release 9.9.4)]"
install OPENBAR_NO_OPEN=1
check "skips drafts, pre-releases, betas, Windows, Linux and a DMG without .sig (status $install_status)" \
    [ "$install_status" -eq 0 ]
check "  and takes the newest of the rest, 9.9.6" [ "$(installed_version)" = 9.9.6 ]
check "  without opening it (OPENBAR_NO_OPEN)" [ -z "$(fixture_pids)" ]

print "▸ An Openbar that won't quit"
open "$apps/Openbar.app"
wait_report "launch 9.9.6 kept-408" || true
defaults write "$TEST_ID" refuseQuit -bool true
api "[$(mac_release 9.9.7)]"
install
check "stops with a clear message (status $install_status)" [ "$install_status" -ne 0 ]
check "  saying how to quit it" said "Openbar is still open. Quit it from its menu bar icon"
check "  it asked first" wait_report "refused 9.9.6"
check "  the running copy wasn't killed" running
check "  the installed copy stays" [ "$(installed_version)" = 9.9.6 ]
check "  no temporary files, staging copies or mounts left" no_leftovers
defaults delete "$TEST_ID" refuseQuit
for pid in ${=$(fixture_pids)}; do kill "$pid" 2>/dev/null || true; done

print "▸ An install folder this account can't write to"
api "[$(mac_release 9.9.7)]"
chmod a-w "$apps"
install OPENBAR_NO_OPEN=1
check "explains why it asks for a password" said "Your account can't write to $apps, so macOS asks for your password"
if [[ $install_status -eq 0 ]]; then
    # Where sudo needs no password (CI runners), it installs and hands the app back.
    check "  installs it" [ "$(installed_version)" = 9.9.7 ]
    check "  installs with sudo and the app belongs to this account" [ "$(stat -f %u "$apps/Openbar.app")" = "$(id -u)" ]
else
    check "  without a terminal to ask in it stops and says why" said "this shell has no terminal to ask in"
    check "  and leaves the old copy" [ "$(installed_version)" = 9.9.6 ]
fi
chmod u+w "$apps"

print "▸ A download cut off half way runs nothing"
size=$(wc -c <"$SCRIPT")
for cut in $((size / 3)) $((size / 2)) $((size - 12)); do
    : >"$srv/requests.log"
    head -c "$cut" "$SCRIPT" | env OPENBAR_INSTALL_DIR="$apps" OPENBAR_GITHUB="http://127.0.0.1:$PORT/gh" \
        OPENBAR_API="http://127.0.0.1:$PORT/api" TMPDIR="$rig/tmp/" sh >/dev/null 2>&1 || true
    check "cut at $cut of $size bytes: no request, no files" [ ! -s "$srv/requests.log" -a -z "$(ls -A "$rig/tmp")" ]
done

print "▸ The same under dash"
api "[$(mac_release 9.9.7)]"
OPENBAR_TEST_SHELL=/bin/dash install OPENBAR_NO_OPEN=1
check "dash installs (status $install_status)" [ "$install_status" -eq 0 -a "$(installed_version)" = 9.9.7 ]

print "▸ An installed copy newer than the newest release"
api "[$(mac_release 9.9.4)]"
install OPENBAR_NO_OPEN=1
check "is left alone (status $install_status)" [ "$install_status" -eq 0 -a "$(installed_version)" = 9.9.7 ]
check "  and says so" said "is newer than the newest release"
check "  before downloading anything" [ -z "$(grep download "$srv/requests.log" || true)" ]

print "▸ A ~/.curlrc that adds output doesn't reach the script"
mkdir -p "$rig/curlhome" && print -- '--write-out "%{http_code}\\n"' >"$rig/curlhome/.curlrc"
api "[$(mac_release 9.9.8)]"
install OPENBAR_NO_OPEN=1 CURL_HOME="$rig/curlhome"
check "installs (status $install_status)" [ "$install_status" -eq 0 -a "$(installed_version)" = 9.9.8 ]

if (( REAL )); then
    print "▸ The real newest release from GitHub, into a temporary folder"
    real=$rig/real && mkdir -p "$real"
    real_status=0
    curl -fsSL "file://${SCRIPT// /%20}" | env OPENBAR_INSTALL_DIR="$real" OPENBAR_NO_OPEN=1 TMPDIR="$rig/tmp/" sh \
        >"$rig/out" 2>&1 || real_status=$?
    cat "$rig/out"
    check "installs (status $real_status)" [ "$real_status" -eq 0 ]
    check "  signature checked with the updater's key" said "Signature checked"
    check "  Openbar.app is there" [ -d "$real/Openbar.app" ]
    check "  no quarantine flag" [ -z "$(xattr -r "$real/Openbar.app" | grep quarantine || true)" ]
    check "  the code signature holds" codesign --verify --deep --strict "$real/Openbar.app"
    print "     spctl: $(spctl --assess --type execute "$real/Openbar.app" 2>&1 || true)"
fi

print ""
print "$passes passed, $failures failed"
(( failures == 0 ))

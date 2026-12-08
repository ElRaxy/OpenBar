#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors
#
# Installs Openbar on a Mac, or updates the copy in /Applications:
#
#   curl -fsSL https://openbar.run/install.sh | sh
#
# Openbar isn't notarized yet, so a DMG downloaded in a browser carries the
# quarantine flag and macOS blocks the first launch until you choose Open
# Anyway. curl adds no such flag, so the app this script installs opens
# straight away, as it does after `brew install`.
#
# It checks for Apple silicon and macOS 14 or later, finds the newest Mac
# release on GitHub (tag v<version>; Windows and Linux have their own tags),
# downloads Openbar-<version>.dmg and its .sig, and checks the signature with
# the Ed25519 key the in-app updater uses (UpdateSignature.publicKeyBase64).
# Then it quits a running Openbar, copies the new app next to the old one and
# swaps them, and opens it. Settings live in ~/Library, outside the app, so
# they stay as they were.
#
# Every step uses tools that come with macOS. The signature is checked by a
# short JavaScript run by osascript, since the LibreSSL in macOS has no
# Ed25519. Everything sits in functions and main runs on the last line, so a
# download cut off half way runs nothing.
#
# openbar.run/install.sh is a copy of this file (public/install.sh in the
# openbar-site repo). Edit it here; the site checks that its copy matches.
#
# Tests only (Tests/InstallScriptTests.sh), never needed for a normal install:
#   OPENBAR_INSTALL_DIR   folder to install into instead of /Applications
#   OPENBAR_GITHUB        https://github.com stand-in (fixture server)
#   OPENBAR_API           https://api.github.com stand-in
#   OPENBAR_PUBLIC_KEY    base64 Ed25519 public key of the test signing key
#   OPENBAR_BUNDLE_ID     bundle id of the fixture app
#   OPENBAR_FAKE_ARCH     arm64 or x86_64 instead of this Mac's chip
#   OPENBAR_FAKE_MACOS    a macOS version instead of this Mac's
#   OPENBAR_QUIT_TIMEOUT  seconds to wait for Openbar to quit (default 30)
#   OPENBAR_NO_OPEN       1 leaves the installed app closed
set -eu

REPO="wrr-studio/OpenBar"
PUBLIC_KEY="hPt7FvEZxr1a3NEPutYc8pqndrXEoiIypPNrF6rDJWk="
BUNDLE_ID="com.openbar.app"
APP_NAME="Openbar.app"
MIN_MACOS=14

WORK=""
MOUNT=""
DEST=""
STAGE=""
BACKUP=""
SUDO=""
REOPEN=""

say() { printf '%s\n' "$*"; }
step() { printf '\342\234\223 %s\n' "$*"; }
fail() {
    printf '\342\234\227 %s\n' "$*" >&2
    exit 1
}

# Runs a command as root when the install folder needs it, as you otherwise.
as_owner() {
    if [ -n "$SUDO" ]; then
        /usr/bin/sudo "$@"
    else
        "$@"
    fi
}

# Runs on every exit. When the run stopped half way through the swap (an
# error or Ctrl-C), the old app goes back in place, and an Openbar this run
# quit opens again.
cleanup() {
    status=$?
    if [ -n "$BACKUP" ] && [ -e "$BACKUP" ] && [ ! -e "$DEST" ]; then
        as_owner /bin/mv "$BACKUP" "$DEST" 2>/dev/null || true
    fi
    if [ "$status" -ne 0 ] && [ -n "$REOPEN" ] && [ -d "$DEST" ] && [ "${OPENBAR_NO_OPEN:-}" != "1" ]; then
        /usr/bin/open "$DEST" </dev/null >/dev/null 2>&1 || true
    fi
    if [ -n "$MOUNT" ]; then
        /usr/bin/hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 \
            || /usr/bin/hdiutil detach "$MOUNT" -force -quiet >/dev/null 2>&1 \
            || true
    fi
    if [ -n "$STAGE" ] && [ -e "$STAGE" ]; then
        as_owner /bin/rm -rf "$STAGE" 2>/dev/null || true
    fi
    if [ -n "$WORK" ]; then
        /bin/rm -rf "$WORK" 2>/dev/null || true
    fi
}

check_mac() {
    [ "$(/usr/bin/uname -s)" = "Darwin" ] \
        || fail "This installs the Mac app. For Windows and Linux, see https://openbar.run/download"

    # hw.optional.arm64 is 1 on Apple silicon, also when this shell runs
    # under Rosetta; an Intel Mac has no such key.
    arch="${OPENBAR_FAKE_ARCH:-}"
    if [ -z "$arch" ]; then
        if [ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null || true)" = "1" ]; then
            arch="arm64"
        else
            arch="x86_64"
        fi
    fi
    [ "$arch" = "arm64" ] \
        || fail "Openbar needs a Mac with Apple silicon (M1 or later). This Mac has an Intel processor."

    macos="${OPENBAR_FAKE_MACOS:-$(/usr/bin/sw_vers -productVersion)}"
    major="${macos%%.*}"
    case "$major" in
        '' | *[!0-9]*) fail "Couldn't read the macOS version ($macos)." ;;
    esac
    [ "$major" -ge "$MIN_MACOS" ] \
        || fail "Openbar needs macOS $MIN_MACOS Sonoma or later, and this Mac has macOS $macos. Update it in System Settings > General > Software Update, then run this again."
    step "Apple silicon, macOS $macos"
}

# curl with the options every request here shares; each call says whether
# it follows redirects and shows progress. Plain http and file URLs
# only when a test points the script at its fixture server.
fetch() {
    if [ -n "${OPENBAR_GITHUB:-}${OPENBAR_API:-}" ]; then
        protocols="=https,http,file"
    else
        protocols="=https"
    fi
    # -q first: a ~/.curlrc can't add output or headers to what the script reads.
    # A connection that stalls for 30 seconds counts as failed.
    /usr/bin/curl -q --proto "$protocols" --proto-redir "$protocols" --fail --show-error \
        --connect-timeout 20 --speed-limit 1 --speed-time 30 --retry 2 "$@"
}

# The JavaScript osascript runs for the parts sh can't do: reading GitHub's
# JSON, the Ed25519 arithmetic (BigInt), and finding and quitting Openbar.
write_helper() {
    /bin/cat >"$WORK/helper.js" <<'OPENBAR_JS'
ObjC.import("Foundation");
ObjC.import("AppKit");

const P = 2n ** 255n - 19n;
const L = 2n ** 252n + 27742317777372353535851937790883648493n;
const mod = (a, m = P) => {
  const r = a % m;
  return r >= 0n ? r : r + m;
};
const pow = (b, e) => {
  let r = 1n;
  b = mod(b);
  while (e > 0n) {
    if (e & 1n) r = (r * b) % P;
    b = (b * b) % P;
    e >>= 1n;
  }
  return r;
};
const inv = (a) => pow(a, P - 2n);
const D = mod(-121665n * inv(121666n));
const D2 = mod(2n * D);
const SQRT_M1 = pow(2n, (P - 1n) / 4n);
const BASE = [
  15112221349535400772501151409588531511454012693041857206046113283949847762202n,
  46316835694926478169428394003475163141307993866256225615783033603165251855960n,
  1n,
];
BASE.push(mod(BASE[0] * BASE[1]));
const ZERO = [0n, 1n, 1n, 0n];

// Extended coordinates; the formula is complete on this curve, so it also doubles.
function add(p, q) {
  const a = mod((p[1] - p[0]) * (q[1] - q[0]));
  const b = mod((p[1] + p[0]) * (q[1] + q[0]));
  const c = mod(p[3] * D2 * q[3]);
  const d = mod(2n * p[2] * q[2]);
  const e = b - a;
  const f = d - c;
  const g = d + c;
  const h = b + a;
  return [mod(e * f), mod(g * h), mod(f * g), mod(e * h)];
}

function times(p, n) {
  let r = ZERO;
  while (n > 0n) {
    if (n & 1n) r = add(r, p);
    p = add(p, p);
    n >>= 1n;
  }
  return r;
}

function littleEndian(bytes) {
  let n = 0n;
  for (let i = bytes.length - 1; i >= 0; i--) n = (n << 8n) | BigInt(bytes[i]);
  return n;
}

function encode(p) {
  const zi = inv(p[2]);
  const x = mod(p[0] * zi);
  let y = mod(p[1] * zi);
  const out = [];
  for (let i = 0; i < 32; i++) {
    out.push(Number(y & 255n));
    y >>= 8n;
  }
  if (x & 1n) out[31] |= 0x80;
  return out;
}

// RFC 8032 5.1.3; null for bytes that aren't a point on the curve.
function decode(bytes) {
  if (bytes.length !== 32) return null;
  const b = bytes.slice();
  const sign = b[31] >> 7;
  b[31] &= 0x7f;
  const y = littleEndian(b);
  if (y >= P) return null;
  const y2 = (y * y) % P;
  const u = mod(y2 - 1n);
  const v = mod(D * y2 + 1n);
  const v3 = (((v * v) % P) * v) % P;
  const v7 = (((v3 * v3) % P) * v) % P;
  let x = mod(u * v3 * pow(u * v7, (P - 5n) / 8n));
  const vx2 = mod(v * x * x);
  if (vx2 !== u) {
    if (vx2 !== mod(-u)) return null;
    x = (x * SQRT_M1) % P;
  }
  if (x === 0n && sign === 1) return null;
  if (Number(x & 1n) !== sign) x = P - x;
  return [x, y, 1n, (x * y) % P];
}

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function fromBase64(text) {
  const s = text.trim();
  if (s.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(s)) return null;
  const out = [];
  let bits = 0;
  let value = 0;
  for (const c of s.replace(/=+$/, "")) {
    value = ((value << 6) | B64.indexOf(c)) & 0xffffff;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push((value >> bits) & 0xff);
    }
  }
  return out;
}

function toBase64(bytes) {
  let s = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const n = (bytes[i] << 16) | ((bytes[i + 1] || 0) << 8) | (bytes[i + 2] || 0);
    s += B64[(n >> 18) & 63] + B64[(n >> 12) & 63];
    s += i + 1 < bytes.length ? B64[(n >> 6) & 63] : "=";
    s += i + 2 < bytes.length ? B64[n & 63] : "=";
  }
  return s;
}

function readText(path) {
  const s = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null);
  if (s.isNil()) throw new Error("can't read " + path);
  return s.js;
}

// The signature and key as bytes, or an exception naming what's wrong.
function parts(sigPath, keyBase64) {
  const sig = fromBase64(readText(sigPath));
  if (!sig || sig.length !== 64) throw new Error("the .sig file is not an Ed25519 signature");
  const key = fromBase64(keyBase64);
  if (!key || key.length !== 32 || !decode(key)) throw new Error("the public key is not an Ed25519 key");
  return { sig, key };
}

// Ed25519 hashes R || A || message with SHA-512. sh hashes the DMG with the
// system's openssl, starting from the 64 bytes this writes.
function prefix(sigPath, keyBase64, outPath) {
  const { sig, key } = parts(sigPath, keyBase64);
  const data = $.NSData.alloc.initWithBase64EncodedStringOptions(toBase64(sig.slice(0, 32).concat(key)), 0);
  if (!data.writeToFileAtomically(outPath, true)) throw new Error("can't write " + outPath);
  return "ok";
}

// The check BoringSSL's ED25519_verify (CryptoKit's) makes: S below the group
// order, A a valid point, and [S]B - [k]A encoding to exactly R.
function verify(sigPath, keyBase64, hashHex) {
  const { sig, key } = parts(sigPath, keyBase64);
  if (!/^[0-9a-f]{128}$/.test(hashHex)) throw new Error("bad SHA-512");
  const s = littleEndian(sig.slice(32));
  if (s >= L) return "bad";
  const a = decode(key);
  const hash = [];
  for (let i = 0; i < 128; i += 2) hash.push(parseInt(hashHex.slice(i, i + 2), 16));
  const k = mod(littleEndian(hash), L);
  const minusA = [mod(-a[0]), a[1], a[2], mod(-a[3])];
  const r = encode(add(times(BASE, s), times(minusA, k)));
  const expected = sig.slice(0, 32);
  return r.every((byte, i) => byte === expected[i]) ? "ok" : "bad";
}

function newer(a, b) {
  const x = a.split(".").map(Number);
  const y = b.split(".").map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0);
  }
  return false;
}

// The newest Mac release in GitHub's list: tag v<version>, not a draft or a
// pre-release, with the DMG and its signature attached.
function release(jsonPath) {
  const list = JSON.parse(readText(jsonPath));
  if (!Array.isArray(list)) return "";
  let best = "";
  for (const r of list) {
    if (!r || r.draft || r.prerelease) continue;
    const m = /^v(\d+(?:\.\d+)+)$/.exec(r.tag_name || "");
    if (!m) continue;
    const names = (r.assets || []).map((a) => a && a.name);
    if (!names.includes(`Openbar-${m[1]}.dmg`) || !names.includes(`Openbar-${m[1]}.dmg.sig`)) continue;
    if (!best || newer(m[1], best)) best = m[1];
  }
  return best;
}

const canonical = (path) => $(path).stringByResolvingSymlinksInPath.stringByStandardizingPath.js;

// PIDs of the running app, and with a path only the copy at that path.
function running(bundleId, path) {
  const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(bundleId);
  const want = path ? canonical(path) : "";
  const pids = [];
  for (let i = 0; i < apps.count; i++) {
    const app = apps.objectAtIndex(i);
    if (app.isTerminated) continue;
    if (want && (app.bundleURL.isNil() || canonical(app.bundleURL.path.js) !== want)) continue;
    pids.push(app.processIdentifier);
  }
  return pids.join(" ");
}

// Asks each to quit, as Quit in its menu does: it gets to clean up first.
function quit(pids) {
  for (const pid of pids) {
    const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier(Number(pid));
    if (!app.isNil()) app.terminate;
  }
  return "ok";
}

function run(argv) {
  const [command, ...rest] = argv;
  switch (command) {
    case "release":
      return release(rest[0]);
    case "prefix":
      return prefix(rest[0], rest[1], rest[2]);
    case "verify":
      return verify(rest[0], rest[1], rest[2]);
    case "running":
      return running(rest[0], rest[1] || "");
    case "quit":
      return quit(rest);
    case "newer":
      return newer(rest[0].split("-")[0], rest[1].split("-")[0]) ? "yes" : "no";
    default:
      throw new Error("unknown command " + command);
  }
}
OPENBAR_JS
}

helper() {
    /usr/bin/osascript -l JavaScript "$WORK/helper.js" "$@" </dev/null
}

is_mac_version() {
    case "$1" in
        '' | .* | *. | *..* | *[!0-9.]*) return 1 ;;
        *.*) return 0 ;;
        *) return 1 ;;
    esac
}

# The newest Mac release. GitHub's API first; when it refuses (60 requests an
# hour per address without a token), the release GitHub marks as latest, and
# when that one is Windows' or Linux's, the newest v<version> in the feed.
latest_version() {
    api="${OPENBAR_API:-https://api.github.com}/repos/$REPO/releases?per_page=30"
    if fetch --silent --location -H "Accept: application/vnd.github+json" -o "$WORK/releases.json" "$api" 2>/dev/null; then
        found="$(helper release "$WORK/releases.json" 2>/dev/null || true)"
        if is_mac_version "$found"; then
            printf '%s\n' "$found"
            return 0
        fi
    fi
    site="${OPENBAR_GITHUB:-https://github.com}/$REPO/releases"
    target="$(fetch --silent -o /dev/null -w '%{redirect_url}' "$site/latest" 2>/dev/null || true)"
    tag="${target##*/}"
    case "$tag" in
        v*)
            if is_mac_version "${tag#v}"; then
                printf '%s\n' "${tag#v}"
                return 0
            fi
            ;;
    esac
    if fetch --silent --location -o "$WORK/releases.atom" "$site.atom" 2>/dev/null; then
        tag="$(/usr/bin/sed -n 's|.*/releases/tag/v\([0-9][0-9.]*\)".*|\1|p' "$WORK/releases.atom" \
            | while read -r found; do
                if is_mac_version "$found"; then
                    printf '%s\n' "$found"
                    break
                fi
            done)"
        if [ -n "$tag" ]; then
            printf '%s\n' "$tag"
            return 0
        fi
    fi
    return 1
}

download() {
    version="$1"
    base="${OPENBAR_GITHUB:-https://github.com}/$REPO/releases/download/v$version"
    DMG="$WORK/Openbar-$version.dmg"
    say "Downloading Openbar $version..."
    if [ -t 2 ]; then
        progress="--progress-bar"
    else
        progress="--silent"
    fi
    fetch --silent --location --max-filesize 1024 -o "$DMG.sig" "$base/Openbar-$version.dmg.sig" \
        || fail "Couldn't download the signature of Openbar $version. Check your connection and run this again."
    fetch "$progress" --location --max-filesize 524288000 -o "$DMG" "$base/Openbar-$version.dmg" \
        || fail "Couldn't download Openbar-$version.dmg. Check your connection and run this again."
}

check_signature() {
    key="${OPENBAR_PUBLIC_KEY:-$PUBLIC_KEY}"
    helper prefix "$DMG.sig" "$key" "$WORK/prefix" >/dev/null 2>&1 \
        || fail "Openbar-$version.dmg.sig isn't a valid signature, so nothing was installed."
    hash="$(/bin/cat "$WORK/prefix" "$DMG" | /usr/bin/openssl dgst -sha512 -binary | /usr/bin/od -An -v -tx1 | /usr/bin/tr -d ' \n')"
    [ "$(helper verify "$DMG.sig" "$key" "$hash" 2>/dev/null || true)" = "ok" ] \
        || fail "Openbar-$version.dmg doesn't match its signature, so nothing was installed. It may have been changed on the way; try again later."
    step "Signature checked"
}

# Quits the Openbar this would replace: with the usual install, any copy that
# runs; with OPENBAR_INSTALL_DIR, only the one in that folder.
quit_running() {
    match=""
    [ -z "${OPENBAR_INSTALL_DIR:-}" ] || match="$DEST"
    pids="$(helper running "$BUNDLE" "$match")" || fail "Couldn't check whether Openbar is running."
    [ -n "$pids" ] || return 0
    say "Quitting Openbar..."
    # shellcheck disable=SC2086 # one argument per PID
    helper quit $pids >/dev/null 2>&1 || true
    waited=0
    limit="${OPENBAR_QUIT_TIMEOUT:-30}"
    while :; do
        alive=""
        for pid in $pids; do
            if /bin/kill -0 "$pid" 2>/dev/null; then alive="$pid"; fi
        done
        if [ -z "$alive" ]; then
            REOPEN=1
            return 0
        fi
        [ "$waited" -lt "$limit" ] \
            || fail "Openbar is still open. Quit it from its menu bar icon, then run this again."
        /bin/sleep 1
        waited=$((waited + 1))
    done
}

install_app() {
    # The old app's owner, not -w: macOS reports a bundle as unwritable for a
    # moment while it launches, though it can still be moved.
    if [ ! -w "$DIR" ] || { [ -e "$DEST" ] && [ "$(/usr/bin/stat -f %u "$DEST")" != "$(/usr/bin/id -u)" ]; }; then
        locked="$DIR"
        [ -w "$DIR" ] && locked="$DEST"
        say "Your account can't write to $locked, so macOS asks for your password to put Openbar there."
        SUDO=1
        if ! /usr/bin/sudo -n /usr/bin/true 2>/dev/null; then
            /usr/bin/true 2>/dev/null </dev/tty \
                || fail "That needs a password, and this shell has no terminal to ask in. Run the command in Terminal."
            # sudo asks on the terminal: under curl | sh the script itself is stdin.
            # shellcheck disable=SC2024
            /usr/bin/sudo -v </dev/tty || fail "Nothing was installed. Ask an administrator of this Mac to run this again."
        fi
    fi

    MOUNT="$WORK/mount"
    /bin/mkdir "$MOUNT"
    /usr/bin/hdiutil attach "$DMG" -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" -quiet </dev/null \
        || {
            MOUNT=""
            fail "Couldn't open Openbar-$version.dmg."
        }
    [ -d "$MOUNT/$APP_NAME" ] || fail "Openbar-$version.dmg has no $APP_NAME in it."
    plist="$MOUNT/$APP_NAME/Contents/Info.plist"
    shipped="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist" 2>/dev/null || true)"
    [ "$shipped" = "$version" ] || fail "Openbar-$version.dmg holds Openbar $shipped, not $version."
    id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist" 2>/dev/null || true)"
    [ "$id" = "$BUNDLE" ] || fail "Openbar-$version.dmg holds an app with another identity ($id)."

    # The copy goes next to the old app under a hidden name; the old one is
    # moved aside only once the copy is complete and checked, and comes back
    # if the swap fails.
    STAGE="$DIR/.$APP_NAME.install-new.$$"
    BACKUP="$DIR/.$APP_NAME.install-old.$$"
    as_owner /usr/bin/ditto "$MOUNT/$APP_NAME" "$STAGE" || fail "Couldn't copy Openbar into $DIR."
    # The DMG round trip adds Finder info that strict code signing checks reject.
    as_owner /usr/bin/xattr -cr "$STAGE" 2>/dev/null || true
    /usr/bin/codesign --verify --deep --strict "$STAGE" >/dev/null 2>&1 \
        || fail "The copied Openbar didn't pass its code signature check, so nothing was replaced."
    if [ -n "$SUDO" ]; then
        as_owner /usr/sbin/chown -R "$(/usr/bin/id -u)" "$STAGE" 2>/dev/null || true
    fi

    quit_running

    if [ -e "$DEST" ]; then
        as_owner /bin/mv "$DEST" "$BACKUP" || fail "Couldn't move the old Openbar aside; it's still in $DIR."
    fi
    # On a failure here, cleanup puts the old app back.
    as_owner /bin/mv "$STAGE" "$DEST" || fail "Couldn't put the new Openbar in $DIR; the old one is back in place."
    STAGE=""
    if [ -e "$BACKUP" ]; then
        as_owner /bin/rm -rf "$BACKUP" 2>/dev/null || say "The old copy is left at $BACKUP; you can delete it."
    fi
    BACKUP=""
    step "Openbar $version is in $DIR"
}

main() {
    [ "$(/usr/bin/id -u)" != "0" ] \
        || fail "Run this without sudo. It asks for your password itself if it needs to."
    check_mac

    DIR="${OPENBAR_INSTALL_DIR:-/Applications}"
    while [ "$DIR" != "/" ] && [ "${DIR%/}" != "$DIR" ]; do DIR="${DIR%/}"; done
    [ -d "$DIR" ] || fail "$DIR doesn't exist."
    DEST="$DIR/$APP_NAME"
    BUNDLE="${OPENBAR_BUNDLE_ID:-$BUNDLE_ID}"

    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/openbar-install.XXXXXX" 2>/dev/null)" \
        || fail "Couldn't make a temporary folder in ${TMPDIR:-/tmp}."
    write_helper

    version="$(latest_version)" \
        || fail "Couldn't find the newest Openbar release on GitHub. Check your connection, or get it from https://openbar.run/download"
    step "Newest release: Openbar $version"
    installed="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$DEST/Contents/Info.plist" 2>/dev/null || true)"
    if [ -n "$installed" ] && [ "$(helper newer "$installed" "$version" 2>/dev/null || true)" = "yes" ]; then
        say "Openbar $installed in $DIR is newer than the newest release, so it stays as it is."
        return 0
    fi

    download "$version"
    check_signature
    install_app

    if [ "${OPENBAR_NO_OPEN:-}" != "1" ]; then
        /usr/bin/open "$DEST" </dev/null || fail "Openbar is installed in $DIR but didn't open. Open it from there."
        say "Openbar is open: look for it in the menu bar."
    fi
}

main "$@"

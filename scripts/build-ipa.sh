#!/bin/sh
# Builds build/ipa/kotodute.ipa for sideloading with AltStore Classic.
#
# AltStore re-signs the app with the installing person's Apple ID, reading the entitlements
# (app group, inter-app audio) from this build's signature, so the build is signed normally.
set -eu
cd "$(dirname "$0")/.."

derived=build/ipa-DerivedData
out=build/ipa

# Runs a command with a spinner on stderr, and shows its output when it ends. Without a
# terminal (a pipe, CI, TERM=dumb) it just runs the command.
# Frames and timing: "compiling" from cli-kit (https://github.com/benjilx/cli-kit, MIT,
# (c) 2026 Ben Gordon).
with_spinner() {
    label=$1
    shift
    if [ ! -t 1 ] || [ ! -t 2 ] || [ -n "${CI:-}" ] || [ "${TERM:-dumb}" = dumb ]; then
        "$@"
        return
    fi

    log=$(mktemp "${TMPDIR:-/tmp}/build-ipa.XXXXXX")
    "$@" >"$log" 2>&1 &
    job=$!
    trap 'printf "\r\033[2K\033[?25h" >&2; kill "$job" 2>/dev/null || :; rm -f "$log"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    cyan=$(printf '\033[36m') reset=$(printf '\033[0m')
    if [ -n "${NO_COLOR:-}" ]; then cyan='' reset=''; fi
    started=$(date +%s)
    seconds=0
    set -- '▌  ▐' '▌  ▐' '▌  ▐' '▐  ▌' ' ▌▐ ' ' ▐▌ ' ' ▐▌ ' ' ▐▌ '
    printf '\033[?25l' >&2
    while kill -0 "$job" 2>/dev/null; do
        seconds=$(($(date +%s) - started))
        printf '\r\033[2K%s%s%s  %s  %d:%02d' \
            "$cyan" "$1" "$reset" "$label" $((seconds / 60)) $((seconds % 60)) >&2
        frame=$1
        shift
        set -- "$@" "$frame"
        sleep 0.1
    done

    status=0
    wait "$job" || status=$?
    trap - EXIT INT TERM
    printf '\r\033[2K\033[?25h' >&2
    cat "$log"
    rm -f "$log"
    if [ "$status" -eq 0 ]; then
        printf '✔ %s  %d:%02d\n' "$label" $((seconds / 60)) $((seconds % 60)) >&2
    else
        printf '✘ %s\n' "$label" >&2
    fi
    return "$status"
}

with_spinner 'Building kotodute' xcodebuild \
    -project LocalVoiceKeyboard.xcodeproj \
    -scheme LocalVoiceKeyboard \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived" \
    -allowProvisioningUpdates \
    -quiet \
    build

rm -rf "$out"
mkdir -p "$out/Payload"
cp -R "$derived/Build/Products/Release-iphoneos/LocalVoiceKeyboard.app" "$out/Payload/"
(cd "$out" && zip -qry kotodute.ipa Payload && rm -rf Payload)
echo "$out/kotodute.ipa"

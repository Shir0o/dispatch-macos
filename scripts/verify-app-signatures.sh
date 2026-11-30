#!/usr/bin/env bash
#
# Verify that an assembled Dispatch.app satisfies the library-validation rule
# dyld enforces at launch: every non-platform Mach-O the app loads must be
# signed by the same Team ID as the main executable.
#
# `codesign --verify --deep --strict` validates each signature in isolation and
# therefore passes for a Developer-ID app that embeds an ad-hoc Sparkle. dyld
# does not: with the hardened runtime enabled it aborts with
# "mapping process and mapped file (non-platform) have different Team IDs".
#
# Usage: scripts/verify-app-signatures.sh [path/to/Dispatch.app]
#
set -euo pipefail

APP="${1:-build/Dispatch.app}"

if [ ! -d "${APP}" ]; then
    echo "error: ${APP} not found" >&2
    exit 1
fi

team_of() {
    local info team="" key value
    info="$(codesign -dv "$1" 2>&1)" || true
    while IFS='=' read -r key value; do
        if [ "${key}" = "TeamIdentifier" ]; then
            team="${value}"
            break
        fi
    done <<< "${info}"
    if [ "${team}" = "not set" ]; then
        team=""
    fi
    printf '%s' "${team}"
}

has_runtime() {
    local info line
    info="$(codesign -dv "$1" 2>&1)" || true
    while IFS= read -r line; do
        case "${line}" in
            *"flags=0x"*"runtime"*) return 0 ;;
        esac
    done <<< "${info}"
    return 1
}

APP_TEAM="$(team_of "${APP}")"
APP_HAS_RUNTIME=0
if has_runtime "${APP}"; then
    APP_HAS_RUNTIME=1
fi

echo "App Team ID: ${APP_TEAM:-<ad-hoc>}"

status=0
count=0

while IFS= read -r -d '' bin; do
    if ! file -b "${bin}" | grep -q 'Mach-O'; then
        continue
    fi

    count=$((count + 1))
    relative="${bin#"${APP}/"}"

    if [ "$(team_of "${bin}")" != "${APP_TEAM}" ]; then
        echo "error: ${relative} Team ID '$(team_of "${bin}" || true)' does not match app Team ID '${APP_TEAM:-<ad-hoc>}'" >&2
        status=1
        continue
    fi

    if [ "${APP_HAS_RUNTIME}" = "1" ] && ! has_runtime "${bin}"; then
        echo "error: ${relative} is missing the hardened runtime flag" >&2
        status=1
        continue
    fi

    echo "ok: ${relative}"
done < <(find "${APP}/Contents" -type f -perm +111 -print0)

if [ "${count}" -eq 0 ]; then
    echo "error: no Mach-O executables found under ${APP}/Contents" >&2
    exit 1
fi

if [ "${status}" -ne 0 ]; then
    echo "Signature verification failed: nested code would be rejected by dyld at launch." >&2
    exit 1
fi

echo "Signature verification passed: ${count} Mach-O executables share Team ID '${APP_TEAM:-<ad-hoc>}'."

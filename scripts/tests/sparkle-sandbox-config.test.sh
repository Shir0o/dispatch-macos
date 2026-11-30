#!/usr/bin/env bash
#
# Guards the Sparkle sandbox wiring: a sandboxed app can only install updates
# if the installer service is enabled and the app may look up its Mach
# services. Both settings are invisible at runtime until an update is attempted,
# so assert them here.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INFO="${ROOT}/Info.plist"
ENTITLEMENTS="${ROOT}/Dispatch.entitlements"

failures=0

pass() { echo "ok - $1"; }
fail() { echo "not ok - $1"; failures=$((failures + 1)); }

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

bundle_id="$(plist_value "${INFO}" CFBundleIdentifier)"
if [ -z "${bundle_id}" ]; then
    echo "error: could not read CFBundleIdentifier from ${INFO}" >&2
    exit 1
fi

if [ "$(plist_value "${INFO}" SUEnableInstallerLauncherService)" = "true" ]; then
    pass "SUEnableInstallerLauncherService is enabled"
else
    fail "SUEnableInstallerLauncherService must be true for a sandboxed app"
fi

if [ "$(plist_value "${ENTITLEMENTS}" com.apple.security.app-sandbox)" = "true" ]; then
    pass "app sandbox entitlement is present"
else
    fail "com.apple.security.app-sandbox must be true"
fi

expected_services=("${bundle_id}-spks" "${bundle_id}-spki")
for index in 0 1; do
    actual="$(plist_value "${ENTITLEMENTS}" "com.apple.security.temporary-exception.mach-lookup.global-name:${index}")"
    if [ "${actual}" = "${expected_services[$index]}" ]; then
        pass "mach-lookup exception includes ${actual}"
    else
        fail "mach-lookup exception ${index} must be '${expected_services[$index]}' (got '${actual}')"
    fi
done

echo
if [ "${failures}" -ne 0 ]; then
    echo "${failures} Sparkle sandbox configuration check(s) failed."
    exit 1
fi

echo "Sparkle sandbox configuration is valid."

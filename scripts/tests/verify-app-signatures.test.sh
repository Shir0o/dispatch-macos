#!/usr/bin/env bash
#
# Regression tests for scripts/verify-app-signatures.sh.
#
# A fake `codesign` supplies Team ID and hardened-runtime values from a
# manifest, so the guard can be exercised without a Developer ID certificate.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY="${SCRIPT_DIR}/../verify-app-signatures.sh"

if [ ! -x "${VERIFY}" ]; then
    echo "error: ${VERIFY} is missing or not executable" >&2
    exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

APP="${TMP}/Dispatch.app"
mkdir -p \
    "${APP}/Contents/MacOS" \
    "${APP}/Contents/Frameworks/Sparkle.framework/Versions/B" \
    "${APP}/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS"

cp /usr/bin/true "${APP}/Contents/MacOS/Dispatch"
cp /usr/bin/true "${APP}/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle"
cp /usr/bin/true "${APP}/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer"

FAKE_BIN="${TMP}/bin"
mkdir -p "${FAKE_BIN}"
MANIFEST="${TMP}/manifest.tsv"

cat > "${FAKE_BIN}/codesign" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail

manifest="${CODESIGN_MANIFEST:?CODESIGN_MANIFEST must be set}"
for last; do :; done

team="$(awk -F '|' -v p="${last}" '$1 == p { print $2 }' "${manifest}")"
runtime="$(awk -F '|' -v p="${last}" '$1 == p { print $3 }' "${manifest}")"

flags="0x0"
if [ "${runtime}" = "runtime" ]; then
    flags="0x10000(runtime)"
fi

printf 'Executable=%s\n' "${last}"
printf 'CodeDirectory v=20500 size=100 flags=%s hashes=10+1 location=embedded\n' "${flags}"
printf 'TeamIdentifier=%s\n' "${team}"
FAKE
chmod +x "${FAKE_BIN}/codesign"

write_manifest() {
    local app_team="$1" app_runtime="$2" nested_team="$3" nested_runtime="$4"
    cat > "${MANIFEST}" <<EOF
${APP}|${app_team}|${app_runtime}
${APP}/Contents/MacOS/Dispatch|${app_team}|${app_runtime}
${APP}/Contents/Frameworks/Sparkle.framework/Versions/B/Sparkle|${nested_team}|${nested_runtime}
${APP}/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc/Contents/MacOS/Installer|${nested_team}|${nested_runtime}
EOF
}

run_verify() {
    PATH="${FAKE_BIN}:${PATH}" CODESIGN_MANIFEST="${MANIFEST}" \
        "${VERIFY}" "${APP}"
}

passed=0
failed=0

expect() {
    local name="$1" expected="$2" output actual
    if output="$(run_verify 2>&1)"; then
        actual=0
    else
        actual=1
    fi

    if [ "${actual}" -eq "${expected}" ]; then
        echo "ok - ${name}"
        passed=$((passed + 1))
    else
        echo "not ok - ${name} (expected exit ${expected}, got ${actual})"
        echo "${output}" | sed 's/^/    /'
        failed=$((failed + 1))
    fi
}

write_manifest "4DP58Y67SQ" "runtime" "4DP58Y67SQ" "runtime"
expect "Developer ID app with matching nested signatures" 0

write_manifest "4DP58Y67SQ" "runtime" "not set" "runtime"
expect "Developer ID app with ad-hoc nested code is rejected" 1

write_manifest "not set" "runtime" "not set" "runtime"
expect "ad-hoc app with ad-hoc nested code passes" 0

write_manifest "4DP58Y67SQ" "runtime" "4DP58Y67SQ" "none"
expect "nested code missing the hardened runtime is rejected" 1

echo
if [ "${failed}" -ne 0 ]; then
    echo "${failed} failed, ${passed} passed"
    exit 1
fi

echo "${passed} passed"

#!/usr/bin/env bash
# Developer ID sign and notarize the macOS CLI binary.
#
#   sign_macos.sh <binary> <identity>
#
# Notarizes when ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID are set; without them
# the binary is only signed. A bare Mach-O cannot be stapled, so Gatekeeper
# fetches the notarization ticket online on first run.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <binary> <identity>" >&2; exit 2; }
binary=$1
identity=$2

codesign --force --sign "$identity" --identifier app.playbridge.cli \
  --options runtime --timestamp "$binary"
codesign --verify --strict --verbose=2 "$binary"
# Catch a hardened-runtime launch failure before packaging, when the host can run it.
if arch -"$(lipo -archs "$binary")" /usr/bin/true 2>/dev/null; then
  "$binary" --version
fi

if [ -z "${ASC_KEY_PATH:-}" ]; then
  echo "ASC_KEY_PATH is not set; signed without notarization."
  exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ditto -c -k "$binary" "$work/notarize.zip"
auth=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
xcrun notarytool submit "$work/notarize.zip" "${auth[@]}" \
  --output-format json > "$work/notary.json"
submission=$(plutil -extract id raw "$work/notary.json")
echo "Notary submission: $submission"

# Polling Apple's notary service can drop a single request; retry the wait
# instead of failing the job and re-uploading.
status=""
for attempt in 1 2 3 4 5; do
  xcrun notarytool wait "$submission" "${auth[@]}" --timeout 15m || true
  if xcrun notarytool info "$submission" "${auth[@]}" \
      --output-format json > "$work/notary.json"; then
    status=$(plutil -extract status raw "$work/notary.json")
    [ "$status" != "In Progress" ] && break
  fi
  echo "::warning::Notarization not finished (attempt $attempt, status '${status:-unknown}'); retrying"
  sleep 30
done
if [ "$status" != Accepted ]; then
  echo "::error::Notarization status: ${status:-unknown}"
  xcrun notarytool log "$submission" "${auth[@]}" || true
  exit 1
fi
codesign --verify --strict --check-notarization -R="notarized" --verbose=2 "$binary"

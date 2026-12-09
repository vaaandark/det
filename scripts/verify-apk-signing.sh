#!/usr/bin/env bash
set -euo pipefail

APK_PATH="${1:-app/build/app/outputs/flutter-apk/app-release.apk}"
EXPECTED_SHA256="0ec5203ec812adb028749e79c6e391843120aac671d3870fdc23146705a26101"
EXPECTED_PACKAGE="top.vaaandark.det"

if [ ! -f "$APK_PATH" ]; then
  echo "error: APK not found at $APK_PATH" >&2
  exit 1
fi

APKSIGNER=""
for dir in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$HOME/Android/Sdk" "/usr/local/lib/android/sdk" "/usr/lib/android-sdk"; do
  if [ -n "$dir" ] && [ -d "$dir/build-tools" ]; then
    candidate=$(find "$dir/build-tools" -maxdepth 2 -name apksigner \( -type f -o -type l \) 2>/dev/null | sort -V | tail -n 1 || true)
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      APKSIGNER="$candidate"
      break
    fi
  fi
done

if [ -z "$APKSIGNER" ]; then
  if command -v apksigner >/dev/null 2>&1; then
    APKSIGNER="$(command -v apksigner)"
  else
    echo "error: apksigner not found in Android SDK build-tools" >&2
    exit 1
  fi
fi

CERT_OUT=$("$APKSIGNER" verify --print-certs "$APK_PATH" 2>&1)
ACTUAL_SHA256=$(printf '%s\n' "$CERT_OUT" | grep -i 'SHA-256' | tr -d ':' | grep -oE '[0-9a-fA-F]{64}' | tr '[:upper:]' '[:lower:]' | awk 'NR==1' || true)

if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
  echo "error: APK signing certificate mismatch!" >&2
  echo "  expected SHA-256: $EXPECTED_SHA256" >&2
  echo "  actual   SHA-256: ${ACTUAL_SHA256:-<none>}" >&2
  echo "  apksigner: $APKSIGNER" >&2
  echo "  raw output:" >&2
  printf '%s\n' "$CERT_OUT" >&2
  echo "Refusing to accept an APK that would break in-place upgrades and wipe user data." >&2
  exit 1
fi

AAPT2="$(dirname "$APKSIGNER")/aapt2"
if [ -x "$AAPT2" ]; then
  ALL_BADGING=$("$AAPT2" dump badging "$APK_PATH")
  BADGING="${ALL_BADGING%%$'\n'*}"
  if ! printf '%s\n' "$BADGING" | grep -q "name='$EXPECTED_PACKAGE'"; then
    echo "error: unexpected package metadata: $BADGING" >&2
    exit 1
  fi
  echo "verify-apk-signing: ok ($BADGING)"
else
  echo "verify-apk-signing: ok (sha256=$ACTUAL_SHA256)"
fi

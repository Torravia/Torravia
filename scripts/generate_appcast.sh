#!/usr/bin/env bash
set -euo pipefail

# Generates and signs Sparkle's appcast.xml for a GitHub Release directory
# containing notarized update archives (for example, Torravia.dmg and an
# optional Torravia.md or Torravia.html release-notes file).
#
# Usage:
#   ./scripts/generate_appcast.sh <archives-dir> <release-tag>
#
# Example:
#   ./scripts/generate_appcast.sh ./dist v1.0.16
#
# Environment overrides:
#   GITHUB_REPO          Default: Torravia/Torravia
#   SPARKLE_KEY_ACCOUNT  Keychain account for EdDSA signing (default: torravia)
#   SPARKLE_ED_KEY_FILE  Optional EdDSA private key path or '-' for stdin (CI)
#   SPARKLE_BIN_DIR      Directory containing Sparkle's generate_appcast binary

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <archives-dir> <release-tag>" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARCHIVES_DIR="$1"
RELEASE_TAG="$2"
GITHUB_REPO="${GITHUB_REPO:-Torravia/Torravia}"
SPARKLE_KEY_ACCOUNT="${SPARKLE_KEY_ACCOUNT:-torravia}"

if [[ ! -d "$ARCHIVES_DIR" ]]; then
  echo "Archives directory not found: $ARCHIVES_DIR" >&2
  exit 1
fi

find_generate_appcast() {
  if [[ -n "${SPARKLE_BIN_DIR:-}" && -x "$SPARKLE_BIN_DIR/generate_appcast" ]]; then
    printf '%s\n' "$SPARKLE_BIN_DIR/generate_appcast"
    return 0
  fi
  local candidate
  for candidate in \
    "$ROOT_DIR/.build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    "$HOME/Library/Developer/Xcode/DerivedData"/Torravia-*/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast
  do
    if [[ -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

GENERATE_APPCAST="$(find_generate_appcast || true)"
if [[ -z "$GENERATE_APPCAST" ]]; then
  xcodebuild -resolvePackageDependencies \
    -project "$ROOT_DIR/Torravia.xcodeproj" \
    -scheme Torravia \
    -derivedDataPath "$ROOT_DIR/.build/DerivedData" >/dev/null
  GENERATE_APPCAST="$(find_generate_appcast || true)"
fi

if [[ -z "$GENERATE_APPCAST" || ! -x "$GENERATE_APPCAST" ]]; then
  echo "Could not locate Sparkle's generate_appcast tool." >&2
  exit 1
fi

RELEASE_URL="https://github.com/${GITHUB_REPO}/releases/tag/${RELEASE_TAG}"
DOWNLOAD_PREFIX="https://github.com/${GITHUB_REPO}/releases/download/${RELEASE_TAG}/"

ARGS=(
  --download-url-prefix "$DOWNLOAD_PREFIX"
  --link "$RELEASE_URL"
  --full-release-notes-url "$RELEASE_URL"
  --embed-release-notes
)

if [[ -n "${SPARKLE_ED_KEY_FILE:-}" ]]; then
  ARGS+=(--ed-key-file "$SPARKLE_ED_KEY_FILE")
else
  ARGS+=(--account "$SPARKLE_KEY_ACCOUNT")
fi

"$GENERATE_APPCAST" "${ARGS[@]}" "$ARCHIVES_DIR"
echo "Generated signed appcast: $ARCHIVES_DIR/appcast.xml"

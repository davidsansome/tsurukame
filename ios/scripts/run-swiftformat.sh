#!/usr/bin/env bash
set -euo pipefail

SWIFTFORMAT_VERSION="0.52.11"
SWIFTFORMAT_ZIP_SHA256="4ad43f275f857165bbe0ba982473c22995ba1ebb69cc84b2632b6e59facc0099"
SWIFTFORMAT_URL="https://github.com/nicklockwood/SwiftFormat/releases/download/${SWIFTFORMAT_VERSION}/swiftformat.zip"

CACHE_BASE="${XDG_CACHE_HOME:-${HOME:+$HOME/.cache}}"
if [ -z "$CACHE_BASE" ]; then
  echo "error: HOME or XDG_CACHE_HOME must be set to cache SwiftFormat" >&2
  exit 1
fi

CACHE_DIR="${CACHE_BASE}/tsurukame/swiftformat/${SWIFTFORMAT_VERSION}"
BIN="${CACHE_DIR}/swiftformat"

if [ ! -x "$BIN" ]; then
  mkdir -p "$CACHE_DIR"
  TMP_DIR="$(mktemp -d "${CACHE_DIR}/.tmp.XXXXXX")"
  trap 'rm -rf "$TMP_DIR"' EXIT

  echo "Downloading precompiled SwiftFormat ${SWIFTFORMAT_VERSION}..." >&2
  curl -fsSL --retry 3 --retry-delay 1 "$SWIFTFORMAT_URL" -o "${TMP_DIR}/swiftformat.zip"

  ACTUAL_SHA256="$(shasum -a 256 "${TMP_DIR}/swiftformat.zip" | awk '{print $1}')"
  if [ "$ACTUAL_SHA256" != "$SWIFTFORMAT_ZIP_SHA256" ]; then
    echo "error: SwiftFormat ${SWIFTFORMAT_VERSION} checksum mismatch (expected ${SWIFTFORMAT_ZIP_SHA256}, got ${ACTUAL_SHA256})" >&2
    exit 1
  fi

  unzip -q "${TMP_DIR}/swiftformat.zip" swiftformat -d "$TMP_DIR"
  chmod +x "${TMP_DIR}/swiftformat"

  ACTUAL_VERSION="$("${TMP_DIR}/swiftformat" --version)"
  if [ "$ACTUAL_VERSION" != "$SWIFTFORMAT_VERSION" ]; then
    echo "error: extracted SwiftFormat version mismatch (expected ${SWIFTFORMAT_VERSION}, got ${ACTUAL_VERSION})" >&2
    exit 1
  fi

  mv -f "${TMP_DIR}/swiftformat" "$BIN"
  rm -rf "$TMP_DIR"
  trap - EXIT
fi

if [ $# -eq 0 ]; then
  IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
  exec "$BIN" "$IOS_DIR"
else
  exec "$BIN" "$@"
fi

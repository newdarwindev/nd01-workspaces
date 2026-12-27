#!/bin/bash
# User-level installation only. The owner launches the app after checking setup.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [[ "$#" -ne 0 || "$EUID" -eq 0 ]]; then
  echo 'Run as the signed-in user, without arguments.' >&2
  exit 64
fi
source_app="$PWD/build/ND01 Workspaces.app"
target="$HOME/Applications/ND01 Workspaces.app"
if [[ -e "$target" || -L "$target" ]]; then
  echo 'An app is already installed. Keep it in place until you have a verified backup.' >&2
  exit 1
fi
/usr/bin/codesign --verify --deep --strict "$source_app"
binary="$source_app/Contents/MacOS/ND01Workspaces"
"$binary" --preflight
"$binary" --prepare
mkdir -p "$HOME/Applications"
parent="$(mktemp -d "$HOME/Applications/.nd01-install.XXXXXXXX")"
trap 'rm -rf -- "$parent"' EXIT
stage="$parent/ND01 Workspaces.app"
/usr/bin/ditto "$source_app" "$stage"
/usr/bin/codesign --verify --strict --deep "$stage"
/bin/mv -n "$stage" "$target"
if [[ -e "$stage" ]]; then
  echo 'The destination changed. Inspect the existing app before continuing.' >&2
  exit 1
fi
/usr/bin/codesign --verify --strict --deep "$target"
"$target/Contents/MacOS/ND01Workspaces" --preflight
echo 'Installed. Open ND01 Workspaces from your Applications folder when ready.'

#!/bin/bash
# User-level installation only. The owner launches the app after checking setup.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
stage_only=0
if [[ "$#" -eq 1 && "$1" == "--stage-setup" ]]; then
  stage_only=1
  shift
fi
if [[ "$#" -ne 0 || "$EUID" -eq 0 ]]; then
  echo 'Run as the signed-in user. The only option is --stage-setup.' >&2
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
if [[ "$stage_only" == 1 ]]; then
  guided="$(/usr/bin/plutil -extract ND01GuidedSetup raw "$source_app/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$guided" != true ]]; then
    echo 'This is not the guided setup build.' >&2
    exit 1
  fi
else
  "$binary" --preflight
  "$binary" --prepare
fi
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
if [[ "$stage_only" == 1 ]]; then
  echo 'Staged. No settings were changed. Complete the guided steps before opening normally.'
  exit 0
fi
"$target/Contents/MacOS/ND01Workspaces" --preflight
echo 'Installed. Open ND01 Workspaces from your Applications folder when ready.'

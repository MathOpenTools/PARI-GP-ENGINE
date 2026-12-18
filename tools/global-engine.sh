#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Organization: MathOpenTools
# Copyright (c) 2026 Enrique Pérez Herrero
# Make a Quarto engine extension available to every document, in any
# folder, without copying it into each project.
#
# Quarto has no user-level extensions (by design: Quarto discussions
# #8469 and #8098), but it loads the engines it finds in
# <share>/extension-subtrees/<dir>/_extensions/ from anywhere: that is
# how its own Julia engine is found. This script keeps the extension
# in /usr/local/share/quarto-engines/<name>-engine and copies it there
# (a copy: Quarto skips symlinks in that folder). A Quarto upgrade
# replaces <share>, so an apt hook copies it back after every dpkg run
# (Debian and Ubuntu; elsewhere, run `restore` after upgrading Quarto).
#
# This relies on Quarto internals, not on a documented feature: if a
# Quarto release stops reading extension-subtrees, the engine is simply
# not found there. A project's own _extensions/ still takes part, so a
# project can keep pinning its version, and a project meant to be
# shared should still carry its own copy (quarto add).
#
# Usage (as root):
#   global-engine.sh install EXT_DIR...   e.g. _extensions/pari-gp
#   global-engine.sh remove NAME...       e.g. pari-gp
#   global-engine.sh status
#   global-engine.sh restore              copy them back (the apt hook)
set -euo pipefail

# overridable for tests only
STORE=${GLOBAL_ENGINE_STORE:-/usr/local/share/quarto-engines}
HOOK=${GLOBAL_ENGINE_HOOK:-/etc/apt/apt.conf.d/99quarto-global-engines}

die() {
  echo "global-engine: $*" >&2
  exit 1
}

subtrees() {
  local share
  share=$(quarto --paths 2>/dev/null | tail -n 1) ||
    die "quarto not found on PATH"
  [ -d "$share" ] || die "Quarto's share folder not found: $share"
  echo "$share/extension-subtrees"
}

copy_all() {
  local dest d n
  dest=$(subtrees)
  mkdir -p "$dest"
  for d in "${STORE:?}"/*-engine; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    rm -rf "${dest:?}/${n:?}"
    cp -r "$d" "$dest/$n"
  done
  return 0
}

write_hook() {
  # The hook runs the stored copy of this script. It must never make
  # dpkg fail, and an apt string cannot contain double quotes.
  cp "$0" "$STORE/global-engine.sh"
  chmod 755 "$STORE/global-engine.sh"
  {
    echo "// Quarto engines in any folder (global-engine.sh, MathOpenTools)"
    echo "DPkg::Post-Invoke { \"[ -x $STORE/global-engine.sh ] &&" \
      "$STORE/global-engine.sh restore >/dev/null 2>&1 || true\"; };"
  } >"$HOOK"
}

install_ext() {
  local src name
  src=${1%/}
  [ -f "$src/_extension.yml" ] || die "$src has no _extension.yml"
  grep -q 'engines:' "$src/_extension.yml" ||
    die "$src does not contribute an engine"
  name=$(basename "$src")
  rm -rf "${STORE:?}/${name:?}-engine"
  mkdir -p "$STORE/$name-engine/_extensions"
  cp -r "$src" "$STORE/$name-engine/_extensions/$name"
  echo "installed: $name ($STORE/$name-engine)"
}

remove_ext() {
  local dest=$1 n=$2
  rm -rf "${dest:?}/${n:?}-engine" "${STORE:?}/${n:?}-engine"
  echo "removed: $n"
}

[ "$(id -u)" -eq 0 ] || die "run as root (sudo $0 $*)"
cmd=${1:-}
shift || true
case "$cmd" in
install)
  [ $# -gt 0 ] || die "usage: $0 install EXT_DIR..."
  for e in "$@"; do install_ext "$e"; done
  copy_all
  write_hook
  echo "copied into $(subtrees); apt hook: $HOOK"
  ;;
remove)
  [ $# -gt 0 ] || die "usage: $0 remove NAME..."
  dest=$(subtrees)
  for n in "$@"; do remove_ext "$dest" "$n"; done
  if ! compgen -G "${STORE:?}/*-engine" >/dev/null; then
    rm -f "${HOOK:?}" "${STORE:?}/global-engine.sh"
    rmdir "$STORE" 2>/dev/null || true
  fi
  ;;
restore)
  copy_all
  ;;
status)
  dest=$(subtrees)
  for d in "${STORE:?}"/*-engine; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    if diff -rq "$d" "$dest/$n" >/dev/null 2>&1; then
      echo "$n: active"
    else
      echo "$n: stored, not active in Quarto (run restore)"
    fi
  done
  if [ -f "$HOOK" ]; then echo "apt hook: $HOOK"; fi
  ;;
*)
  die "usage: $0 install EXT_DIR... | remove NAME... | status | restore"
  ;;
esac

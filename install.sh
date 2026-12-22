#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Organization: MathOpenTools
# Copyright (c) 2026 Enrique Pérez Herrero
# Install PARI-GP-ENGINE into the current Quarto project, after checking
# that everything it needs is present.
#
#   ./install.sh            check the prerequisites, then install
#   ./install.sh --global   check, then install for every document in
#                           any folder (asks for the sudo password),
#                           and, if R is installed, for RStudio too
#   ./install.sh --rstudio  only the RStudio part of --global (below)
#   ./install.sh --check    only report what is present or missing
#   ./install.sh --no-check install without checking first
#
# Without cloning this repo:
#
#   quarto add MathOpenTools/PARI-GP-ENGINE  # into the current project
#   curl -fsSL "$RAW/install.sh" | bash -s -- --global   # any folder
#
# where RAW is the URL below.
set -uo pipefail

REPO="MathOpenTools/PARI-GP-ENGINE"
QUARTO_MIN="1.9.0"
RAW="https://raw.githubusercontent.com/$REPO/main"
# overridable for tests only (they run it under `unshare -r`)
SUDO=${GLOBAL_ENGINE_SUDO:-sudo}

ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }

# Compare dotted versions: version_ge 1.9.38 1.9.0
version_ge() {
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]
}

MISSING=0

check_quarto() {
  if ! command -v quarto >/dev/null 2>&1; then
    bad "quarto not found — install it from https://quarto.org/docs/download/"
    MISSING=$((MISSING+1)); return
  fi
  local v; v="$(quarto --version 2>/dev/null)"
  if version_ge "$v" "$QUARTO_MIN"; then
    ok "quarto $v (engine extensions need >= $QUARTO_MIN)"
  else
    bad "quarto $v is too old — engine extensions need >= $QUARTO_MIN"
    MISSING=$((MISSING+1))
  fi
}

check_gp() {
  local gp="${GP:-gp}"
  if ! command -v "$gp" >/dev/null 2>&1; then
    bad "$gp not found — install PARI/GP from https://pari.math.u-bordeaux.fr/download.html"
    echo "        Debian/Ubuntu : sudo apt install pari-gp"
    echo "        macOS         : brew install pari"
    echo "        Fedora        : sudo dnf install pari-gp"
    echo "        conda         : conda install -c conda-forge pari"
    echo
    echo "        If gp is installed somewhere else, put this in your"
    echo "        document:"
    echo "            pari-gp:"
    echo "              path: /path/to/gp"
    MISSING=$((MISSING+1)); return
  fi
  local v
  v="$("$gp" --version 2>&1 \
    | sed -n 's/.*Version \([0-9.]*\).*/\1/p' | head -1)"
  ok "$gp ${v:-(version unknown)} at $(command -v "$gp")"

  # A working gp must actually evaluate something.
  local answer
  answer="$(printf 'print(6*7)\nquit\n' | "$gp" -q -f 2>&1 \
    | tr -d '[:space:]')"
  if [ "$answer" = "42" ]; then
    ok "$gp evaluates expressions correctly"
  else
    bad "$gp did not evaluate 6*7 as expected (got: ${answer:-<nothing>})"
    MISSING=$((MISSING+1))
  fi
}

check_extension() {
  # `quarto add` puts it in _extensions/<owner>/pari-gp; a copy by
  # hand, in _extensions/pari-gp
  if compgen -G "_extensions/pari-gp/pari-gp.js" >/dev/null ||
     compgen -G "_extensions/*/pari-gp/pari-gp.js" >/dev/null; then
    ok "the pari-gp engine is installed in this project"
  else
    warn "the pari-gp engine is not installed in this project yet"
  fi
}

# Install for every document, in any folder: the extension from
# `quarto add`, copied into Quarto's share/extension-subtrees by
# tools/global-engine.sh (see that script for how and why), then a
# test render in an empty folder.
GTMP=""
cleanup() { if [ -n "$GTMP" ]; then rm -rf "${GTMP:?}"; fi; }
install_global() {
  local tmp ext here script out
  tmp=$(mktemp -d)
  GTMP=$tmp
  trap cleanup EXIT
  echo "Downloading $REPO ..."
  (cd "$tmp" && quarto add "$REPO" --no-prompt >/dev/null 2>&1) || {
    bad "quarto add failed"; exit 1; }
  ext=$(dirname "$(find "$tmp/_extensions" -name pari-gp.js | head -1)")
  [ -f "$ext/_extension.yml" ] || {
    bad "no pari-gp engine downloaded"; exit 1; }
  here=$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" 2>/dev/null && pwd)
  script="$here/tools/global-engine.sh"
  if [ ! -f "$script" ]; then
    script="$tmp/global-engine.sh"
    curl -fsSL "$RAW/tools/global-engine.sh" -o "$script" || {
      bad "could not download tools/global-engine.sh"; exit 1; }
  fi
  echo "Installing the engine for every folder (needs root) ..."
  $SUDO bash "$script" install "$ext" || { bad "install failed"; exit 1; }
  mkdir -p "$tmp/check"
  # shellcheck disable=SC2016  # the backticks are a literal code fence
  printf -- '---\nengine: pari-gp\n---\n\n```{gp}\n2^10\n```\n' \
    >"$tmp/check/check.qmd"
  if (cd "$tmp/check" && quarto render check.qmd --to html --quiet \
      >/dev/null 2>&1) && out=$(grep -c '1024' "$tmp/check/check.html") &&
     [ "$out" -gt 0 ]; then
    echo
    ok "installed: engine: pari-gp now works in any folder"
    echo "  (to undo: sudo /usr/local/share/quarto-engines/global-engine.sh" \
      "remove pari-gp)"
  else
    bad "installed, but a test document in an empty folder did not render"
    exit 1
  fi
}

# RStudio runs a chunk (Run, Run All) without Quarto, through knitr.
# The parigpaddin R package (tools/rstudio/parigpaddin) gives it a
# gp engine with one gp session, so state carries from chunk to chunk,
# and the "Insert PARI/GP chunk" addin; a hook in ~/.Rprofile registers
# the engine whenever knitr loads.
RPROFILE_BEGIN="# >>> parigpaddin (PARI-GP-ENGINE install.sh) >>>"
install_rstudio() {
  if ! command -v Rscript >/dev/null 2>&1; then
    warn "R is not installed: nothing to set up for RStudio"
    return 0
  fi
  local here pkg rtmp lib profile
  here=$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" 2>/dev/null && pwd)
  pkg="$here/tools/rstudio/parigpaddin"
  rtmp=$(mktemp -d)
  if [ ! -f "$pkg/DESCRIPTION" ]; then
    curl -fsSL "https://codeload.github.com/$REPO/tar.gz/main" |
      tar -xz -C "$rtmp" --strip-components=3 \
        "${REPO#*/}-main/tools/rstudio/parigpaddin" || {
      bad "could not download the RStudio package"
      rm -rf "${rtmp:?}"
      return 1
    }
    pkg="$rtmp/parigpaddin"
  fi
  echo "Installing the RStudio package (gp chunks, Run and Run All) ..."
  # shellcheck disable=SC2016  # R code, not shell
  lib=$(Rscript -e 'l <- Sys.getenv("R_LIBS_USER")
    dir.create(l, recursive = TRUE, showWarnings = FALSE)
    need <- c("processx", "rstudioapi", "knitr")
    need <- need[!vapply(need, requireNamespace, NA, quietly = TRUE)]
    if (length(need)) install.packages(need, lib = l,
      repos = "https://cloud.r-project.org", quiet = TRUE)
    cat(l)' 2>/dev/null)
  if [ -z "$lib" ] || ! R CMD INSTALL -l "$lib" "$pkg" >/dev/null 2>&1; then
    bad "could not install the R package parigpaddin"
    rm -rf "${rtmp:?}"
    return 1
  fi
  rm -rf "${rtmp:?}"
  profile="$HOME/.Rprofile"
  if ! grep -qF "$RPROFILE_BEGIN" "$profile" 2>/dev/null; then
    cat >>"$profile" <<EOT

$RPROFILE_BEGIN
# gp chunks run in one gp session in RStudio (Run, Run All) and knitr
setHook(packageEvent("knitr", "onLoad"), function(...) {
  if (requireNamespace("parigpaddin", quietly = TRUE)) {
    parigpaddin::register_gp_engine()
  }
})
# <<< parigpaddin <<<
EOT
  fi
  # shellcheck disable=SC2016  # R code, not shell
  if [ "$(Rscript -e 'invisible(loadNamespace("knitr"))
      cat(is.function(knitr::knit_engines$get("gp")))' 2>/dev/null)" = TRUE ]
  then
    ok "RStudio: gp chunks run with Run and Run All (restart RStudio)"
  else
    bad "RStudio: the gp knitr engine is not registered"
    return 1
  fi
}

echo "PARI-GP-ENGINE — checking prerequisites"
echo
check_quarto
check_gp
[ "${1:-}" = "--check" ] && check_extension
echo

if [ "${1:-}" = "--check" ]; then
  if [ "$MISSING" -eq 0 ]; then echo "Everything needed is present."; exit 0
  else echo "$MISSING requirement(s) missing."; exit 1; fi
fi

if [ "$MISSING" -ne 0 ] && [ "${1:-}" != "--no-check" ]; then
  echo "Not installing: $MISSING requirement(s) missing" \
    "(use --no-check to override)."
  exit 1
fi

if [ "${1:-}" = "--global" ]; then
  install_global
  install_rstudio
  exit
fi
if [ "${1:-}" = "--rstudio" ]; then
  install_rstudio
  exit
fi

echo "Installing $REPO into $(pwd) ..."
if quarto add "$REPO" --no-prompt; then
  echo
  ok "installed"
  cat <<'EOT'

Use it by setting the engine in a document's front matter:

    ---
    title: "My document"
    engine: pari-gp
    ---

    ```{gp}
    factor(2^100 - 1)
    ```

Then: quarto render my-document.qmd
EOT
else
  echo
  bad "quarto add failed"
  exit 1
fi

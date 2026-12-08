#!/bin/sh
# Install hush for you: a Python environment with mlx-lm for the model server
# (.venv, here), a `hush` command in ~/.local/bin, and your data moved out of
# the repo to ~/.local/share/hush and ~/.local/state/hush. Safe to run again,
# e.g. after a git pull: it only adds what's missing and never overwrites.
#
#   ./install.sh    then, once: hush setup
#
# mlx-lm is installed at the version in requirements-host.txt.
# License: MIT

set -eu

ROOT=$(cd "$(dirname "$0")" && pwd -P)
BIN_DIR=$HOME/.local/bin
PYTHON=${PYTHON:-python3}

say()  { printf '  %s\n' "$*"; }
step() { printf '\n%s\n' "$*"; }

if [ "$(uname -s)" != Darwin ]; then
  echo "hush runs on a Mac with Apple Silicon only." >&2
  exit 1
fi

# --- Python -----------------------------------------------------------------
step "Python"
if ! "$PYTHON" -c 'import sys; sys.exit(sys.version_info < (3, 12))' 2>/dev/null; then
  echo "hush's model server needs Python 3.12 or later; $PYTHON is $("$PYTHON" --version 2>&1)." >&2
  echo "Install a newer one (e.g. from python.org), or run: PYTHON=python3.13 ./install.sh" >&2
  exit 1
fi
if [ ! -x "$ROOT/.venv/bin/python" ]; then
  "$PYTHON" -m venv "$ROOT/.venv"
  say "made a virtual environment in .venv"
fi
"$ROOT/.venv/bin/python" -m pip install --quiet --disable-pip-version-check -r "$ROOT/requirements-host.txt"
say "installed mlx-lm for the model server"
if [ -d "$ROOT/.hush/venv" ]; then
  say "the older environment in .hush/venv isn't used any more:  rm -rf \"$ROOT/.hush/venv\""
fi

# --- The hush command --------------------------------------------------------
step "Command"
mkdir -p "$BIN_DIR"
LINK=$BIN_DIR/hush
if [ -L "$LINK" ] && [ "$(readlink "$LINK")" = "$ROOT/hush" ]; then
  say "$LINK is already installed"
elif [ -L "$LINK" ] && [ ! -e "$LINK" ]; then
  # A link to a copy that's gone (moved or deleted): point it here instead.
  OLD_TARGET=$(readlink "$LINK")
  rm -f "$LINK"
  ln -s "$ROOT/hush" "$LINK"
  say "relinked $LINK to this copy ($OLD_TARGET is gone)"
elif [ -e "$LINK" ] || [ -L "$LINK" ]; then
  say "$LINK already exists and isn't a link to this copy, so it's left alone"
else
  ln -s "$ROOT/hush" "$LINK"
  say "linked $LINK to this copy"
fi
case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) say "add it to your PATH, e.g. in ~/.zshrc:  export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac
OLD=$HOME/bin/hush
if [ -L "$OLD" ] && [ "$(cd "$(dirname "$OLD")" && cd -P "$(dirname "$(readlink "$OLD")")" 2>/dev/null && pwd)" = "$ROOT" ]; then
  say "$OLD, the link from an older install, can go:  rm \"$OLD\""
fi

# --- Your data ---------------------------------------------------------------
# hush moves anything in an older .hush/ across itself; `where` runs that and
# shows where everything is.
step "Your data"
(cd "$ROOT" && ./hush where) 2>&1 | sed 's/^/  /'

step "Done. If you haven't yet, run once: hush setup"

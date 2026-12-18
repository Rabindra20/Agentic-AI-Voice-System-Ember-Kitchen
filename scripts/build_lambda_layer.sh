#!/usr/bin/env bash
# build_lambda_layer.sh — Build the Lambda layer from lambda/layer/requirements.txt.
# Run this BEFORE terraform apply if you have external dependencies in that file.
# Output: terraform/modules/lambda/lambda_layer/ (source dir for Terraform archive_file)
#
# Usage: bash scripts/build_lambda_layer.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
REQ_FILE="$REPO_ROOT/lambda/layer/requirements.txt"
LAYER_OUT="$REPO_ROOT/terraform/modules/lambda/lambda_layer/python"

# ── Find a working Python ──────────────────────────────────────────────────────
find_python() {
  local pyenv_dir="$HOME/.pyenv/pyenv-win/versions"
  if [ -d "$pyenv_dir" ]; then
    local ver
    ver=$(ls "$pyenv_dir" 2>/dev/null | grep -E '^[0-9]' | sort -V | tail -1)
    if [ -n "$ver" ] && [ -f "$pyenv_dir/$ver/python.exe" ]; then
      echo "$pyenv_dir/$ver/python.exe"
      return
    fi
  fi
  for candidate in \
    "$LOCALAPPDATA/Programs/Python/Python312/python.exe" \
    "$LOCALAPPDATA/Programs/Python/Python311/python.exe" \
    "$USERPROFILE/miniconda3/python.exe" \
    "/c/Python312/python.exe"; do
    [ -f "$candidate" ] && echo "$candidate" && return
  done
  echo "python"
}

PYTHON=$(find_python)

# Check if requirements file has any actual packages
PACKAGES=$(grep -v '^\s*#' "$REQ_FILE" | grep -v '^\s*$' || true)
if [ -z "$PACKAGES" ]; then
  echo "No packages in lambda/layer/requirements.txt — layer build skipped."
  echo "Add packages to lambda/layer/requirements.txt before running this script."
  exit 0
fi

echo "Building Lambda layer..."
echo "  Source  : $REQ_FILE"
echo "  Output  : $LAYER_OUT"
echo "  Python  : $PYTHON"
echo "  Packages: $(echo "$PACKAGES" | tr '\n' ' ')"
echo ""

rm -rf "$LAYER_OUT"
mkdir -p "$LAYER_OUT"

"$PYTHON" -m pip install --upgrade pip -q

# Download Linux-compatible wheels for Lambda runtime
"$PYTHON" -m pip install \
  -r "$REQ_FILE" \
  -t "$LAYER_OUT" \
  --platform manylinux2014_x86_64 \
  --python-version 3.12 \
  --only-binary=:all: \
  --implementation cp \
  --no-cache-dir -q

echo "Done. $(du -sh "$LAYER_OUT" 2>/dev/null | cut -f1) installed."
echo "Now run: terraform plan/apply to publish the layer to AWS."

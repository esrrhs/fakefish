#!/usr/bin/env bash
# Package client/ (fake2d + FakeLua) into web_v2/ for /v2/ hosting.
# Supports env overrides:
#   FAKE2D_DIR             (default: ../fake2d)
#   FAKE2D_WEB_RUNTIME_DIR (default: $FAKE2D_DIR/build-web-bridge/web or $FAKE2D_DIR/build-web/web)
#   OUT_DIR                (default: web_v2)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FAKE2D_DIR="${FAKE2D_DIR:-$ROOT_DIR/../fake2d}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/web_v2}"

if [ ! -f "$FAKE2D_DIR/tools/publish.py" ]; then
    echo "ERROR: fake2d publish.py not found at $FAKE2D_DIR/tools/publish.py" >&2
    echo "Set FAKE2D_DIR to your esrrhs/fake2d checkout." >&2
    exit 1
fi

RUNTIME_DIR="${FAKE2D_WEB_RUNTIME_DIR:-}"
if [ -z "$RUNTIME_DIR" ]; then
    if [ -f "$FAKE2D_DIR/build-web-bridge/web/fake2d_hello.wasm" ]; then
        RUNTIME_DIR="$FAKE2D_DIR/build-web-bridge/web"
    elif [ -f "$FAKE2D_DIR/build-web/web/fake2d_hello.wasm" ]; then
        RUNTIME_DIR="$FAKE2D_DIR/build-web/web"
    fi
fi

# Ensure emsdk is on PATH if installed at default location
if ! command -v emcc >/dev/null 2>&1; then
    for cand in "${EMSDK:-}" "/home/box/emsdk" "$HOME/emsdk"; do
        if [ -n "$cand" ] && [ -f "$cand/emsdk_env.sh" ]; then
            # shellcheck disable=SC1091
            source "$cand/emsdk_env.sh" >/dev/null 2>&1
            break
        fi
    done
fi

STAGE_TMP="$(mktemp -d)"
trap 'rm -rf "$STAGE_TMP"' EXIT

CMD=(python3 "$FAKE2D_DIR/tools/publish.py"
    --project "$ROOT_DIR/client"
    --targets web
    --out "$STAGE_TMP")
if [ -n "$RUNTIME_DIR" ]; then
    CMD+=(--web-runtime-dir "$RUNTIME_DIR")
fi

echo "[build-web-v2] Running: ${CMD[*]}"
"${CMD[@]}"

PKG_DIR="$(find "$STAGE_TMP" -maxdepth 1 -mindepth 1 -type d -name 'fakefish-*-web' | head -n 1)"
if [ -z "$PKG_DIR" ] || [ ! -f "$PKG_DIR/index.html" ]; then
    echo "ERROR: packaged web directory not found in $STAGE_TMP" >&2
    exit 1
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
cp -a "$PKG_DIR"/. "$OUT_DIR"/

# Pre-compress large bundles (.wasm/.data) as single-member .gz sidecars for fast chunked serving
for f in "$OUT_DIR"/*.wasm "$OUT_DIR"/*.data; do
    if [ -f "$f" ]; then
        gzip -kf -6 "$f"
    fi
done

echo "[build-web-v2] Built $OUT_DIR:"
ls -lh "$OUT_DIR"

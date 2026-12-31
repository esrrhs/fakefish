#!/usr/bin/env bash
# Package client/ (fake2d + FakeLua) into web/ for / hosting.
# Supports env overrides:
#   FAKE2D_DIR             (default: ../fake2d)
#   FAKE2D_WEB_RUNTIME_DIR (default: $FAKE2D_DIR/build-web-bridge/web or $FAKE2D_DIR/build-web/web)
#   OUT_DIR                (default: web)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FAKE2D_DIR="${FAKE2D_DIR:-$ROOT_DIR/../fake2d}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/web}"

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

echo "[build-web] Running: ${CMD[*]}"
"${CMD[@]}"

PKG_DIR="$(find "$STAGE_TMP" -maxdepth 1 -mindepth 1 -type d -name 'fakefish-*-web' | head -n 1)"
if [ -z "$PKG_DIR" ] || [ ! -f "$PKG_DIR/index.html" ]; then
    echo "ERROR: packaged web directory not found in $STAGE_TMP" >&2
    exit 1
fi

# Optional 60 FPS pacing for high-refresh (120/144Hz) PC monitors.
# fake2d drives the web loop straight from requestAnimationFrame with no FPS cap,
# so a 144Hz display renders ~2.4x more frames than needed. Wrap rAF in the
# generated index.html so surplus callbacks are re-armed without entering the
# engine (no update, no clear, no present). Displays at <= ~63Hz pass through
# untouched, and the canvas resolution / DPR are not affected.
python3 - "$PKG_DIR/index.html" <<'PY'
import sys
path = sys.argv[1]
html = open(path, encoding="utf-8").read()
marker = "<head>"
if "fakefish-fps-cap" not in html:
    if marker not in html:
        sys.exit("ERROR: <head> not found in " + path)
    script = r'''<head>
  <script id="fakefish-fps-cap">
  (function () {
    var nativeRAF = window.requestAnimationFrame;
    if (typeof nativeRAF !== 'function') return;
    nativeRAF = nativeRAF.bind(window);
    var interval = 1000 / 60;
    // Measured display refresh interval (ms), median of recent rAF deltas.
    var samples = [];
    var refresh = 0;
    var lastTs = -1;
    var nextDue = -1;
    function median(a) {
      var b = a.slice().sort(function (x, y) { return x - y; });
      return b[b.length >> 1];
    }
    window.requestAnimationFrame = function (cb) {
      function tick(ts) {
        if (lastTs >= 0) {
          var d = ts - lastTs;
          if (d > 1 && d < 100) {
            samples.push(d);
            if (samples.length > 30) samples.shift();
            if (samples.length >= 10) refresh = median(samples);
          } else if (d >= 100) {
            nextDue = -1; // resumed after a pause: render immediately
          }
        }
        lastTs = ts;
        // Displays below ~111Hz (60/75/90Hz panels) run unchanged: pacing them to
        // 60 would beat against the refresh and judder.
        if (refresh === 0 || refresh > 9.0) {
          cb(ts);
          return;
        }
        if (nextDue < 0) nextDue = ts;
        // Render on the vsync nearest to the 60Hz schedule (tolerance: half a
        // refresh), so 120Hz renders every 2nd vsync and 144Hz alternates 2/3.
        if (ts >= nextDue - refresh * 0.5) {
          nextDue += interval;
          if (nextDue < ts - interval) nextDue = ts + interval;
          cb(ts);
          return;
        }
        nativeRAF(tick);
      }
      return nativeRAF(tick);
    };
  })();
  </script>'''
    html = html.replace(marker, script, 1)
    open(path, "w", encoding="utf-8").write(html)
    print("[build-web] injected 60 FPS pacing into index.html")
PY

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
cp -a "$PKG_DIR"/. "$OUT_DIR"/

# Pre-compress large bundles (.wasm/.data) as single-member .gz sidecars for fast chunked serving
for f in "$OUT_DIR"/*.wasm "$OUT_DIR"/*.data; do
    if [ -f "$f" ]; then
        gzip -kf -6 "$f"
    fi
done

echo "[build-web] Built $OUT_DIR:"
ls -lh "$OUT_DIR"

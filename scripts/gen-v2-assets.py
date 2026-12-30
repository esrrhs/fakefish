#!/usr/bin/env python3
"""Generate polished PNG sprites, WAV SFX, and CJK subset font for client/."""
import math
import os
import struct
import sys
import wave
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "client" / "assets"
SPRITES = ASSETS / "sprites"
SFX = ASSETS / "sfx"
FONTS = ASSETS / "fonts"

SPRITES.mkdir(parents=True, exist_ok=True)
SFX.mkdir(parents=True, exist_ok=True)
FONTS.mkdir(parents=True, exist_ok=True)


def save_bg_vignette(path: Path, size: int = 256):
    """Deep midnight navy radial gradient matching v1 (#131a2b center -> #080c14 edge)."""
    img = Image.new("RGBA", (size, size), (8, 12, 20, 255))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    max_d = math.hypot(cx, cy)
    for y in range(size):
        for x in range(size):
            t = min(1.0, math.hypot(x - cx, y - cy) / max_d)
            t = t ** 1.15
            r = int(round(20 + (8 - 20) * t))
            g = int(round(28 + (12 - 28) * t))
            b = int(round(46 + (20 - 46) * t))
            px[x, y] = (r, g, b, 255)
    img.save(path)


def save_cell_sprite(path: Path, size: int = 256):
    """Glossy multi-layered spherical orb with crisp rim and offset highlight."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_max = size / 2.0 - 3.0
    hx = cx - r_max * 0.30
    hy = cy - r_max * 0.30
    for y in range(size):
        for x in range(size):
            dx = x - cx
            dy = y - cy
            d = math.hypot(dx, dy)
            if d > r_max + 2.0:
                continue
            if d <= r_max - 1.2:
                alpha = 1.0
            else:
                alpha = max(0.0, min(1.0, (r_max + 1.2 - d) / 2.4))
            # Spherical shading from highlight to shaded edge (v1 shadeColor -30%)
            hd = math.hypot(x - hx, y - hy) / (r_max * 1.48)
            shade = max(0.56, min(1.0, 1.04 - 0.44 * (hd ** 1.28)))
            # Subtle inner rim darkening for depth
            rd = d / r_max
            if rd > 0.84:
                rim_t = (rd - 0.84) / 0.16
                shade *= (1.0 - 0.12 * (rim_t ** 1.6))
            # Glossy specular highlight near (-0.3r, -0.3r)
            sd = math.hypot(x - hx, y - hy) / (r_max * 0.50)
            spec = max(0.0, 1.0 - sd) ** 2.6
            v = min(1.0, shade + spec * 0.42)
            c = int(round(v * 255))
            a = int(round(alpha * 255))
            px[x, y] = (c, c, c, a)
    img.save(path)


def save_glow_sprite(path: Path, size: int = 256):
    """Smooth Gaussian radial glow sprite (white, used with additive blend + tint)."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_max = size / 2.0 - 1.0
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy) / r_max
            if d >= 1.0:
                continue
            falloff = ((1.0 - d) ** 2.4)
            a = int(round(falloff * 255))
            px[x, y] = (255, 255, 255, a)
    img.save(path)


def save_ring_sprite(path: Path, size: int = 256, thickness: float = 8.0):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_outer = size / 2.0 - 3.0
    r_inner = r_outer - thickness
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d > r_outer + 2.0 or d < r_inner - 2.0:
                continue
            a_out = max(0.0, min(1.0, (r_outer + 1.0 - d) / 2.0))
            a_in = max(0.0, min(1.0, (d - (r_inner - 1.0)) / 2.0))
            a = int(round(min(a_out, a_in) * 255))
            px[x, y] = (255, 255, 255, a)
    img.save(path)


def save_food_sprite(path: Path, size: int = 64):
    """Vibrant warm gold orb with bright core and soft amber radial halo."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_core = size * 0.23
    r_glow = size * 0.49
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d > r_glow:
                continue
            if d <= r_core:
                t = d / r_core
                r = 255
                g = int(round(248 - 54 * (t ** 1.3)))
                b = int(round(190 - 150 * (t ** 1.2)))
                a = 255
            else:
                t = (d - r_core) / (r_glow - r_core)
                r = 248
                g = int(round(182 - 24 * t))
                b = 24
                a = int(round(((1.0 - t) ** 2.3) * 210))
            px[x, y] = (r, g, b, a)
    img.save(path)


def save_diamond_sprite(path: Path, size: int = 96):
    """Crisp glowing diamond with dark translucent core and bright tintable neon rim."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_inner = size * 0.27
    r_outer = size * 0.34
    r_halo = size * 0.48
    for y in range(size):
        for x in range(size):
            md = abs(x - cx) + abs(y - cy)
            if md > r_halo:
                continue
            if md <= r_inner - 1.0:
                px[x, y] = (24, 36, 62, 228)
            elif md <= r_inner + 1.0:
                t = (md - (r_inner - 1.0)) / 2.0
                r = int(round(24 + (255 - 24) * t))
                g = int(round(36 + (255 - 36) * t))
                b = int(round(62 + (255 - 62) * t))
                px[x, y] = (r, g, b, 245)
            elif md <= r_outer:
                px[x, y] = (255, 255, 255, 255)
            else:
                t = (md - r_outer) / (r_halo - r_outer)
                a = int(round(((1.0 - t) ** 2.2) * 185))
                px[x, y] = (255, 255, 255, a)
    img.save(path)


def save_knob_sprite(path: Path, size: int = 64):
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    px = img.load()
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    r_max = size / 2.0 - 2.0
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d > r_max + 1.5:
                continue
            edge = max(0.0, min(1.0, (r_max + 1.0 - d) / 2.0))
            rim = 1.0 if d > r_max - 4.0 else 0.72
            px[x, y] = (255, 255, 255, int(round(edge * rim * 220)))
    img.save(path)


def write_wav(path: Path, samples: list[float], sample_rate: int = 22050):
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        frames = bytearray()
        for s in samples:
            v = max(-1.0, min(1.0, s))
            frames.extend(struct.pack("<h", int(round(v * 32767))))
        wf.writeframes(bytes(frames))


def synth_tone(duration_s: float, freq_fn, amp_fn, sample_rate: int = 22050):
    n = int(duration_s * sample_rate)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / sample_rate
        f = freq_fn(t, duration_s)
        phase += 2.0 * math.pi * f / sample_rate
        a = amp_fn(t, duration_s)
        out.append(math.sin(phase) * a)
    return out


def generate_sfx():
    # eat: soft short rising plink
    write_wav(
        SFX / "eat.wav",
        synth_tone(
            0.085,
            lambda t, d: 540.0 + 360.0 * (t / d),
            lambda t, d: 0.35 * min(1.0, t / 0.008) * ((1.0 - t / d) ** 1.6),
        ),
    )
    # split: crisp downward-then-upward pop
    write_wav(
        SFX / "split.wav",
        synth_tone(
            0.11,
            lambda t, d: 420.0 - 200.0 * (t / d) + 120.0 * ((t / d) ** 2),
            lambda t, d: 0.42 * min(1.0, t / 0.006) * ((1.0 - t / d) ** 1.8),
        ),
    )
    # kill: bright two-note victory chime
    sr = 22050
    s1 = synth_tone(
        0.10,
        lambda t, d: 659.25,
        lambda t, d: 0.38 * min(1.0, t / 0.008) * ((1.0 - t / d) ** 1.2),
        sr,
    )
    s2 = synth_tone(
        0.16,
        lambda t, d: 987.77,
        lambda t, d: 0.40 * min(1.0, t / 0.008) * ((1.0 - t / d) ** 1.5),
        sr,
    )
    write_wav(SFX / "kill.wav", s1 + s2, sr)
    # powerup: 3-note rising arpeggio
    p1 = synth_tone(0.065, lambda t, d: 523.25, lambda t, d: 0.34 * (1.0 - 0.5 * t / d), sr)
    p2 = synth_tone(0.065, lambda t, d: 659.25, lambda t, d: 0.36 * (1.0 - 0.5 * t / d), sr)
    p3 = synth_tone(0.12, lambda t, d: 1046.5, lambda t, d: 0.38 * ((1.0 - t / d) ** 1.4), sr)
    write_wav(SFX / "powerup.wav", p1 + p2 + p3, sr)
    # death / match over: low descending tone
    write_wav(
        SFX / "death.wav",
        synth_tone(
            0.28,
            lambda t, d: 310.0 - 190.0 * (t / d),
            lambda t, d: 0.42 * min(1.0, t / 0.01) * ((1.0 - t / d) ** 1.4),
        ),
    )


def generate_cjk_font():
    src = Path("/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc")
    out = FONTS / "NotoSansCJKsc-fakefish.otf"
    if not src.is_file():
        print("Skipping CJK subset: system NotoSansCJK-Regular.ttc not found")
        return
    try:
        from fontTools import subset
        from fontTools.ttLib import TTFont
    except ImportError:
        print("Skipping CJK subset: fontTools not installed")
        return

    # Collect GB2312 Level-1 common Simplified Chinese chars (3755 chars) + ASCII + punctuation + project strings
    chars = set()
    for cp in range(0x20, 0x7F):
        chars.add(chr(cp))
    # Common CJK punctuation & symbols
    chars.update("，。！？：；、“”‘’（）【】《》—…·、～￥％＋－×÷＝≠≤≥±★☆●○◆◇▲△■□→←↑↓✓✕")
    # GB2312 Level-1 Hanzi: 0xB0A1 .. 0xD7F9
    for b1 in range(0xB0, 0xD8):
        for b2 in range(0xA1, 0xFF):
            try:
                ch = bytes([b1, b2]).decode("gb2312")
                chars.add(ch)
            except UnicodeDecodeError:
                pass
    # Also scan repo UI / bot strings so nothing is ever missed
    for rel in ("web/index.html", "web/game.js", "server/bot.lua"):
        p = ROOT / rel
        if p.is_file():
            chars.update(p.read_text(encoding="utf-8", errors="ignore"))

    # Find SC face index inside TTC
    font = TTFont(str(src), fontNumber=2, recalcTimestamp=False)
    options = subset.Options()
    options.name_IDs = ["*"]
    options.name_legacy = True
    options.name_languages = ["*"]
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(text="".join(sorted(chars)))
    subsetter.subset(font)
    font.save(str(out))
    print(f"Generated {out} ({out.stat().st_size / 1024:.1f} KB, {len(chars)} chars)")


def main():
    save_bg_vignette(SPRITES / "bg_vignette.png")
    save_cell_sprite(SPRITES / "cell.png")
    save_glow_sprite(SPRITES / "cell_glow.png")
    save_ring_sprite(SPRITES / "ring.png", 128, 6.0)
    save_food_sprite(SPRITES / "food.png")
    save_diamond_sprite(SPRITES / "diamond.png")
    save_knob_sprite(SPRITES / "knob.png")
    generate_sfx()
    if "--font" in sys.argv or not (FONTS / "NotoSansCJKsc-fakefish.otf").is_file():
        generate_cjk_font()
    print("Assets generated in", ASSETS)


if __name__ == "__main__":
    main()

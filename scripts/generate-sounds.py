#!/usr/bin/env python3
"""
NotchCat Original Sound Pack Generator (MIT License)
Synthesizes 7 warm, cozy, tactile stereo WAV sound effects (48 kHz, 16-bit PCM)
using pure Python + math: marimba/kalimba harmonics, liquid bubble pitch glides,
soft stereo micro-delay shimmer, and gentle feline purr-chirp modulation.
Zero external dependencies required.
"""

import math
import os
import struct
import wave

SAMPLE_RATE = 48000
TWO_PI = 2.0 * math.pi


def soft_clip(x: float) -> float:
    return math.tanh(x * 1.15) / math.tanh(1.15)


def make_buffer(duration: float):
    n = int(SAMPLE_RATE * duration)
    return [0.0] * n, [0.0] * n


def add_kalimba(left, right, start: float, dur: float, freq: float, amp: float, pan: float = 0.0, decay: float = 9.0):
    """Warm wooden kalimba/marimba pluck with authentic overtone decay & subtle attack transient."""
    i0 = int(start * SAMPLE_RATE)
    n = len(left)
    count = int(dur * SAMPLE_RATE)
    gL = math.cos((pan + 1.0) * math.pi * 0.25)
    gR = math.sin((pan + 1.0) * math.pi * 0.25)
    for k in range(count):
        idx = i0 + k
        if idx < 0 or idx >= n:
            continue
        t = k / SAMPLE_RATE
        # Smooth 4ms attack to prevent any click, natural exponential decay
        attack = 1.0 - math.exp(-t / 0.0035)
        env1 = attack * math.exp(-t * decay)
        env2 = attack * math.exp(-t * (decay * 2.1))
        env3 = attack * math.exp(-t * (decay * 3.8))
        # Subtle mallet knock transient (first 12ms)
        mallet = math.sin(TWO_PI * (freq * 2.75) * t) * math.exp(-t / 0.006) * 0.14
        sig = (
            math.sin(TWO_PI * freq * t) * 1.00 * env1
            + math.sin(TWO_PI * freq * 2.0 * t) * 0.24 * env2
            + math.sin(TWO_PI * freq * 3.0 * t) * 0.07 * env3
            + mallet
        ) * amp
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_bubble(left, right, start: float, dur: float, f0: float, f1: float, amp: float, pan: float = 0.0):
    """Silky liquid-drop pitch-glided sine bubble."""
    i0 = int(start * SAMPLE_RATE)
    n = len(left)
    count = int(dur * SAMPLE_RATE)
    gL = math.cos((pan + 1.0) * math.pi * 0.25)
    gR = math.sin((pan + 1.0) * math.pi * 0.25)
    phase = 0.0
    for k in range(count):
        idx = i0 + k
        if idx < 0 or idx >= n:
            continue
        u = k / max(1, count - 1)
        # Smooth ease-out pitch glide
        eased = 1.0 - (1.0 - u) ** 2.2
        freq = f0 + (f1 - f0) * eased
        phase += TWO_PI * freq / SAMPLE_RATE
        env = math.sin(u * math.pi) ** 1.15 * math.exp(-u * 1.4)
        sig = (math.sin(phase) + 0.12 * math.sin(phase * 2.0)) * amp * env
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_purr_chirp(left, right, start: float, dur: float, f0: float, f1: float, amp: float, purr_hz: float = 26.0):
    """Cute soft feline chirp with warm low-frequency purr tremolo."""
    i0 = int(start * SAMPLE_RATE)
    n = len(left)
    count = int(dur * SAMPLE_RATE)
    phase = 0.0
    for k in range(count):
        idx = i0 + k
        if idx < 0 or idx >= n:
            continue
        t = k / SAMPLE_RATE
        u = k / max(1, count - 1)
        freq = f0 + (f1 - f0) * (1.0 - math.cos(u * math.pi)) * 0.5
        phase += TWO_PI * freq / SAMPLE_RATE
        purr = 0.78 + 0.22 * math.sin(TWO_PI * purr_hz * t)
        env = (math.sin(u * math.pi) ** 0.9) * math.exp(-u * 0.9)
        sig = (math.sin(phase) * 0.85 + math.sin(phase * 2.0) * 0.15) * amp * env * purr
        left[idx] += sig * 0.72
        right[idx] += sig * 0.72


def add_wood_tap(left, right, start: float, amp: float, pitch: float = 1150.0, pan: float = 0.0):
    """Tiny cozy wooden mechanical-key tap."""
    i0 = int(start * SAMPLE_RATE)
    n = len(left)
    count = int(0.035 * SAMPLE_RATE)
    gL = math.cos((pan + 1.0) * math.pi * 0.25)
    gR = math.sin((pan + 1.0) * math.pi * 0.25)
    for k in range(count):
        idx = i0 + k
        if idx < 0 or idx >= n:
            continue
        t = k / SAMPLE_RATE
        env = (1.0 - math.exp(-t / 0.001)) * math.exp(-t / 0.0055)
        sig = (
            math.sin(TWO_PI * pitch * t) * 0.7
            + math.sin(TWO_PI * pitch * 1.62 * t) * 0.3
        ) * amp * env
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_micro_reverb(left, right, wet: float = 0.16):
    """Lightweight short stereo room shimmer (early reflections, zero mud)."""
    n = len(left)
    taps_l = [(int(0.013 * SAMPLE_RATE), 0.45), (int(0.029 * SAMPLE_RATE), 0.28), (int(0.047 * SAMPLE_RATE), 0.16)]
    taps_r = [(int(0.017 * SAMPLE_RATE), 0.45), (int(0.034 * SAMPLE_RATE), 0.28), (int(0.053 * SAMPLE_RATE), 0.16)]
    out_l = list(left)
    out_r = list(right)
    for i in range(n):
        rl = 0.0
        for d, g in taps_l:
            if i >= d:
                rl += right[i - d] * g
        rr = 0.0
        for d, g in taps_r:
            if i >= d:
                rr += left[i - d] * g
        out_l[i] += rl * wet
        out_r[i] += rr * wet
    return out_l, out_r


def write_wav(path: str, left, right, target_peak: float = 0.72):
    left, right = add_micro_reverb(left, right, wet=0.14)
    peak = max(max(abs(x) for x in left), max(abs(x) for x in right), 1e-6)
    scale = target_peak / peak
    frames = bytearray()
    for l, r in zip(left, right):
        sl = int(max(-1.0, min(1.0, soft_clip(l * scale))) * 32767.0)
        sr = int(max(-1.0, min(1.0, soft_clip(r * scale))) * 32767.0)
        frames.extend(struct.pack("<hh", sl, sr))
    with wave.open(path, "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes(frames)


def generate_all(out_dir: str):
    os.makedirs(out_dir, exist_ok=True)

    # 1. open.wav — velvety rising bubble + warm marimba fifth (C5 -> G5)
    l, r = make_buffer(0.28)
    add_bubble(l, r, 0.00, 0.13, 390.0, 760.0, 0.42, pan=-0.12)
    add_kalimba(l, r, 0.02, 0.18, 523.25, 0.46, pan=-0.15, decay=11.0)
    add_kalimba(l, r, 0.075, 0.20, 783.99, 0.50, pan=0.15, decay=10.5)
    write_wav(os.path.join(out_dir, "open.wav"), l, r, target_peak=0.66)

    # 2. close.wav — cozy descending bubble tuck + warm marimba step (G5 -> D5)
    l, r = make_buffer(0.25)
    add_bubble(l, r, 0.00, 0.12, 650.0, 320.0, 0.40, pan=0.12)
    add_kalimba(l, r, 0.015, 0.16, 783.99, 0.42, pan=0.12, decay=12.5)
    add_kalimba(l, r, 0.065, 0.18, 587.33, 0.46, pan=-0.12, decay=11.5)
    write_wav(os.path.join(out_dir, "close.wav"), l, r, target_peak=0.60)

    # 3. think.wav — inquisitive soft kalimba doublet + cute upward bubble
    l, r = make_buffer(0.38)
    add_kalimba(l, r, 0.00, 0.20, 587.33, 0.46, pan=-0.18, decay=10.0)   # D5
    add_kalimba(l, r, 0.095, 0.26, 783.99, 0.52, pan=0.18, decay=8.5)    # G5
    add_bubble(l, r, 0.09, 0.16, 620.0, 960.0, 0.28, pan=0.10)
    write_wav(os.path.join(out_dir, "think.wav"), l, r, target_peak=0.64)

    # 4. work.wav — light wooden double key-tap + upbeat marimba ping
    l, r = make_buffer(0.30)
    add_wood_tap(l, r, 0.00, 0.48, pitch=1180.0, pan=-0.20)
    add_wood_tap(l, r, 0.065, 0.44, pitch=1420.0, pan=0.20)
    add_kalimba(l, r, 0.04, 0.22, 659.25, 0.40, pan=-0.10, decay=11.0)   # E5
    add_kalimba(l, r, 0.105, 0.19, 880.00, 0.44, pan=0.12, decay=11.5)   # A5
    write_wav(os.path.join(out_dir, "work.wav"), l, r, target_peak=0.62)

    # 5. finish.wav — warm joyful Cmaj9 kalimba/celesta bloom
    l, r = make_buffer(0.76)
    notes = [
        (0.00, 523.25, -0.25, 0.44),  # C5
        (0.065, 659.25, -0.10, 0.46), # E5
        (0.13, 783.99, 0.10, 0.50),   # G5
        (0.195, 987.77, 0.22, 0.46),  # B5
        (0.26, 1174.66, 0.0, 0.42),   # D6 sparkle
    ]
    for st, fq, pn, am in notes:
        add_kalimba(l, r, st, 0.48, fq, am, pan=pn, decay=6.5)
    add_bubble(l, r, 0.19, 0.18, 780.0, 1180.0, 0.18, pan=0.0)
    write_wav(os.path.join(out_dir, "finish.wav"), l, r, target_peak=0.72)

    # 6. error.wav — gentle non-harsh wooden downward bonk (E4 -> C#4)
    l, r = make_buffer(0.46)
    add_kalimba(l, r, 0.00, 0.22, 329.63, 0.54, pan=-0.12, decay=9.0)    # E4
    add_kalimba(l, r, 0.12, 0.32, 277.18, 0.58, pan=0.12, decay=7.5)     # C#4
    add_bubble(l, r, 0.11, 0.16, 360.0, 240.0, 0.26, pan=0.0)
    write_wav(os.path.join(out_dir, "error.wav"), l, r, target_peak=0.68)

    # 7. love.wav — sweet feline purr-chirp + rising heart chime (G5 -> B5 -> D6)
    l, r = make_buffer(0.54)
    add_purr_chirp(l, r, 0.00, 0.22, 560.0, 920.0, 0.34, purr_hz=26.0)
    add_kalimba(l, r, 0.06, 0.30, 783.99, 0.46, pan=-0.18, decay=8.5)    # G5
    add_kalimba(l, r, 0.14, 0.32, 987.77, 0.48, pan=0.15, decay=8.0)     # B5
    add_kalimba(l, r, 0.22, 0.30, 1174.66, 0.42, pan=0.0, decay=7.5)     # D6
    write_wav(os.path.join(out_dir, "love.wav"), l, r, target_peak=0.68)


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    target = os.path.join(root, "Resources", "sounds")
    generate_all(target)
    print(f"Generated 7 original NotchCat WAV sounds in {target}")

#!/usr/bin/env python3
"""
NotchCat Original Sound Pack Generator (MIT License)
Synthesizes 7 ultra-soft, velvety, warm stereo WAV sound effects (48 kHz, 16-bit PCM)
using pure Python + math: muted felt-marimba/kalimba harmonics, gentle liquid bubbles,
1-pole warm low-pass filtering, subtle stereo shimmer, and soft feline purr-chirp.
Zero external dependencies required.
"""

import math
import os
import struct
import wave

SAMPLE_RATE = 48000
TWO_PI = 2.0 * math.pi


def soft_clip(x: float) -> float:
    return math.tanh(x * 1.05) / math.tanh(1.05)


def make_buffer(duration: float):
    n = int(SAMPLE_RATE * duration)
    return [0.0] * n, [0.0] * n


def lowpass_1pole(buf, cutoff_hz: float):
    """Smooth 1-pole low-pass filter (run twice for gentle 12 dB/oct velvety warmth)."""
    rc = 1.0 / (TWO_PI * cutoff_hz)
    dt = 1.0 / SAMPLE_RATE
    alpha = dt / (rc + dt)
    out = list(buf)
    for _ in range(2):
        y = 0.0
        for i, x in enumerate(out):
            y += alpha * (x - y)
            out[i] = y
    return out


def add_kalimba(left, right, start: float, dur: float, freq: float, amp: float, pan: float = 0.0, decay: float = 8.0):
    """Velvety felt-mallet marimba/kalimba pluck with soft attack and warm overtones."""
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
        # Soft 9ms felt attack — completely eliminates sharp clicks
        attack = 1.0 - math.exp(-t / 0.009)
        env1 = attack * math.exp(-t * decay)
        env2 = attack * math.exp(-t * (decay * 2.4))
        env3 = attack * math.exp(-t * (decay * 4.5))
        # Ultra-gentle felt warmth (barely-there transient)
        felt = math.sin(TWO_PI * (freq * 2.0) * t) * math.exp(-t / 0.008) * 0.025
        sig = (
            math.sin(TWO_PI * freq * t) * 1.00 * env1
            + math.sin(TWO_PI * freq * 2.0 * t) * 0.14 * env2
            + math.sin(TWO_PI * freq * 3.0 * t) * 0.02 * env3
            + felt
        ) * amp
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_bubble(left, right, start: float, dur: float, f0: float, f1: float, amp: float, pan: float = 0.0):
    """Pillowy, smooth water-drop pitch-glided sine bubble."""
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
        eased = 1.0 - (1.0 - u) ** 2.0
        freq = f0 + (f1 - f0) * eased
        phase += TWO_PI * freq / SAMPLE_RATE
        env = (math.sin(u * math.pi) ** 1.4) * math.exp(-u * 1.2)
        sig = (math.sin(phase) + 0.05 * math.sin(phase * 2.0)) * amp * env
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_purr_chirp(left, right, start: float, dur: float, f0: float, f1: float, amp: float, purr_hz: float = 24.0):
    """Warm, cozy feline purr-chirp with gentle tremolo."""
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
        purr = 0.84 + 0.16 * math.sin(TWO_PI * purr_hz * t)
        env = (math.sin(u * math.pi) ** 1.15) * math.exp(-u * 0.85)
        sig = (math.sin(phase) * 0.92 + math.sin(phase * 2.0) * 0.08) * amp * env * purr
        left[idx] += sig * 0.72
        right[idx] += sig * 0.72


def add_felt_tap(left, right, start: float, amp: float, pitch: float = 760.0, pan: float = 0.0):
    """Soft muted felt-key tap (no sharp high-frequency click)."""
    i0 = int(start * SAMPLE_RATE)
    n = len(left)
    count = int(0.045 * SAMPLE_RATE)
    gL = math.cos((pan + 1.0) * math.pi * 0.25)
    gR = math.sin((pan + 1.0) * math.pi * 0.25)
    for k in range(count):
        idx = i0 + k
        if idx < 0 or idx >= n:
            continue
        t = k / SAMPLE_RATE
        env = (1.0 - math.exp(-t / 0.003)) * math.exp(-t / 0.009)
        sig = (
            math.sin(TWO_PI * pitch * t) * 0.82
            + math.sin(TWO_PI * pitch * 1.5 * t) * 0.18
        ) * amp * env
        left[idx] += sig * gL
        right[idx] += sig * gR


def add_micro_reverb(left, right, wet: float = 0.18):
    """Velvety short stereo room air."""
    n = len(left)
    taps_l = [(int(0.015 * SAMPLE_RATE), 0.45), (int(0.033 * SAMPLE_RATE), 0.28), (int(0.055 * SAMPLE_RATE), 0.16)]
    taps_r = [(int(0.019 * SAMPLE_RATE), 0.45), (int(0.038 * SAMPLE_RATE), 0.28), (int(0.061 * SAMPLE_RATE), 0.16)]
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


def write_wav(path: str, left, right, target_peak: float = 0.54, cutoff_hz: float = 2800.0, lead_in_ms: float = 40.0):
    left = lowpass_1pole(left, cutoff_hz)
    right = lowpass_1pole(right, cutoff_hz)
    left, right = add_micro_reverb(left, right, wet=0.18)

    # Apply gentle 6ms cosine fade-in on the musical onset so no transient click occurs
    fade_in = min(len(left), int(0.006 * SAMPLE_RATE))
    for i in range(fade_in):
        g = 0.5 * (1.0 - math.cos(math.pi * i / max(1, fade_in)))
        left[i] *= g
        right[i] *= g

    # Apply gentle 12ms fade-out at end to guarantee zero tail click
    fade_out = min(len(left), int(0.012 * SAMPLE_RATE))
    for i in range(fade_out):
        g = i / max(1, fade_out)
        left[len(left) - 1 - i] *= g
        right[len(right) - 1 - i] *= g

    peak = max(max(abs(x) for x in left), max(abs(x) for x in right), 1e-6)
    scale = target_peak / peak

    # Prepend clean silent lead-in so macOS CoreAudio wake-up never swallows the first note attack
    pad_frames = int(SAMPLE_RATE * (lead_in_ms / 1000.0))
    frames = bytearray(pad_frames * 4)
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

    # 1. open.wav — pillowy rising bubble + warm felt marimba fifth (G4 -> D5)
    l, r = make_buffer(0.30)
    add_bubble(l, r, 0.00, 0.15, 330.0, 580.0, 0.36, pan=-0.10)
    add_kalimba(l, r, 0.02, 0.22, 392.00, 0.44, pan=-0.12, decay=9.5)    # G4
    add_kalimba(l, r, 0.08, 0.22, 587.33, 0.46, pan=0.12, decay=9.0)     # D5
    write_wav(os.path.join(out_dir, "open.wav"), l, r, target_peak=0.50, cutoff_hz=2600.0)

    # 2. close.wav — soft descending bubble tuck + warm marimba step (D5 -> A4)
    l, r = make_buffer(0.27)
    add_bubble(l, r, 0.00, 0.14, 520.0, 290.0, 0.34, pan=0.10)
    add_kalimba(l, r, 0.015, 0.18, 587.33, 0.40, pan=0.10, decay=10.5)   # D5
    add_kalimba(l, r, 0.07, 0.20, 440.00, 0.42, pan=-0.10, decay=9.8)    # A4
    write_wav(os.path.join(out_dir, "close.wav"), l, r, target_peak=0.46, cutoff_hz=2400.0)

    # 3. think.wav — mellow inquisitive doublet + gentle upward bubble (C5 -> E5)
    l, r = make_buffer(0.42)
    add_kalimba(l, r, 0.00, 0.24, 493.88, 0.44, pan=-0.14, decay=8.5)    # B4
    add_kalimba(l, r, 0.105, 0.28, 659.25, 0.48, pan=0.14, decay=7.5)    # E5
    add_bubble(l, r, 0.10, 0.18, 500.0, 740.0, 0.22, pan=0.08)
    write_wav(os.path.join(out_dir, "think.wav"), l, r, target_peak=0.50, cutoff_hz=2600.0)

    # 4. work.wav — soft muted felt double-tap + cozy warm marimba (D5 -> G5)
    l, r = make_buffer(0.32)
    add_felt_tap(l, r, 0.00, 0.36, pitch=740.0, pan=-0.15)
    add_felt_tap(l, r, 0.07, 0.34, pitch=880.0, pan=0.15)
    add_kalimba(l, r, 0.045, 0.24, 523.25, 0.42, pan=-0.08, decay=9.5)   # C5
    add_kalimba(l, r, 0.11, 0.21, 659.25, 0.44, pan=0.10, decay=9.5)     # E5
    write_wav(os.path.join(out_dir, "work.wav"), l, r, target_peak=0.48, cutoff_hz=2500.0)

    # 5. finish.wav — velvety warm Cmaj9 harp/felt-marimba bloom (gentle, never shrill)
    l, r = make_buffer(0.82)
    notes = [
        (0.00, 392.00, -0.22, 0.40),  # G4
        (0.075, 493.88, -0.10, 0.44), # B4
        (0.15, 587.33, 0.10, 0.48),   # D5
        (0.225, 783.99, 0.20, 0.44),  # G5
        (0.30, 880.00, 0.0, 0.36),    # A5 warm glow
    ]
    for st, fq, pn, am in notes:
        add_kalimba(l, r, st, 0.52, fq, am, pan=pn, decay=5.8)
    add_bubble(l, r, 0.22, 0.20, 600.0, 880.0, 0.14, pan=0.0)
    write_wav(os.path.join(out_dir, "finish.wav"), l, r, target_peak=0.56, cutoff_hz=2800.0)

    # 6. error.wav — gentle cushioned downward felt-marimba (D4 -> B3)
    l, r = make_buffer(0.48)
    add_kalimba(l, r, 0.00, 0.24, 293.66, 0.50, pan=-0.10, decay=8.0)    # D4
    add_kalimba(l, r, 0.13, 0.34, 246.94, 0.54, pan=0.10, decay=6.8)     # B3
    add_bubble(l, r, 0.12, 0.18, 320.0, 220.0, 0.22, pan=0.0)
    write_wav(os.path.join(out_dir, "error.wav"), l, r, target_peak=0.52, cutoff_hz=2200.0)

    # 7. love.wav — cozy warm feline purr-chirp + soft rising heart triad (E5 -> G#5 -> B5)
    l, r = make_buffer(0.58)
    add_purr_chirp(l, r, 0.00, 0.24, 460.0, 740.0, 0.30, purr_hz=24.0)
    add_kalimba(l, r, 0.065, 0.32, 659.25, 0.42, pan=-0.15, decay=7.5)   # E5
    add_kalimba(l, r, 0.15, 0.34, 830.61, 0.44, pan=0.12, decay=7.2)     # G#5
    add_kalimba(l, r, 0.235, 0.32, 987.77, 0.38, pan=0.0, decay=6.8)     # B5
    write_wav(os.path.join(out_dir, "love.wav"), l, r, target_peak=0.54, cutoff_hz=2700.0)


if __name__ == "__main__":
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    target = os.path.join(root, "Resources", "sounds")
    generate_all(target)
    print(f"Generated 7 softened original NotchCat WAV sounds in {target}")

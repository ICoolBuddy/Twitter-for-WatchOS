#!/usr/bin/env python3
"""Check that exported CI screenshots have the appearance their names promise.

Usage: python3 scripts/check_shots.py <shots-dir>

The iPhone UI tests name screenshots `...-light.png`, `...-dark.png`,
`...-axl.png` and `...-axxl.png`. Xcode's `XCUIDevice.shared.appearance` is
ignored under `xcodebuild` on newer iOS (Apple Developer Forums thread 812656),
so the UI tests also pass `-PerchAppearance` and the app forces the color scheme
in DEBUG. This script is the guard that the dark shots really are dark.

Pure standard library (zlib + struct) so it runs on the CI runner without Pillow.
Exits non-zero when a shot is mislabeled: a `-dark` shot that is light, a
`-light` shot that is dark, or a light/dark pair that is too close together.
"""
import glob
import os
import struct
import sys
import zlib

DARK_MAX_MEAN = 160.0   # dark system background is ~0-35; the bug shots were 238-252
LIGHT_MIN_MEAN = 160.0  # light system background is ~242-255
MIN_PAIR_GAP = 40.0     # a real dark/light pair differs by far more than this

# Shots whose appearance does not follow the mode or whose content is third-party:
# the welcome sky gradient and the black gallery look the same in both modes, and the
# login sheet mostly shows x.com's own page.
EXEMPT_LIGHT_PREFIXES = ("00-welcome", "35-gallery", "45-logged-out", "57-welcome")
EXEMPT_ALL_PREFIXES = ("01-login",)


def png_mean_luminance(path):
    """Average 0-255 luminance of an 8-bit non-interlaced PNG, or None if unsupported."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    pos = 8
    width = height = bit_depth = color_type = interlace = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            width, height, bit_depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", body[:13])
        elif kind == b"IDAT":
            idat.extend(body)
        elif kind == b"IEND":
            break
    if bit_depth != 8 or interlace != 0:
        return None
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(color_type)
    if channels is None:
        return None
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    prev = bytearray(stride)
    total = 0
    count = 0
    p = 0
    for _ in range(height):
        ftype = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        if ftype == 1:      # Sub
            for x in range(channels, stride):
                line[x] = (line[x] + line[x - channels]) & 255
        elif ftype == 2:    # Up
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif ftype == 3:    # Average
            for x in range(stride):
                left = line[x - channels] if x >= channels else 0
                line[x] = (line[x] + ((left + prev[x]) >> 1)) & 255
        elif ftype == 4:    # Paeth
            for x in range(stride):
                a = line[x - channels] if x >= channels else 0
                b = prev[x]
                c = prev[x - channels] if x >= channels else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        elif ftype != 0:
            return None
        # Sample every 2nd pixel in both directions: enough for a mean, fast on CI.
        if channels == 1:
            step = 2
            row = line[::step]
            total += sum(row)
            count += len(row)
        elif channels == 2:
            # Grey + alpha: sample grey every 2nd pixel.
            step = 2 * channels
            row = line[::step]
            total += sum(row)
            count += len(row)
        else:
            step = 2 * channels
            sample = line[::step]
            # Approximate luminance from R and G and B (0.2126 R + 0.7152 G + 0.0722 B).
            n = len(sample) // channels
            for i in range(0, n * channels, channels):
                total += int(0.2126 * sample[i] + 0.7152 * sample[i + 1] + 0.0722 * sample[i + 2])
            count += n
        prev = line
    if count == 0:
        return None
    return total / count


def main(argv):
    if len(argv) != 2:
        print("usage: check_shots.py <shots-dir>", file=sys.stderr)
        return 2
    shots_dir = argv[1]
    files = sorted(glob.glob(os.path.join(shots_dir, "*.png")))
    if not files:
        print(f"no PNG files in {shots_dir}", file=sys.stderr)
        return 1
    means = {}
    skipped = []
    for path in files:
        mean = png_mean_luminance(path)
        name = os.path.basename(path)
        if mean is None:
            skipped.append(name)
            continue
        means[name] = mean
        print(f"{mean:6.1f}  {name}")
    if skipped:
        print("skipped unsupported PNGs: " + ", ".join(skipped))
    problems = []
    for name, mean in means.items():
        stem = name[:-4]
        if stem.startswith(EXEMPT_ALL_PREFIXES):
            continue
        exempt_light = stem.startswith(EXEMPT_LIGHT_PREFIXES)
        if stem.endswith("-dark") and mean > DARK_MAX_MEAN:
            problems.append(f"{name}: labeled dark but mean luminance is {mean:.1f} (max {DARK_MAX_MEAN})")
        if stem.endswith("-light") and not exempt_light and mean < LIGHT_MIN_MEAN:
            problems.append(f"{name}: labeled light but mean luminance is {mean:.1f} (min {LIGHT_MIN_MEAN})")
        if stem.endswith("-dark") and not exempt_light:
            light_name = stem[:-len("dark")] + "light.png"
            if light_name in means and means[light_name] - mean < MIN_PAIR_GAP:
                problems.append(
                    f"{name}: only {means[light_name] - mean:.1f} below {light_name} (need {MIN_PAIR_GAP})")
    if problems:
        print("\nFAIL:", file=sys.stderr)
        for p in problems:
            print("  " + p, file=sys.stderr)
        return 1
    print(f"\nOK: {len(means)} screenshots have the appearance their names promise")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

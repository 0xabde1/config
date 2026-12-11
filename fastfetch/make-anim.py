#!/usr/bin/env python3
"""Convert a GIF into a Kitty-graphics animation escape stream for fastfetch.

Usage: make-anim.py <gif> <out> [rows] [cols] [pixel_width]   (cols 0 = from aspect ratio)

The output file is printed as-is by fastfetch (logo type "raw"). The terminal
(Ghostty >= 1.4) stores the frames and loops the animation by itself.
"""
import base64
import sys
import zlib

from PIL import Image, ImageChops

IMAGE_ID = 4242
CHUNK = 4096


def apc(keys: str, payload: bytes = b"") -> bytes:
    return b"\x1b_G" + keys.encode() + (b";" + payload if payload else b"") + b"\x1b\\"


def send(first_keys: str, cont_keys: str, rgba: bytes) -> bytes:
    data = base64.standard_b64encode(zlib.compress(rgba, 9))
    out = bytearray()
    chunks = [data[i:i + CHUNK] for i in range(0, len(data), CHUNK)]
    for n, chunk in enumerate(chunks):
        more = 0 if n == len(chunks) - 1 else 1
        keys = first_keys if n == 0 else cont_keys
        sep = "," if keys else ""
        out += apc(f"{keys}{sep}m={more}", chunk)
    return bytes(out)


def main() -> None:
    src, dst = sys.argv[1], sys.argv[2]
    rows = int(sys.argv[3]) if len(sys.argv) > 3 else 9
    cols = int(sys.argv[4]) if len(sys.argv) > 4 else 0
    width = int(sys.argv[5]) if len(sys.argv) > 5 else 400

    gif = Image.open(src)
    frames, gaps = [], []
    for index in range(gif.n_frames):
        gif.seek(index)
        frames.append(gif.convert("RGB"))
        gaps.append(max(int(gif.info.get("duration", 90)), 20))

    # Crop to the area that is ever lit, so the black margins don't eat columns.
    lit = None
    for frame in frames:
        mask = frame.convert("L").point(lambda v: 255 if v > 24 else 0)
        lit = mask if lit is None else ImageChops.lighter(lit, mask)
    box = lit.getbbox() or (0, 0, gif.width, gif.height)

    cell_ratio = 8 / 17  # cell width / height in Ghostty with the current font
    aspect = (box[2] - box[0]) / (box[3] - box[1])
    cols = cols or round(rows * aspect / cell_ratio)
    height = round(width / aspect)
    out = bytearray()

    for index, frame in enumerate(frames):
        rgb = frame.crop(box).resize((width, height), Image.LANCZOS)
        # Background becomes fully transparent: alpha is the brightness above
        # the background level (the GIF's top-left pixel), stretched to 0..255.
        r, g, b = rgb.split()
        floor = max(frames[0].getpixel((0, 0))) + 8
        alpha = ImageChops.lighter(ImageChops.lighter(r, g), b).point(
            lambda v: max(0, min(255, (v - floor) * 255 // (255 - floor))))
        rgba = Image.merge("RGBA", (r, g, b, alpha)).tobytes()
        gap = gaps[index]
        size = f"f=32,o=z,s={width},v={height}"
        if index == 0:
            # Transmit + display in a cols x rows cell box. The cursor ends on the
            # image's last row, which is what fastfetch's "raw" logo type expects.
            out += send(f"a=T,i={IMAGE_ID},q=2,c={cols},r={rows},{size}", "", rgba)
            out += apc(f"a=a,i={IMAGE_ID},q=2,r=1,z={gap}")
        else:
            # X=1: replace pixels instead of blending over the previous frame.
            out += send(f"a=f,i={IMAGE_ID},q=2,X=1,z={gap},{size}", "a=f", rgba)

    # s=3: run and loop, v=1: loop forever.
    out += apc(f"a=a,i={IMAGE_ID},q=2,s=3,v=1")

    with open(dst, "wb") as fh:
        fh.write(out)
    print(f"{gif.n_frames} frames, crop {box}, {cols}x{rows} cells, {width}x{height}px, {len(out) / 1024:.0f} KiB -> {dst}")


if __name__ == "__main__":
    main()

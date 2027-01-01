#!/usr/bin/env python3
"""Generate isolated browser and lossless image inspection fixtures."""

import argparse
import os
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path


def png_chunk(kind: bytes, payload: bytes) -> bytes:
    body = kind + payload
    return struct.pack(">I", len(payload)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)


def pixel(x: int, y: int, width: int, height: int, transparent: bool,
          pattern: str = "combined") -> bytes:
    checker = (x + y) & 1 == 0
    corner = ((x < 32 or x >= width - 32) and (y < 32 or y >= height - 32))
    if pattern == "checkerboard":
        shade = 255 if checker else 0
        color = (shade, shade, shade)
    elif pattern == "horizontal-lines":
        color = (24, 80, 240) if y % 2 == 0 else (240, 210, 32)
    elif pattern == "vertical-lines":
        color = (24, 80, 240) if x % 2 == 0 else (240, 210, 32)
    elif corner:
        color = (255 if x < width // 2 else 0, 255 if y < height // 2 else 0, 255)
    elif x % 100 == 0 or y % 100 == 0:
        color = (255, 32, 32)
    elif x % 2 == 0:
        shade = 255 if checker else 0
        color = (shade, shade, shade)
    else:
        color = ((x // 8) & 0xFF, (y // 8) & 0xFF, 220 if checker else 24)
    alpha = 96 if transparent and ((x // 32 + y // 32) & 1) == 0 else 255
    return bytes((*color, alpha))


def write_png(path: Path, width: int, height: int, transparent: bool = False,
              pattern: str = "combined") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    compressor = zlib.compressobj(level=6)
    with path.open("wb") as output:
        output.write(b"\x89PNG\r\n\x1a\n")
        output.write(png_chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
        for y in range(height):
            row = bytearray([0])
            row.extend(b"".join(pixel(x, y, width, height, transparent, pattern) for x in range(width)))
            compressed = compressor.compress(row)
            if compressed:
                output.write(png_chunk(b"IDAT", compressed))
        compressed = compressor.flush()
        if compressed:
            output.write(png_chunk(b"IDAT", compressed))
        output.write(png_chunk(b"IEND", b""))


def write_oriented_tiff(path: Path, width: int, height: int, orientation: int) -> None:
    # Minimal uncompressed RGB TIFF with an explicit Orientation tag.
    path.parent.mkdir(parents=True, exist_ok=True)
    entry_count = 11
    bits_offset = 8 + 2 + entry_count * 12 + 4
    pixel_offset = bits_offset + 6
    entries = [
        (256, 4, 1, width),
        (257, 4, 1, height),
        (258, 3, 3, bits_offset),
        (259, 3, 1, 1),
        (262, 3, 1, 2),
        (273, 4, 1, pixel_offset),
        (274, 3, 1, orientation),
        (277, 3, 1, 3),
        (278, 4, 1, height),
        (279, 4, 1, width * height * 3),
        (284, 3, 1, 1),
    ]
    with path.open("wb") as output:
        output.write(b"II" + struct.pack("<HIH", 42, 8, entry_count))
        for tag, field_type, count, value in entries:
            if field_type == 3 and count == 1:
                output.write(struct.pack("<HHI", tag, field_type, count))
                output.write(struct.pack("<H", value) + b"\0\0")
            else:
                output.write(struct.pack("<HHII", tag, field_type, count, value))
        output.write(struct.pack("<I", 0))
        output.write(struct.pack("<HHH", 8, 8, 8))
        for y in range(height):
            row = bytearray()
            for x in range(width):
                row.extend(pixel(x, y, width, height, False)[:3])
            output.write(row)


def exif_orientation_payload(orientation: int) -> bytes:
    # TIFF IFD0 containing the standard Orientation tag (274).
    tiff = (b"II" + struct.pack("<HIH", 42, 8, 1) + struct.pack("<HHI", 274, 3, 1) +
            struct.pack("<H", orientation) + b"\0\0" + struct.pack("<I", 0))
    return b"Exif\0\0" + tiff


def jpeg_orientation(path: Path) -> int | None:
    data = path.read_bytes()
    if not data.startswith(b"\xff\xd8"):
        return None
    offset = 2
    while offset + 4 <= len(data):
        if data[offset] != 0xFF:
            return None
        marker = data[offset + 1]
        if marker in (0xDA, 0xD9):
            return None
        length = struct.unpack_from(">H", data, offset + 2)[0]
        payload = data[offset + 4:offset + 2 + length]
        if marker == 0xE1 and payload.startswith(b"Exif\0\0"):
            tiff = payload[6:]
            byte_order = "<" if tiff[:2] == b"II" else ">" if tiff[:2] == b"MM" else None
            if byte_order is None:
                return None
            ifd_offset = struct.unpack_from(byte_order + "I", tiff, 4)[0]
            count = struct.unpack_from(byte_order + "H", tiff, ifd_offset)[0]
            for index in range(count):
                entry = ifd_offset + 2 + index * 12
                tag, field_type, values = struct.unpack_from(byte_order + "HHI", tiff, entry)
                if tag == 274 and field_type == 3 and values == 1:
                    return struct.unpack_from(byte_order + "H", tiff, entry + 8)[0]
            return None
        offset += 2 + length
    return None


def remove_jpeg_app1_segments(data: bytes) -> bytes:
    if not data.startswith(b"\xff\xd8"):
        raise RuntimeError("Expected a JPEG stream from sips")
    output = bytearray(data[:2])
    offset = 2
    while offset + 4 <= len(data):
        if data[offset] != 0xFF:
            raise RuntimeError("Malformed JPEG marker stream")
        marker = data[offset + 1]
        if marker == 0xDA:
            output.extend(data[offset:])
            return bytes(output)
        length = struct.unpack_from(">H", data, offset + 2)[0]
        end = offset + 2 + length
        if end > len(data):
            raise RuntimeError("Malformed JPEG segment length")
        if marker != 0xE1:
            output.extend(data[offset:end])
        offset = end
    raise RuntimeError("JPEG stream did not contain image data")


def write_oriented_jpeg(path: Path, width: int, height: int, orientation: int) -> None:
    # sips supplies the JPEG encoding; a small EXIF APP1 segment gives it a
    # controlled orientation without using a third-party image package.
    with tempfile.TemporaryDirectory(dir=path.parent) as temporary:
        source = Path(temporary) / "orientation-source.tiff"
        write_oriented_tiff(source, width, height, orientation=1)
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "100",
                        str(source), "--out", str(path)], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    payload = exif_orientation_payload(orientation)
    segment = b"\xff\xe1" + struct.pack(">H", len(payload) + 2) + payload
    encoded = remove_jpeg_app1_segments(path.read_bytes())
    path.write_bytes(encoded[:2] + segment + encoded[2:])
    if jpeg_orientation(path) != orientation:
        raise RuntimeError("Could not validate EXIF orientation on the JPEG reference")


def write_directory(parent: Path, name: str, entry_count: int) -> None:
    directory = parent / name
    directory.mkdir()
    epoch = 1_700_000_000
    for index in range(entry_count):
        if index % 20 == 0:
            (directory / f"folder-{index:05d}").mkdir()
            continue
        suffix = "-åäö-雪" if index % 97 == 0 else ""
        path = directory / f"item-{index:05d}{suffix}.dat"
        count = 32 + (index % 8) * 64
        path.write_bytes(bytes((offset + index) & 0xFF for offset in range(count)))
        os.utime(path, (epoch + index % 86_400, epoch + index % 86_400))


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path, help="new, isolated output directory")
    parser.add_argument("--include-large-images", action="store_true",
                        help="also generate 6000x4000 and 10000x8000 PNG references")
    arguments = parser.parse_args()
    destination = arguments.destination.expanduser().resolve()
    if destination.exists():
        raise SystemExit(f"Destination already exists: {destination}")
    destination.mkdir(parents=True)
    write_directory(destination, "directory-small-100", 100)
    write_directory(destination, "directory-medium-1000", 1_000)
    write_directory(destination, "directory-large-20000", 20_000)
    images = destination / "images"
    write_png(images / "reference-small.png", 640, 480)
    write_png(images / "reference-viewport.png", 1920, 1080)
    write_png(images / "reference-portrait.png", 600, 900)
    write_png(images / "reference-checkerboard-1px.png", 256, 256, pattern="checkerboard")
    write_png(images / "reference-horizontal-lines-1px.png", 256, 256, pattern="horizontal-lines")
    write_png(images / "reference-vertical-lines-1px.png", 256, 256, pattern="vertical-lines")
    write_oriented_tiff(images / "reference-orientation-6.tiff", 800, 600, orientation=6)
    write_oriented_jpeg(images / "reference-dedicated-orientation-6.jpg", 800, 600, orientation=6)
    write_png(images / "reference-transparent.png", 1200, 800, transparent=True)
    if arguments.include_large_images:
        write_png(images / "reference-photo-6000x4000.png", 6_000, 4_000)
        write_png(images / "reference-photo-10000x8000.png", 10_000, 8_000)
    print(f"Generated deterministic reference resources at {destination}")


if __name__ == "__main__":
    main()

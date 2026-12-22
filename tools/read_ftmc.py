#!/usr/bin/env python3
"""Read FitTrack motion chunks (.ftmc). Standard library only.

Usage:
    python3 tools/read_ftmc.py <chunk.ftmc> [--sha256 <hex>] [--csv out.csv]

Format (see SensorCapture/SensorChunk.swift): raw DEFLATE stream; inside, little-endian
"FTMC" | u16 version | u16 scalars per sample (13) | u32 count, then per sample
f64 timestamp + 13 x f32 (user_accel xyz, gravity xyz, gyro xyz, attitude wxyz).
"""
import argparse
import csv
import hashlib
import struct
import sys
import zlib

CHANNELS = [
    "user_accel_x", "user_accel_y", "user_accel_z",
    "gravity_x", "gravity_y", "gravity_z",
    "gyro_x", "gyro_y", "gyro_z",
    "attitude_w", "attitude_x", "attitude_y", "attitude_z",
]


def read_chunk(data: bytes):
    raw = zlib.decompress(data, -15)
    magic, version, scalars, count = struct.unpack_from("<4sHHI", raw, 0)
    if magic != b"FTMC":
        raise ValueError("not an FTMC chunk")
    if version != 1 or scalars != len(CHANNELS):
        raise ValueError(f"unsupported chunk: version {version}, {scalars} scalars")
    record = struct.Struct("<d" + "f" * scalars)
    expected = 12 + count * record.size
    if len(raw) != expected:
        raise ValueError(f"truncated: {len(raw)} bytes, expected {expected}")
    return [record.unpack_from(raw, 12 + i * record.size) for i in range(count)]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("chunk")
    parser.add_argument("--sha256", help="expected checksum from sensor_chunk.sha256")
    parser.add_argument("--csv", help="write samples to this CSV file")
    args = parser.parse_args()

    with open(args.chunk, "rb") as f:
        data = f.read()
    if args.sha256 and hashlib.sha256(data).hexdigest() != args.sha256.lower():
        print("checksum mismatch", file=sys.stderr)
        return 1
    samples = read_chunk(data)
    if samples:
        span = samples[-1][0] - samples[0][0]
        rate = (len(samples) - 1) / span if span > 0 else 0
        print(f"{len(samples)} samples, {span:.2f} s, {rate:.1f} Hz delivered")
    if args.csv:
        with open(args.csv, "w", newline="") as f:
            writer = csv.writer(f)
            writer.writerow(["timestamp"] + CHANNELS)
            writer.writerows(samples)
    return 0


if __name__ == "__main__":
    sys.exit(main())

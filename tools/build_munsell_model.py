"""Build the portable Munsell chromaticity knot table and its manifest."""
from __future__ import annotations

import hashlib
from importlib.metadata import version
from pathlib import Path
import json
import struct
import zlib

import colour
from colour.notation import munsell
from colour.notation.datasets.munsell import all as renotation
import numpy as np

SOURCE = Path(renotation.__file__)
SOURCE_SHA256 = "934edacc4c8d13644ef788654c3bab61d06bd3469bff2e13582f1d4a2aaf48e5"
HUE_FAMILIES = ("R", "YR", "Y", "GY", "G", "BG", "B", "PB", "P", "RP")
HUE_SAMPLES = 200
VALUE_PLANES = (0.2, 0.4, 0.6, 0.8, *range(1, 10))


def hue_parts(hue):
    hue = hue % 100
    family = int(hue // 10)
    local_hue = hue - family * 10
    if local_hue == 0:
        local_hue, family = 10, (family - 1) % 10
    return local_hue, HUE_FAMILIES[family]


def hue_number(notation):
    digits = len(notation.rstrip("RYGBP"))
    return (HUE_FAMILIES.index(notation[digits:]) * 10 + float(notation[:digits])) % 100


def make_model():
    if version("colour-science") != "0.4.6" or colour.__version__ != "0.4.6":
        raise RuntimeError("Install the versions in tools/requirements.lock.")
    if hashlib.sha256(SOURCE.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise RuntimeError("The packaged Colour renotation data do not match the pinned source.")
    points = {
        (hue_number(hue), value, int(chroma)): xyY[:2]
        for (hue, value, chroma), xyY in renotation.MUNSELL_COLOURS_ALL
    }
    yield struct.pack("<8sHH", b"MPSXY01", HUE_SAMPLES, len(VALUE_PLANES))
    for value in VALUE_PLANES:
        yield struct.pack("<d", value)
        for index in range(HUE_SAMPLES):
            hue = index * 100 / HUE_SAMPLES
            left = hue - hue % 2.5
            right = left if hue == left else (left + 2.5) % 100
            local_hue, family = hue_parts(hue)
            code = munsell.MUNSELL_HUE_LETTER_CODES[family]
            row = bytearray()
            for chroma in range(2, 51, 2):
                xy_left = points.get((left, value, chroma))
                xy_right = points.get((right, value, chroma))
                if xy_left is None or xy_right is None:
                    break
                if left == right:
                    xy = xy_left
                elif value < 1:
                    xy = xy_left + (xy_right - xy_left) * ((hue - left) / 2.5)
                else:
                    xy = munsell.xy_from_renotation_ovoid((local_hue, value, chroma, code))
                if not np.isfinite(xy).all():
                    break
                row.extend(struct.pack("<ii", *(round(float(axis) * 100_000_000) for axis in xy)))
            yield bytes((len(row) // 8,))
            yield row


def main():
    root = Path(__file__).resolve().parents[1]
    output = root / "data"
    output.mkdir(exist_ok=True)
    payload = b"".join(make_model())
    crc = zlib.crc32(payload)
    model = payload + struct.pack("<I", crc)
    digest = hashlib.sha256(model).hexdigest()
    manifest = {
        "modelFormat": "mps-xy-knots-1",
        "modelBytes": len(model),
        "modelSha256": digest,
        "modelCrc32": f"{crc:08x}",
        "sourceSha256": SOURCE_SHA256,
        "sourceUrl": "https://github.com/colour-science/colour/blob/v0.4.6/colour/notation/datasets/munsell/all.py",
        "sourceLicense": "BSD-3-Clause",
        "illuminant": "CIE Illuminant C, CIE 1931 2 Degree, Bradford-adapted to D65 for sRGB",
        "generator": {
            "algorithm": "munsell-occupancy-vector",
            "algorithmVersion": 1,
            "datasetId": "munsell-renotation-1943",
            "datasetBuildId": f"sha256:{digest}",
        },
    }
    (output / "munsell-model.bin").write_bytes(model)
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"Munsell model: {len(model):,} bytes, SHA-256 {digest}")


if __name__ == "__main__":
    main()
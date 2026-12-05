"""Development-only 1943 renotation and occupancy-vector ramp reference."""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
import math

import colour
from colour.notation.datasets.munsell import all as renotation
import numpy as np
from scipy.optimize import brentq, minimize_scalar

from build_munsell_model import hue_number, hue_parts

C = np.array([0.31006, 0.31616])
D65 = np.array([0.3127, 0.329])
SRGB = colour.RGB_COLOURSPACES["sRGB"]
RGB_TO_XYZ = colour.normalised_primary_matrix(SRGB.primaries, D65)
XYZ_TO_RGB = np.linalg.inv(RGB_TO_XYZ)
D65_TO_C = colour.adaptation.matrix_chromatic_adaptation_VonKries(
    colour.xy_to_XYZ(D65), colour.xy_to_XYZ(C), "Bradford"
)
C_TO_D65 = np.linalg.inv(D65_TO_C)
DARK_PLANES = (0, 0.2, 0.4, 0.6, 0.8, 1)
DARK_POINTS = {
    (hue_number(hue), value, chroma): xyY[:2]
    for (hue, value, chroma), xyY in renotation.MUNSELL_COLOURS_ALL
    if value <= 1
}
GAMUT_TOLERANCE = 1e-8


def luminance(value):
    return float(colour.colorimetry.luminance_ASTMD1535(value)) / 100


def decode(rgb):
    return colour.cctf_decoding([int(rgb[i : i + 2], 16) / 255 for i in (1, 3, 5)], "sRGB")


def encode(linear):
    if not np.all((-GAMUT_TOLERANCE <= linear) & (linear <= 1 + GAMUT_TOLERANCE)):
        raise ValueError("Cannot encode out-of-gamut channels.")
    encoded = colour.cctf_encoding(np.clip(linear, 0, 1), "sRGB")
    return "#" + "".join(f"{int(channel * 255 + 0.5):02X}" for channel in encoded)


def oklab(linear):
    return colour.XYZ_to_Oklab(RGB_TO_XYZ @ linear)


def dark_xy(hue, value, chroma):
    """The public Centore function starts above V=1. Use the source's dark planes."""
    high = next(i for i, plane in enumerate(DARK_PLANES) if plane >= value)
    low = max(0, high - 1)
    v0, v1 = DARK_PLANES[low], DARK_PLANES[high]
    h0 = hue - hue % 2.5
    h1 = (h0 + 2.5) % 100
    c0 = 2 * math.floor(chroma / 2)
    c1 = c0 + 2

    def point(h, v, c):
        if not v or not c:
            return C
        return DARK_POINTS[(h, v, c)]

    def blend(a, b, t, lookup):
        if t <= 1e-12:
            return lookup(a)
        if t >= 1 - 1e-12:
            return lookup(b)
        return (1 - t) * lookup(a) + t * lookup(b)

    def at_value(v):
        return blend(h0, h1, (hue - h0) / 2.5, lambda h: blend(
            c0, c1, (chroma - c0) / 2, lambda c: point(h, v, c)
        ))

    y0, y1 = luminance(v0), luminance(v1)
    return blend(v0, v1, (luminance(value) - y0) / (y1 - y0) if y0 != y1 else 0, at_value)


@lru_cache(maxsize=8192)
def reference_linear(hue, value, chroma):
    """Evaluate absolute HVC. A missing or non-displayable point returns None."""
    y_relative = luminance(value)
    if hue is None or chroma == 0 or value in (0, 10):
        return np.full(3, y_relative)

    hue %= 100
    try:
        if value < 1:
            xy = dark_xy(hue, value, chroma)
        else:
            local_hue, family = hue_parts(hue)
            # Pass the public converter a Colorlab notation, including 10RP at the seam.
            xy = colour.munsell_colour_to_xyY(f"{local_hue:.12g}{family} {value:.12g}/{chroma:.12g}")[:2]
    except (AssertionError, KeyError, ValueError):
        return None
    if not np.isfinite(xy).all() or xy[0] < 0 or xy[1] <= 0 or sum(xy) > 1:
        return None
    xyz_c = colour.xyY_to_XYZ([*xy, y_relative])
    linear = XYZ_TO_RGB @ C_TO_D65 @ xyz_c
    if np.all((-GAMUT_TOLERANCE <= linear) & (linear <= 1 + GAMUT_TOLERANCE)):
        return linear
    return None


@lru_cache(maxsize=8192)
def max_chroma(hue, value):
    if hue is None or value in (0, 10):
        return 0
    for upper in range(2, 51, 2):
        if reference_linear(hue, value, upper) is not None:
            continue
        low, high = upper - 2, upper
        for _ in range(23):
            mid = (low + high) / 2
            if reference_linear(hue, value, mid) is None:
                high = mid
            else:
                low = mid
        return low
    return 50


@dataclass(frozen=True)
class HVC:
    hue: float | None
    value: float
    chroma: float
    occupancy: float
    error: float


@lru_cache(maxsize=1024)
def from_rgb(rgb):
    """Numerically invert at the exact illuminant-C luminance, using OKLab error."""
    linear = decode(rgb)
    if np.ptp(linear) == 0:
        value = brentq(lambda v: luminance(v) - float(linear[0]), 0, 10)
        return HVC(None, value, 0, 0, 0)
    target_lab = oklab(linear)
    xyz = D65_TO_C @ RGB_TO_XYZ @ linear
    value = brentq(lambda v: luminance(v) - xyz[1], 0, 10)

    def closest_at_hue(hue):
        hue %= 100
        bound = max_chroma(hue, value)

        def error(chroma):
            candidate = reference_linear(hue, value, chroma)
            if candidate is None:
                return math.inf
            delta = oklab(candidate) - target_lab
            return float(delta @ delta)

        candidates = [(error(0), 0), (error(bound), bound)]
        if bound > 1e-8:
            fit = minimize_scalar(error, bounds=(0, bound), method="bounded", options={"xatol": 1e-6})
            candidates.append((fit.fun, fit.x))
        loss, chroma = min(candidates)
        return loss, hue, chroma, bound

    best = min(closest_at_hue(hue) for hue in range(0, 100, 10))
    step = 5.0
    for _ in range(11):
        best = min(best, closest_at_hue(best[1] - step), closest_at_hue(best[1] + step))
        step /= 2
    error, hue, chroma, bound = best
    return HVC(hue if chroma else None, value, chroma, chroma / bound if bound else 0, math.sqrt(error))


def influence(base, target, settings, fraction):
    def vector(hvc):
        if hvc.hue is None:
            return 0j
        angle = math.tau * hvc.hue / 100
        return hvc.occupancy * complex(math.cos(angle), math.sin(angle))

    t = fraction ** settings["curve"]
    pull = settings["influence"] * t
    p = (1 - pull) * vector(base) + pull * vector(target)
    q = min(1, abs(p) * (1 + (settings["chromaMultiplier"] - 1) * t))
    if q < 1e-8:
        return None, 0
    return (math.atan2(p.imag, p.real) * 100 / math.tau) % 100, q


def generate(material, lighting, settings):
    base_rgb = material["baseRgb"]
    base = from_rgb(base_rgb)
    manual = material.get("manualShades", {})
    shades = {0: base_rgb}
    omitted = []
    for side, sign, target_key in (("shadow", -1, "dark"), ("highlight", 1, "light")):
        options = settings[side]
        count = options["count"]
        if not count:
            continue
        room = max(0, base.value - 0.05 if sign == -1 else 9.95 - base.value)
        step = min(options["valueStep"], room / count)
        target = from_rgb(lighting[target_key])
        previous = float((D65_TO_C @ RGB_TO_XYZ @ decode(base_rgb))[1])
        for i in range(1, count + 1):
            offset = sign * i
            if str(offset) in manual:
                shades[offset] = manual[str(offset)]
                continue
            if step:
                hue, q = influence(base, target, options, i / count)
                value = base.value + sign * i * step
                rgb = encode(reference_linear(hue, value, q * max_chroma(hue, value)))
                actual = float((D65_TO_C @ RGB_TO_XYZ @ decode(rgb))[1])
                if (actual - previous) * sign > 1e-12:
                    shades[offset], previous = rgb, actual
                    continue
            omitted.append(offset)
    return {
        "shades": [{"offset": offset, "rgb": shades[offset]} for offset in sorted(shades)],
        "omitted": omitted,
    }
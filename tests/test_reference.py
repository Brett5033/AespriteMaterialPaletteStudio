"""Independent Python checks for the pinned reference and generation policy."""
import math
from pathlib import Path
import sys
import unittest

import colour
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))

from build_munsell_model import hue_number, hue_parts
from reference_generator import (
    C_TO_D65, D65_TO_C, HVC, decode, encode, from_rgb, generate,
    influence, luminance, max_chroma, reference_linear,
)


class ReferenceTests(unittest.TestCase):
    def test_hue_notation(self):
        for name, hue in (("5R", 5), ("10R", 10), ("5YR", 15), ("10RP", 0)):
            self.assertEqual(hue_number(name), hue)
            local, family = hue_parts(hue)
            self.assertEqual(f"{local:g}{family}", name)
        a = reference_linear(0.001, 5.3, 3)
        b = reference_linear(99.999, 5.3, 3)
        np.testing.assert_allclose(a, b, atol=1e-4)

    def test_renotation_and_luminance(self):
        example = colour.munsell_colour_to_xyY("4.2YR 8.1/5.3")
        np.testing.assert_allclose(example, [0.3873694, 0.3575165, 0.59362], atol=2e-6)
        np.testing.assert_allclose(luminance(8.1), example[2], atol=2e-6)
        self.assertAlmostEqual(luminance(0), 0)
        self.assertAlmostEqual(luminance(10), 1)
        self.assertAlmostEqual(luminance(4.08244375), 0.122363426)

    def test_adaptation(self):
        np.testing.assert_allclose(D65_TO_C @ C_TO_D65, np.identity(3), atol=1e-12)
        for rgb in ("#000000", "#808080", "#FFFFFF"):
            hvc = from_rgb(rgb)
            self.assertIsNone(hvc.hue)
            self.assertEqual(hvc.chroma, 0)
            self.assertEqual(encode(reference_linear(hvc.hue, hvc.value, hvc.chroma)), rgb)
        self.assertEqual(encode(decode("#128FB4")), "#128FB4")

    def test_envelope_varies(self):
        for hue in (5, 25, 45, 65):
            self.assertNotAlmostEqual(max_chroma(hue, 2.3), max_chroma(hue, 9.4))
            max_at_middle = max_chroma(hue, 5.3)
            self.assertGreater(max_at_middle, 0)
            self.assertIsNotNone(reference_linear(hue, 5.3, max_at_middle))
            self.assertIsNone(reference_linear(hue, 5.3, max_at_middle + 0.001))

    def test_vector_influence(self):
        base = HVC(5, 3, 2, 0.8, 0)
        complement = HVC(55, 9, 2, 0.8, 0)
        neutral = HVC(None, 5, 0, 0, 0)
        settings = dict(curve=1.5, chromaMultiplier=1)
        for target, pull, hue, q in ((complement, 0, 5, 0.8), (complement, 1, 55, 0.8),
                                      (complement, 0.5, None, 0), (neutral, 0.5, 5, 0.4)):
            actual_hue, actual_q = influence(base, target, settings | {"influence": pull}, 1)
            self.assertEqual(actual_hue is None, hue is None)
            if hue is not None:
                self.assertTrue(math.isclose(actual_hue, hue))
            self.assertAlmostEqual(actual_q, q)
        actual_hue, actual_q = influence(neutral, base, settings | {"influence": 0.5}, 1)
        self.assertAlmostEqual(actual_hue, 5)
        self.assertAlmostEqual(actual_q, 0.4)

    def test_preserves_base_and_manual_shades(self):
        options = dict(count=3, valueStep=0.85, influence=0.35, curve=1.5, chromaMultiplier=1)
        settings = {"shadow": options, "highlight": options | {"count": 2}}
        result = generate({"baseRgb": "#808080", "manualShades": {"-1": "#030103"}},
                          {"dark": "#283B52", "light": "#EEEEEE"}, settings)
        shades = {shade["offset"]: shade["rgb"] for shade in result["shades"]}
        self.assertEqual(shades[0], "#808080")
        self.assertEqual(shades[-1], "#030103")
        self.assertEqual(set(shades), set(range(-3, 3)))
        base_only = generate({"baseRgb": "#808080"}, {},
                             {"shadow": {"count": 0}, "highlight": {"count": 0}})
        self.assertEqual(base_only["shades"], [{"offset": 0, "rgb": "#808080"}])


if __name__ == "__main__":
    unittest.main()

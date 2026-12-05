# Munsell model and accuracy

Material Palette Studio uses the 1943 Munsell renotation in illuminant C with the CIE 1931 2° observer. Authored RGB, generated palette entries and PNG samples use 8-bit sRGB under D65. Bradford adaptation connects the two illuminants in both directions. The ASTM D1535 value-to-luminance polynomial supplies Y on a 0–1 scale. The model encodes sRGB once, rounding each output channel to the nearest byte with halves rounded up. The authored base and manual shades keep their original RGB bytes.

The hue coordinate runs over [0, 100) through R, YR, Y, GY, G, BG, B, PB, P and RP. For example, 5R = 5, 10R = 10, 5YR = 15 and 10RP = 0. A neutral has no hue.

## Data and rebuild

The release table is derived from the [Colour 0.4.6 Munsell renotation transcription](https://github.com/colour-science/colour/blob/v0.4.6/colour/notation/datasets/munsell/all.py), which carries a BSD-3-Clause notice. The build verifies the SHA-256 of that exact module. The binary distribution includes the [upstream license](../licenses/Colour-BSD-3-Clause.txt) with the generated data. The underlying 1943 renotation and extrapolated sample records are described by the [RIT Munsell Color Science Lab](https://www.rit.edu/science/munsell-color-science-lab-educational-resources).

Use Python 3.12 and the pinned dependencies to rebuild and verify the model.

```sh
python -m pip install -r tools/requirements.lock
python tools/build_munsell_model.py
python tools/make_color_fixtures.py
python tests/test_reference.py
aseprite -b --script /absolute/path/to/tests/test_color.lua
```

The 185,296-byte model stores 200 periodic hue samples at 0.5-unit intervals. It has 13 value planes at 0.2, 0.4, 0.6, 0.8 and integer values 1 through 9. Integer value planes use Colour's Centore interpolation at even chroma knots. Dark planes use the extra published renotation samples with linear hue interpolation. Black and white are neutral endpoints. Interpolation in the value direction is linear in ASTM luminance. The runtime uses only chroma knots shared by all contributing rows, which keeps the interpolation inside recorded data coverage. It rejects physically invalid xy and stops at the first exit from the sRGB gamut. Extrapolated renotation records support interpolation, and the resulting model makes no claim that all accepted points correspond to realizable physical surfaces.

The binary starts with `MPSXY01\0`, two little-endian unsigned 16-bit counts and a sequence of value planes. Each plane has a little-endian float64 value and one row per hue, starting at hue zero. Each row has an unsigned 8-bit count followed by little-endian signed 32-bit xy pairs in 10⁻⁸ units, for chroma 2, 4 and so on. The neutral knot is implicit. A little-endian CRC-32 of the preceding bytes closes the file. The accompanying manifest records the table's CRC-32 and SHA-256 and the pinned source SHA-256.

## Gamut and inverse conversion

The envelope scan starts at neutral chroma and checks through consecutive knots. It refines the first out-of-gamut interval at fixed hue and value. The only channel clamp is a floating-point tolerance of 10⁻⁸ before sRGB encoding. A shade's chroma is an occupancy fraction of that envelope. Shared light and dark RGB colors influence the shade's hue and occupancy vector. Their brightness does not affect the selected value step.

The RGB inverse holds illuminant-C luminance fixed, compares candidate hue rays after projecting and bounding chroma, and selects candidates by OKLab error with deterministic tie order. It flags a modeled RGB round-trip error above 0.0025 ΔE OK as approximate. An exact gray has a direct neutral inverse. Very saturated bright yellow and particular near-black colors can fall outside the shared model coverage. These colors retain their authored RGB and the preview diagnoses the approximation used for nearby shades.

## Validation

Measured with Aseprite 1.3.18.6, API 41, on Windows with an AMD Ryzen 7 7800X3D. Figures use continuous RGB in OKLab on its 0–1 scale and include colors near hue boundaries, near neutrals and at low values.

| Check | Samples | 95th percentile ΔE OK | Max ΔE OK |
| --- | ---: | ---: | ---: |
| Forward conversion against pinned Python reference | 1,500 | 0.000023 | 0.000186 |
| RGB inverse then forward, all sampled inputs | 1,268 | 0.000052 | 0.107183 |
| RGB inverse then forward, supported inputs | 1,261 | 0.000048 | 0.002001 |

The inverse test samples 1,000 deterministic RGB values, all 256 grays, the six primaries and secondaries, and six explicit near-black and near-white colors. It preserves the exact base in all 1,268 generated ramps and checks generated ordering and warning coverage. The seven inverse approximations in that run were `#FFFF00` (0.107183), `#010001` (0.020478), `#000100` (0.005171), `#010100` (0.004634), `#E0FF4E` (0.027611), `#F1FE41` (0.057186) and `#F3FF86` (0.035821). Set the test's Aseprite script parameter `rgb-report` to a CSV path to write the approximation report.

The pure Lua batch run measured 0.250 ms per six-color preview after base and lighting conversion caching, and 152.5 ms for 100 mixed-material previews. The tests include byte-exact golden ramps. Verification used the Windows host above.
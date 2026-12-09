# Material Palette Studio

Material Palette Studio authors sRGB material ramps in Aseprite. The generator
keeps the exact base RGB color, spaces shades by Munsell value, and uses the
project's dark and light colors to influence hue and chroma. The tool runs
offline in Lua and supports authoring with no sprite open.

## Install

Install [MaterialPaletteStudio-0.1.0.aseprite-extension](dist/MaterialPaletteStudio-0.1.0.aseprite-extension)
through **Edit > Preferences > Extensions > Add Extension**. In the color bar,
open **Palette Options > Open Material Palette Studio**, or use **File >
Material Palette Studio**. The scripts deployment opens the same window from
**File > Scripts > MaterialPaletteStudio**. The dialog stays open while you draw.

Tested on Aseprite 1.3.18.6 (Lua API 41). API 41 or newer is required. Aseprite
asks for disk permissions when scripts first read the bundled model, open a
project, or write a file. Allow the requested read or write access to use that
operation.

## Author a palette

1. Open a project or create one. [Workshop](examples/Workshop.palette-project.json)
   includes two materials and a locked shade.
2. Set **Dark** and **Light**. Use **Edit defaults** to adjust the inherited ramp
   settings. Each material starts with three shadows and two highlights.
3. Add a material and choose its **Base**, or use the foreground color. Drag
   **Light response** from **Matte** (0) to **Shiny** (100) to control how much
   the project lighting tints the ramp. **Tonal contrast** scales the shadow
   and highlight value steps together, from one-quarter at 0 to double at 100.
   Both sliders update the ramp as you drag and use the configured settings at
   50. **Edit ramp settings** has separate shadow and highlight contrast
   sliders with a live preview before you apply the changes. It also lets you
   enter exact value steps and tune
   each side's count, lighting influence, curve and chroma multiplier. A count
   can be zero through eight. **Reset to defaults** restores inheritance and
   centers both sliders.
4. Pick a swatch to use its color in the sprite editor. The shade selector also
   shows the signed offset, HEX and approximate Munsell HVC. Use **Lock shade** to
   set an exact RGB override. Locks for offsets outside the current shade count
   are retained and become active when that offset returns.
5. **Keep ramp** captures the selected preview. **Regenerate all** shows the
   saved and proposed ramps before **Keep all ramps** replaces the saved
   results. **Save** stores the project and its last kept ramps. A first save
   generates results for materials without a kept ramp.
6. **Append** or **Replace** can apply either the current ramp or master palette
   to an RGB sprite. Applying uses one undo action. Replacement requires
   confirmation. The master palette keeps every material swatch in library
   order, including shared colors. Each material gets a row sized to the
   project defaults, with black shadow padding and white highlight padding.
   Longer ramps widen the rows to fit. Included custom colors follow the
   material rows. Match the Aseprite color bar width to the column count shown
   in **Master preview** to see one row per material after **Replace**.
7. Use the ramp's **Export GPL** or the master's **Export** to write the current
   preview. The master supports GPL, RGB JSON and an exact, opaque PNG strip.
   The master GPL includes the column count.
   The PNG is one row, with one pixel per color from left to right, up to
   65,535 colors. Save and Apply leave published files alone. Export prompts
   before overwriting an existing file.

Project JSON stores definitions, material light response and tonal contrast,
signed shade locks, the model identity and kept ramp snapshots. Optional
`exportTargets` entries for `gpl`, `json` and `png` are relative to the project
file. The export dialog starts there and allows a different destination. Move
the project and its relative output directories together to carry the paths to
another checkout.

## Build and deploy

Python is for building releases, preprocessing data and running reference
tests. For the pinned color-model toolchain, use Python 3.12.

```console
python -m pip install -r tools/requirements.lock
python tools/build_munsell_model.py
python -m unittest discover -s tests -p test_reference.py
python tools/build_release.py
```

`build_release.py` validates the model SHA-256 and builds both archives in
`dist/`. Repeated builds from identical files produce the same archives.
Run it with `--sync <existing-scripts-checkout>` to copy the launcher and
runtime into an existing Git checkout for Aseprite scripts. The deployment
manifest records the release version, dataset build and hashes of the source
payload and deployed files. Sync checks for local edits to managed files before
updating. If a sync is interrupted, rerun the same build to finish copying it.

The scripts ZIP can also be extracted into a scripts folder. Keep the
`.material_palette_studio` directory next to `MaterialPaletteStudio.lua`.
The dot directory keeps support modules out of the Scripts menu. The runtime
does not use the source checkout or the working directory.

## Verification

Run these checks from the source repo with a local Aseprite executable.

```powershell
& $aseprite -b --script (Join-Path $PWD "tests/test_color.lua")
& $aseprite -b --script tests/test_project.lua
& $aseprite -b --script tests/test_export.lua
& $aseprite -b --script tests/test_aseprite_palette.lua
& $aseprite -b --script-param "root=$PWD" --script tests/benchmark.lua
```

`tests/test_release.lua` accepts `root`, `work` and `fixtures` script
parameters. Point `root` at the installed extension or at the deployed
`.material_palette_studio` folder. For the scripts case also pass the absolute
`launcher` path. Use an empty scratch directory for `work` and a copy of the
Workshop project directory for `fixtures`.

On Windows with a Ryzen 7 7800X3D and Aseprite 1.3.18.6, a cached six-color
preview took 0.16 ms median and 0.27 ms at the 95th percentile. Previewing 100
materials took 121 ms with uncached base colors and 18 ms with cached base
colors. See [Color model and validation](docs/color-model.md) for the
reference comparison, coverage and model limits.

## License

Material Palette Studio's code is available under the [MIT License](LICENSE).
The bundled Munsell model derives from Colour's renotation data and is
distributed under its [BSD-3-Clause license](licenses/Colour-BSD-3-Clause.txt).
Keep the applicable license notices with redistributed copies.

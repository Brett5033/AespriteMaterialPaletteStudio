"""Regenerate deterministic continuous reference points for the Lua tests."""
from __future__ import annotations

import csv
from pathlib import Path
import random

from reference_generator import reference_linear


def main():
    rng = random.Random(971343)
    target = Path(__file__).resolve().parents[1] / "tests" / "fixtures" / "forward.csv"
    target.parent.mkdir(parents=True, exist_ok=True)
    with target.open("w", newline="", encoding="ascii") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow(("hue", "value", "chroma", "r", "g", "b"))
        count = 0
        while count < 1500:
            hue = rng.uniform(0.001, 99.999)
            if count % 20 == 0:
                hue = rng.choice((0.005, 9.995, 10.005, 99.995))
            value = rng.uniform(1, 9.95)
            if count % 19 == 0:
                value = rng.uniform(0.05, 1)
            chroma = rng.uniform(0.005, 28)
            if count % 6 == 0:
                chroma = rng.uniform(0.005, 0.3)
            linear = reference_linear(hue, value, chroma)
            if linear is not None:
                writer.writerow(f"{x:.12g}" for x in (hue, value, chroma, *linear))
                count += 1


if __name__ == "__main__":
    main()
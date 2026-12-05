"""Build deterministic release archives and sync an existing scripts checkout."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ".material_palette_studio"
DEPLOYMENT_MANIFEST = f"{RUNTIME}/deployment.json"
LAUNCHER = "MaterialPaletteStudio.lua"


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def json_bytes(obj: dict) -> bytes:
    return (json.dumps(obj, indent=2, sort_keys=True) + "\n").encode()


def read_runtime() -> dict[str, bytes]:
    fixed = ("LICENSE", "runtime.lua", "data/manifest.json", "data/munsell-model.bin")
    paths = [ROOT / name for name in fixed]
    for directory in ("lib", "ui"):
        modules = sorted((ROOT / directory).rglob("*.lua"))
        if not modules:
            raise ValueError(f"No Lua modules in {directory}")
        paths.extend(modules)
    notices = sorted(path for path in (ROOT / "licenses").rglob("*") if path.is_file())
    if not notices:
        raise ValueError("Missing third-party model notices")
    paths.extend(notices)
    runtime = {path.relative_to(ROOT).as_posix(): path.read_bytes() for path in paths}
    manifest = json.loads(runtime["data/manifest.json"])
    model = runtime["data/munsell-model.bin"]
    if len(model) != manifest["modelBytes"] or sha256(model) != manifest["modelSha256"]:
        raise ValueError("The Munsell binary does not match data/manifest.json")
    return runtime


def release_payload() -> tuple[str, dict[str, bytes], dict[str, bytes]]:
    runtime = read_runtime()
    package = (ROOT / "package.json").read_bytes()
    version = json.loads(package)["version"]
    extension = {"package.json": package, "main.lua": (ROOT / "main.lua").read_bytes(), **runtime}
    deployment = {f"{RUNTIME}/{name}": contents for name, contents in runtime.items()}
    deployment[LAUNCHER] = (ROOT / LAUNCHER).read_bytes()
    files = {name: sha256(contents) for name, contents in deployment.items()}
    deployment[DEPLOYMENT_MANIFEST] = json_bytes({
        "version": version,
        "datasetBuildId": json.loads(runtime["data/manifest.json"])["generator"]["datasetBuildId"],
        "sourceTreeSha256": sha256(json_bytes({name: sha256(data) for name, data in {
            **extension, LAUNCHER: deployment[LAUNCHER],
        }.items()})),
        "files": files,
    })
    return version, extension, deployment


def zip_payload(path: Path, payload: dict[str, bytes], *, include_directories: bool = False) -> None:
    with ZipFile(path, "w") as archive:
        if include_directories:
            # Aseprite records entries from the archive for its uninstaller.
            directories = {
                parent.as_posix()
                for name in payload
                for parent in PurePosixPath(name).parents
                if parent != PurePosixPath(".")
            }
            for directory in sorted(directories):
                entry = ZipInfo(directory + "/", date_time=(1980, 1, 1, 0, 0, 0))
                entry.create_system = 3
                entry.external_attr = (0o40755 << 16) | 0x10
                archive.writestr(entry, b"")
        for name, data in sorted(payload.items()):
            entry = ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            archive.writestr(entry, data, ZIP_DEFLATED, compresslevel=9)


def deployment_path(root: Path, name: str) -> Path:
    member = PurePosixPath(name)
    is_launcher = name == LAUNCHER
    is_runtime_file = len(member.parts) > 1 and member.parts[0] == RUNTIME
    path = root / member
    allowed_root = root if is_launcher else root / RUNTIME
    if (
        not (is_launcher or is_runtime_file)
        or "\\" in name
        or ":" in name
        or ".." in member.parts
        or member.as_posix() != name
        or not path.resolve().is_relative_to(allowed_root)
    ):
        raise ValueError(f"Invalid deployment path: {name}")
    return path


def write_file(path: Path, data: bytes) -> None:
    if path.is_file() and path.read_bytes() == data:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
        temporary.write(data)
    temporary_path = Path(temporary.name)
    try:
        temporary_path.replace(path)
    finally:
        temporary_path.unlink(missing_ok=True)


def sync(root: Path, deployment: dict[str, bytes]) -> None:
    root = root.resolve(strict=True)
    if not (root / ".git").exists():
        raise ValueError("Select the root of an existing Git checkout for Aseprite scripts")
    manifest = deployment_path(root, DEPLOYMENT_MANIFEST)
    previous = json.loads(manifest.read_bytes())["files"] if manifest.is_file() else {}
    for name in sorted(set(previous) | (deployment.keys() - {DEPLOYMENT_MANIFEST})):
        path = deployment_path(root, name)
        if path.is_symlink():
            raise ValueError(f"Deployment file is a symbolic link: {path}")
        if path.exists():
            current = path.read_bytes()
            if current != deployment.get(name) and sha256(current) != previous.get(name):
                raise ValueError(f"Refusing to overwrite locally edited deployment file: {path}")

    for name, data in deployment.items():
        if name != DEPLOYMENT_MANIFEST:
            write_file(deployment_path(root, name), data)
    for name in sorted(previous.keys() - deployment.keys()):
        deployment_path(root, name).unlink(missing_ok=True)
    write_file(manifest, deployment[DEPLOYMENT_MANIFEST])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--sync", type=Path, metavar="SCRIPTS_CHECKOUT")
    args = parser.parse_args()

    version, extension, deployment = release_payload()
    args.output.mkdir(parents=True, exist_ok=True)
    package = args.output / f"MaterialPaletteStudio-{version}.aseprite-extension"
    scripts = args.output / f"MaterialPaletteStudio-{version}-scripts.zip"
    zip_payload(package, extension, include_directories=True)
    zip_payload(scripts, deployment)
    print(package)
    print(scripts)
    if args.sync:
        sync(args.sync, deployment)
        print(f"Synced {args.sync}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, KeyError, ValueError) as exc:
        raise SystemExit(str(exc)) from exc

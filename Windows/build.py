#!/usr/bin/env python3
"""Publish, package and verify Spool for Windows with the .NET SDK and NSIS."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parent
DIST = ROOT.parent / "dist"
WORK = ROOT.parent / ".windows-build"
VERSION = ET.parse(ROOT / "Directory.Build.props").findtext("PropertyGroup/Version")
MACHINES = {"x64": 0x8664, "arm64": 0xAA64}


def run(*args):
    subprocess.run([str(a) for a in args], cwd=ROOT, check=True)


def sha256(file):
    result = hashlib.sha256()
    with file.open("rb") as f:
        for data in iter(lambda: f.read(1024 * 1024), b""):
            result.update(data)
    return result.hexdigest()


def machine(path):
    with path.open("rb") as f:
        if f.read(2) != b"MZ":
            raise ValueError(f"Not a Windows executable: {path}")
        f.seek(60)
        f.seek(struct.unpack("<I", f.read(4))[0])
        if f.read(4) != b"PE\0\0":
            raise ValueError(f"Invalid PE header: {path}")
        return struct.unpack("<H", f.read(2))[0]


def verify_app(app, arch):
    vlc = app / "libvlc" / f"win-{arch}"
    expected = MACHINES[arch]
    for path in [app / "Spool.exe", app / "coreclr.dll", app / "hostfxr.dll",
                 app / "libHarfBuzzSharp.dll", app / "libSkiaSharp.dll",
                 vlc / "libvlc.dll", vlc / "libvlccore.dll",
                 vlc / "plugins/codec/libavcodec_plugin.dll",
                 vlc / "plugins/demux/libmkv_plugin.dll",
                 vlc / "plugins/audio_output/libmmdevice_plugin.dll",
                 vlc / "plugins/video_output/libwingdi_plugin.dll",
                 *vlc.glob("plugins/**/*.dll")]:
        if machine(path) != expected:
            raise ValueError(f"Wrong native architecture: {path}")
    if list((app / "libvlc").iterdir()) != [vlc]:
        raise ValueError("Unexpected additional player architecture")
    if (app / "Notices/Spool-MIT.txt").read_bytes() != (ROOT.parent / "LICENSE").read_bytes():
        raise ValueError("The bundled Spool license does not match LICENSE")
    for file in ["Spool.dll", "Spool.Core.dll", "Spool.runtimeconfig.json", "Avalonia.Win32.dll",
                 "LibVLCSharp.dll", "System.Security.Cryptography.ProtectedData.dll", "Microsoft.Windows.SDK.NET.dll",
                 "WinRT.Runtime.dll", "Notices/Acknowledgements.txt"]:
        if not (app / file).is_file():
            raise FileNotFoundError(file)
    if any(p.name.startswith(("Spool.Smoke", "Spool.Tests")) or p.suffix in (".pdb", ".part", ".bin") or
           p.name in ("Library.json", "TorBox.bin", "AppLock") for p in app.rglob("*")):
        raise ValueError("Unexpected test or private data in the app")
    print(f"Verified {arch} executable, .NET, player and {len(list(vlc.glob('plugins/**/*.dll')))} native plugins", flush=True)


def write_zip(target, root, files, prefix=""):
    with zipfile.ZipFile(target, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=7) as out:
        for file in sorted(files):
            out.write(file, (Path(prefix) / file.relative_to(root)).as_posix())
    with zipfile.ZipFile(target) as archive:
        error = archive.testzip()
        if error:
            raise ValueError(f"ZIP verification failed for {error}")
        if len(archive.namelist()) != len(set(n.lower() for n in archive.namelist())):
            raise ValueError("Duplicate Windows paths")


def make_installer(work, app, arch, files):
    setup = work / f"Spool-Setup-{arch}.exe"
    cleanup = work / "cleanup.nsh"
    types = work / "types.nsh"
    # Explicitly remove only files shipped by this build. Never recursively delete the installation directory.
    def relative(file):
        return str(file.relative_to(app)).replace("/", "\\").replace("$", "$$")
    dirs = [p for p in app.rglob("*") if p.is_dir()]
    deletes = [f'Delete "$INSTDIR\\{relative(f)}"' for f in files]
    deletes += [f'RMDir "$INSTDIR\\{relative(d)}"' for d in sorted(dirs, key=lambda p: -len(p.parts))]
    cleanup.write_text("\n".join(deletes) + "\n", encoding="utf-8")
    code = (ROOT / "Core/Media.cs").read_text(encoding="utf-8")
    ext = re.search(r'string\[\] Videos = "([a-z0-9 ]+)"', code)[1].split()
    lines = [f'WriteRegStr HKCU "${{FILEAPP}}\\SupportedTypes" ".{item}" ""' for item in [*ext, "torrent"]]
    types.write_text("\n".join(lines) + "\n", encoding="utf-8")
    settings = dict(ARCH=arch, SOURCE=app, DEST=setup, VERSION=VERSION, SIZE=sum(p.stat().st_size for p in files)//1024,
                    TYPES=types, CLEANUP=cleanup)
    switch = "/" if os.name == "nt" else "-"
    run("makensis", switch+"V2", *(switch+f"D{k}={v}" for k, v in settings.items()), ROOT / "Installer/Spool.nsi")
    if machine(setup) not in (0x14c, 0x8664):
        raise ValueError("Invalid NSIS installer stub")
    return setup


def build(directory, arch, portable_only):
    work = directory / arch
    app = work / "Spool"
    # Keep an earlier developer or smoke build from contributing debug paths to the release.
    run("dotnet", "publish", "Spool/Spool.csproj", "-c", "Release", "-r", "win-"+arch, "--self-contained", "true",
        "--artifacts-path", work / "artifacts", "-p:DebugType=None", "-p:RestoreLockedMode=true", "-o", app)
    for lib in app.glob("libvlc/**/*.lib"):
        lib.unlink()  # Link-time import libraries are unnecessary for playback.
    verify_app(app, arch)
    files = [f for f in app.rglob("*") if f.is_file()]
    if not portable_only:
        yield make_installer(work, app, arch, files)
    portable = work / f"Spool-Windows-{arch}.zip"
    write_zip(portable, app, files, "Spool")
    with tempfile.TemporaryDirectory(dir=work) as verify:
        with zipfile.ZipFile(portable) as archive:
            archive.extractall(verify)
        extracted = Path(verify) / "Spool"
        verify_app(extracted, arch)
        for file in files:
            if sha256(extracted / file.relative_to(app)) != sha256(file):
                raise ValueError(f"Unpacked file differs: {file.name}")
    yield portable


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--arch", choices=MACHINES, help="Build only this architecture")
    parser.add_argument("--portable-only", action="store_true", help="Skip the NSIS installer")
    options = parser.parse_args()
    if not options.portable_only and not shutil.which("makensis"):
        parser.error("Install NSIS and add makensis to PATH, or use --portable-only")
    WORK.mkdir(exist_ok=True)
    DIST.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=WORK, prefix="release-") as folder:
        directory = Path(folder)
        artifacts = []
        for arch in ([options.arch] if options.arch else MACHINES):
            artifacts.extend(build(directory, arch, options.portable_only))
        source = directory / "Spool-Windows-source.zip"
        files = [p for p in ROOT.rglob("*") if p.is_file() and
                 not any(name in {"bin", "obj", "__pycache__"} or name.startswith(".") for name in p.relative_to(ROOT).parts)
                 and p.name != "Library.json" and p.suffix in {".md",".nsi",".cs",".csproj",".props",".axaml",".py",".ico",".bmp",".manifest",".txt",".ps1",".json"}]
        write_zip(source, ROOT.parent, [ROOT.parent / "LICENSE", *files])
        artifacts.append(source)
        checksum_file = directory / "SHA256SUMS-Windows"
        checksum_file.write_text("".join(f"{sha256(file)}  {file.name}\n" for file in artifacts), encoding="ascii")
        for file in [*artifacts, checksum_file]:
            os.replace(file, DIST / file.name)
            print(DIST / file.name)


if __name__ == "__main__":
    main()

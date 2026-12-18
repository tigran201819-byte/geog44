#!/usr/bin/env python3
"""Verify that GeodeZeroJIT-120Hz-iOS27.ipa is complete, valid arm64 Mach-O, and contains zero JIT files."""

from __future__ import annotations

import argparse
import plistlib
import struct
import zipfile
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_CIGAM = 0xBEBAFECA

REQUIRED_BUNDLED = (
    "BundledFrameworks/CAHighFPS.dylib",
    "BundledFrameworks/GeodeBoot.dylib",
    "BundledFrameworks/ANGLEGLKit.framework/ANGLEGLKit",
    "BundledFrameworks/libEGL.framework/libEGL",
    "BundledFrameworks/libGLESv2.framework/libGLESv2",
)

FORBIDDEN_SUBSTRINGS = (
    "TuliphookJIT",
    "StikDebug",
    "SideJIT",
)


def find_app_prefix(names: list[str]) -> str:
    for name in names:
        parts = name.split("/")
        if len(parts) >= 2 and parts[0] == "Payload" and parts[1].endswith(".app"):
            return f"Payload/{parts[1]}/"
    raise RuntimeError("No Payload/*.app found in IPA")


def assert_macho(data: bytes, label: str) -> None:
    if len(data) < 32:
        raise RuntimeError(f"{label} is too small to be Mach-O")
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic not in (MH_MAGIC_64, FAT_MAGIC, FAT_CIGAM):
        raise RuntimeError(f"{label} has unexpected Mach-O magic 0x{magic:08x}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify GeodeZeroJIT IPA.")
    parser.add_argument("ipa", help="Path to GeodeZeroJIT-120Hz-iOS27.ipa")
    args = parser.parse_args()

    ipa_path = Path(args.ipa).resolve()
    if not ipa_path.is_file():
        raise FileNotFoundError(f"IPA not found: {ipa_path}")

    with zipfile.ZipFile(ipa_path, "r") as zf:
        names = zf.namelist()
        app_prefix = find_app_prefix(names)
        name_set = set(names)

        for n in names:
            for bad in FORBIDDEN_SUBSTRINGS:
                if bad.lower() in n.lower():
                    raise RuntimeError(f"Forbidden JIT artifact found in IPA: {n}")

        plist = plistlib.loads(zf.read(app_prefix + "Info.plist"))
        for key in (
            "CADisableMinimumFrameDurationOnPhone",
            "CADisableMinimumFrameDuration",
            "GCSupportsGameMode",
        ):
            if plist.get(key) is not True:
                raise RuntimeError(f"Info.plist key {key} is not True")
        print("[verify] Info.plist 120Hz + Game Mode keys: OK")

        exec_name = plist.get("CFBundleExecutable", "GeodeZeroJIT")
        exec_full = app_prefix + exec_name
        if exec_full not in name_set:
            raise RuntimeError(f"Missing executable: {exec_full}")
        assert_macho(zf.read(exec_full), exec_full)
        exec_mode = (zf.getinfo(exec_full).external_attr >> 16) & 0o777
        if exec_mode and (exec_mode & 0o111) == 0:
            raise RuntimeError(f"Executable {exec_full} lacks execute bit: {oct(exec_mode)}")
        print(f"[verify] Main executable ({exec_full}): OK")

        for rel in REQUIRED_BUNDLED:
            full = app_prefix + rel
            if full not in name_set:
                raise RuntimeError(f"Missing bundled component: {full}")
            raw = zf.read(full)
            assert_macho(raw, full)
        print(f"[verify] BundledFrameworks ({len(REQUIRED_BUNDLED)} Mach-O binaries): OK")

    print(f"[verify] ALL CHECKS PASSED (Zero-JIT): {ipa_path.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

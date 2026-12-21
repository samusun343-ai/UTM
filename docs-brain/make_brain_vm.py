#!/usr/bin/env python3
"""Create a SHARP Brain .utm bundle for the Brain PoC build of UTM.

Copies the given eMMC image (and optional microSD image) into the bundle;
the originals are never modified. The eMMC becomes SD drive index 0 and
the microSD index 1, which is how the Brain machines wire them.

Example:
    ./make_brain_vm.py Brain.utm --emmc emmc.img --microsd microsd.img
    ./make_brain_vm.py Brain.utm --emmc emmc.img --serial

With --template-only no images are copied and the bundle only contains
config.plist plus an empty Data/ directory; drop emmc.img (and optionally
microsd.img) into Data/ before importing it into UTM.
"""
import argparse
import plistlib
import shutil
import sys
import uuid
from pathlib import Path


def drive(image_name):
    return {
        "ImageName": image_name,
        "ReadOnly": False,
        "ImageType": "Disk",
        "Interface": "SD",
        "InterfaceVersion": 1,
        "Identifier": str(uuid.uuid4()).upper(),
    }


def config(name, target, drives, serial):
    return {
        "Backend": "QEMU",
        "ConfigurationVersion": 4,
        "Information": {
            "Name": name,
            "IconCustom": False,
            "UUID": str(uuid.uuid4()).upper(),
        },
        "System": {
            "Architecture": "arm",
            "Target": target,
            "CPU": "arm926",
            "CPUFlagsAdd": [],
            "CPUFlagsRemove": [],
            "CPUCount": 1,
            "ForceMulticore": False,
            "MemorySize": 128,
            "JITCacheSize": 0,
        },
        "QEMU": {
            "DebugLog": True,
            "UEFIBoot": False,
            "RNGDevice": False,
            "BalloonDevice": False,
            "TPMDevice": False,
            "Hypervisor": False,
            "TSO": False,
            "RTCLocalTime": False,
            "PS2Controller": False,
            "InterruptRemapping": False,
            "MemoryLock": False,
            "AdditionalArguments": [],
        },
        "Input": {
            "UsbBusSupport": "Disabled",
            "UsbSharing": False,
            "MaximumUsbShare": 0,
        },
        "Sharing": {
            "DirectoryShareMode": "None",
            "DirectoryShareReadOnly": False,
            "ClipboardSharing": False,
        },
        "Display": [
            {
                # Built-in LCDIF console; UTM adds no -device for it.
                "Hardware": "brain-lcdif",
                "DynamicResolution": False,
                "UpscalingFilter": "Nearest",
                "DownscalingFilter": "Linear",
                "NativeResolution": False,
            }
        ],
        "Drive": drives,
        "Network": [],
        "Serial": [{"Mode": "Terminal", "Target": "Auto"}] if serial else [],
        "Sound": [
            # Built-in SAIF; bound with -global mxs-saif.audiodev=audio0.
            # Remove this entry for silent boot (-audio none).
            {"Hardware": "mxs-saif"}
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("bundle", help="output .utm bundle path")
    parser.add_argument("--emmc", help="eMMC image to copy in as SD index 0")
    parser.add_argument("--microsd", help="microSD image to copy in as SD index 1")
    parser.add_argument("--target", default="pw-sh6",
                        choices=["pw-sh6"],
                        help="Brain machine (SH6 platform)")
    parser.add_argument("--name", default="SHARP Brain")
    parser.add_argument("--serial", action="store_true",
                        help="add a built-in terminal on the DUART")
    parser.add_argument("--template-only", action="store_true",
                        help="write config.plist only, copy no images")
    parser.add_argument("--force", action="store_true",
                        help="replace the bundle if it already exists")
    args = parser.parse_args()

    bundle = Path(args.bundle)
    if bundle.suffix != ".utm":
        parser.error("bundle path must end in .utm")
    if not args.template_only and not args.emmc:
        parser.error("--emmc is required unless --template-only is given")
    if bundle.exists():
        if not args.force:
            parser.error(f"{bundle} already exists (use --force to replace it)")
        shutil.rmtree(bundle)

    drives = [drive("emmc.img")]
    if args.microsd:
        drives.append(drive("microsd.img"))

    data = bundle / "Data"
    data.mkdir(parents=True)
    if not args.template_only:
        for src, dst_name in [(args.emmc, "emmc.img"), (args.microsd, "microsd.img")]:
            if src is None:
                continue
            src_path = Path(src)
            if not src_path.is_file():
                print(f"error: {src} is not a file", file=sys.stderr)
                return 1
            print(f"copying {src} -> {data / dst_name}")
            shutil.copyfile(src_path, data / dst_name)

    with open(bundle / "config.plist", "wb") as fh:
        plistlib.dump(config(args.name, args.target, drives, args.serial), fh,
                      fmt=plistlib.FMT_XML, sort_keys=True)
    print(f"wrote {bundle} (target {args.target})")
    if args.template_only:
        print("template only: put emmc.img into Data/ before use; add a microSD as a second SD drive in UTM if wanted")
    return 0


if __name__ == "__main__":
    sys.exit(main())

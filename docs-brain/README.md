# SHARP Brain on UTM (PoC)

This branch (`brain-old`) is a Brain-only PoC on UTM v5.0.5 (the last
release before the iOSHelper appex; bundled QEMU 10.0.12-utm): the iOS
(JIT) app embeds only `qemu-arm-softmmu.framework` and knows the
`pw-sh6` / `pw-aj2` / `pw-aj1` machines. The SE (TCTI) edition does not
embed arm-softmmu yet; macOS still embeds every QEMU target. The Brain
machines themselves come from the QEMU side: `patches/sources` still
points `QEMU_SRC` at the stock utmapp 10.0.12-utm tarball and
`patches/qemu-10.0.12-utm.patch` is applied as-is, so a Brain-carrying
10.0.12 tarball must be substituted before the machines exist at
runtime.

## Creating a Brain VM

Use the generator script (it copies the images, originals are untouched):

```sh
docs-brain/make_brain_vm.py Brain.utm --emmc emmc.img --microsd microsd.img
# other models: --target pw-aj2 / pw-aj1 ; --serial adds a DUART terminal
```

Then import `Brain.utm` into the app. `config.example.plist` is the
`config.plist` the script writes. Creating the VM by hand in the UI also
works: pick architecture ARM and a Brain machine, and the defaults below
are filled in; add the eMMC as the first SD drive and the microSD as the
second (drive order is the SD index).

| Setting | Value | Why |
|---|---|---|
| Architecture / Target | `arm` / `pw-sh6` (or `pw-aj2`, `pw-aj1`) | Brain machine |
| CPU | `arm926` | ARM926EJ-S; the ARM default (cortex-a15) does not start |
| CPU count | 1 | single-core SoC (enforced in argument generation) |
| Memory | 128 MiB | the machine requires exactly 128 MiB |
| Display | `brain-lcdif`, dynamic resolution off | built-in LCDIF console, 854x480; no `-device` is added |
| Sound | `mxs-saif` (or none for silent boot) | built-in SAIF, bound with `-global mxs-saif.audiodev=audio0` |
| Drives | SD: eMMC first, microSD second | becomes `if=sd,index=0` / `index=1` |
| USB / Network / Sharing | disabled / none / none | no USB host bus, ENET unimplemented, no virtio-serial |
| UEFI / RNG / Balloon / TPM | off | no PCI bus; also suppressed in argument generation |

Expected generated arguments (paths/UUIDs aside) include:

```
-machine pw-sh6 -accel tcg,tb-size=32 -cpu arm926 -smp cpus=1,sockets=1,cores=1,threads=1
-m 128 -nodefaults -vga none -nic none
-audiodev spice,id=audio0 -global mxs-saif.audiodev=audio0
-drive if=sd,index=0,media=disk,id=drive<uuid>,file.filename=<bundle>/Data/emmc.img,discard=unmap,detect-zeroes=unmap
-drive if=sd,index=1,media=disk,id=drive<uuid>,file.filename=<bundle>/Data/microsd.img,...
```

No `-device`, `-usb`, `-nographic` or `virtio-serial` is emitted for Brain
targets, even if the configuration asks for them.

## Building

`patches/sources` still points `QEMU_SRC` at the stock utmapp
QEMU 10.0.12-utm tarball, and `patches/qemu-10.0.12-utm.patch` (the
second-layer UTM patch) is kept and applied by `download()`. Before a
Brain build, point `QEMU_SRC` at a Brain-carrying 10.0.12 tarball (URL
not yet decided); if that tree already contains the UTM iOS support,
the second-layer patch handling must be revisited then. For a local
tree, `scripts/build_dependencies.sh -p ios -q <brain-qemu-tree>`
builds it as-is without downloading QEMU.

Non-TCI iOS/visionOS sysroots are built with `--target-list=arm-softmmu`;
the TCI/SE target list and the macOS build are unchanged.

CI on a fork: run the **Build** workflow manually with
`test_release=true` (and `rebuild_sysroot=true` for a clean sysroot). It
builds the `ios-arm64` sysroot, archives the iOS scheme, and uploads a
fake-signed `UTM.ipa` (`scripts/package.sh ipa`) as a workflow artifact.
Pushes to `brain-old` build the sysroot and xcarchive and package the IPA.
The upstream macOS/SE/Remote/visionOS matrices and signing/submission
jobs are removed from the workflow.

## Known gaps / unverified

- Not built or run yet: this was prepared without macOS/Xcode. Swift
  syntax, the pbxproj edit and the scripts were only checked statically.
- `Configuration/QEMUConstantGenerated.swift` is hand-edited (Brain
  machines, `brain-lcdif`, `mxs-saif`) because `const-gen.py` needs all 29
  QEMU targets. Regenerate it if a full-target build becomes available;
  the synthetic display/sound entries would need to be re-added or taught
  to the generator.
- QEMUKit/CocoaSpice are the v5.0.5 pins; Brain QEMU on the 10.0.12 base is not yet substituted, so runtime behaviour is unverified.
- Display/input/audio behaviour on device (LCDIF console being the first
  GraphicConsole, SPICE tablet coordinates, SAIF binding, `-nodefaults`
  being harmless for the SoC-internal devices) is unverified.
- The in-app Brain/PC keyboard (`VMBrainKeyboardView`) replaces the
  system keyboard for Brain machines; its on-device behaviour on this
  base is unverified.

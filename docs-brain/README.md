# SHARP Brain on UTM

Brain support on UTM v5.0.5 (the last release before the iOSHelper
appex; bundled QEMU 10.0.12-utm), for LiveContainer on iOS. Two
branches in this fork:

- `brain-old`: JIT build (`UTM.ipa`), embeds only
  `qemu-arm-softmmu.framework`.
- `brain-old-se`: SE/TCTI build (`UTM SE.ipa`, no JIT needed), embeds
  the TCI `qemu-arm-softmmu.framework`.

The machine is `pw-sh6`, the SH6 platform shared by PW-SH6/PW-AJ1/
PW-AJ2 (other Brain lineages are not implemented; old configs naming
`pw-aj1`/`pw-aj2` are read as `pw-sh6`). It comes from the Brain
QEMU tarball that `patches/sources` points `QEMU_SRC` at
(samusun343-ai/qemu release `brain-old-10.0.12-4`); that tarball
already contains the UTM iOS support, so the second-layer
`patches/qemu-10.0.12-utm.patch` is not applied on top of it.
CocoaSpice is pinned to upstream `e239fab` and QEMUKit to the
samusun343-ai fork (`brain-utf8`, UTF-8 error/log handling).

## Creating a Brain VM

Use the generator script (it copies the images, originals are untouched):

```sh
docs-brain/make_brain_vm.py Brain.utm --emmc emmc.img --microsd microsd.img
# --serial adds a DUART terminal
```

Then import `Brain.utm` into the app. Creating the VM by hand in the
UI also works: pick architecture ARM and a Brain machine, and the
defaults below are filled in; add the eMMC as the first SD drive and
the microSD as the second (drive order is the SD index). Keep the
eMMC inside the VM bundle (not a removable/external drive), which
QEMU would otherwise start on an empty placeholder. The eMMC image
does not need padding to a power-of-two size: the bundled QEMU
accepts the distributed 6.15 GiB image as-is.

| Setting | Value | Why |
|---|---|---|
| Architecture / Target | `arm` / `pw-sh6` | Brain SH6 platform |
| CPU | `arm926` | QEMU model name for the ARM926EJ-S (MIDR 0x41069265, Jazelle enabled); there is no `arm926ej-s` model name, and the ARM default (cortex-a15) does not start |
| CPU count | 1 | single-core SoC (enforced in argument generation) |
| Memory | 128 MiB | the machine requires exactly 128 MiB |
| Display | `brain-lcdif`, dynamic resolution off | built-in LCDIF console, 854x480; no `-device` is added |
| Sound | `mxs-saif` (or none for silent boot) | built-in SAIF, bound with `-global mxs-saif.audiodev=audio0` |
| Drives | SD: eMMC first, microSD second | becomes `if=sd,index=0` / `index=1`, `format=raw` |
| USB / Network / Sharing | disabled / none / none | no USB host bus, ENET unimplemented, no virtio-serial |
| UEFI / RNG / Balloon / TPM | off | no PCI bus; also suppressed in argument generation |

Expected generated arguments (paths/UUIDs aside) include:

```
-machine pw-sh6 -accel tcg,tb-size=32,split-wx=on -cpu arm926 -smp cpus=1,sockets=1,cores=1,threads=1
-m 128 -nodefaults -vga none -nic none
-audiodev spice,id=audio0 -global mxs-saif.audiodev=audio0
-drive if=sd,index=0,media=disk,format=raw,id=drive<uuid>,file.filename=<bundle>/Data/emmc.img,discard=unmap,detect-zeroes=unmap
-drive if=sd,index=1,media=disk,format=raw,id=drive<uuid>,file.filename=<bundle>/Data/microsd.img,...
```

`split-wx=on` is emitted when the running process does not really
hold the `dynamic-codesigning` entitlement (the usual LiveContainer
case; the check queries the process via SecTask, not the fake-signed
binary's own claim). No `-device`, `-usb`, `-nographic` or
`virtio-serial` is emitted for Brain targets, even if the
configuration asks for them.

## JIT build under LiveContainer (iOS 26+)

QEMU's iOS 26 JIT workaround needs a debugger script to prepare the
split W^X region (`brk #0x69`); for UTM that script is StikDebug's
`legacy.js`. In LiveContainer: set the JIT Enabler to StikDebug,
enable **Launch with JIT** for this app, select `legacy.js` as the
**JIT launch Script**, relaunch the app, and start the VM promptly
while StikDebug and LocalDevVPN stay running. On iOS 26+ the app
stops before starting QEMU with these instructions when no debugger
is attached, instead of sitting on a black screen. The SE build
needs none of this.

## Building

Pushes to `brain-old` / `brain-old-se` run the **Build** workflow:
arm-only sysroot (cached), iOS scheme archive, and a fake-signed IPA
(`scripts/package.sh ipa` / `ipa-se`) as a workflow artifact. The
upstream macOS/Remote/visionOS matrices and signing/submission jobs
are removed from the workflow. For a local QEMU tree,
`scripts/build_dependencies.sh -p ios -q <brain-qemu-tree>` builds
it as-is without downloading QEMU. Non-TCI and TCI iOS sysroots are
both built with `--target-list=arm-softmmu`.

## Known gaps / unverified

- `Configuration/QEMUConstantGenerated.swift` is hand-edited (Brain
  machines, `brain-lcdif`, `mxs-saif`) because `const-gen.py` needs
  all QEMU targets. Regenerate it if a full-target build becomes
  available; the synthetic display/sound entries would need to be
  re-added or taught to the generator.
- The in-app Brain/PC keyboard (`VMBrainKeyboardView`) replaces the
  system keyboard for Brain machines.
- A one-line boot-stage label is shown on the JIT build for Brain
  machines until the first frame arrives (diagnostic aid; the SE
  build compiles it out).

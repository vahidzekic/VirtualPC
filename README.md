# VirtualPC

iOS virtual machine manager (SwiftUI + QEMU), sideloaded with JIT.
Target device: iPhone Duo (iPhone19,4, iOS 27.2.1).

## Layout

- `app/` — SwiftUI app (XcodeGen: `project.yml`, `project-ui.yml`). Generate the project with `xcodegen generate`.
- `qemu/` — scripts for building QEMU and its dependencies for iOS arm64 (UTM's QEMU fork), JIT and TCI variants. Built libraries are not committed.

## QEMU build (outline)

```sh
brew install meson ninja pkg-config bison flex gettext nasm cmake glib
cd qemu && git clone --depth 1 https://github.com/utmapp/UTM.git
UTM/Scripts/build_dependencies.sh -p ios -a arm64      # JIT build
UTM/Scripts/build_dependencies.sh -p ios-tci -a arm64  # TCI fallback (no JIT)
```

The app's `QEMURunner.swift` expects `Frameworks/libqemu-aarch64-softmmu.dylib` exporting `qemu_init` / `qemu_main_loop`.

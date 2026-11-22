# vpcqemu: embedding QEMU in VirtualPC (iOS)

This folder holds a small C layer and a Swift wrapper. They let the VirtualPC SwiftUI app run QEMU (`aarch64-softmmu`) **in-process** the way UTM does on iOS: dlopen the QEMU library, then call `qemu_init` → `qemu_main_loop` → `qemu_cleanup` on a dedicated thread.

```
vpcqemu/
├── VPCQemuC/                      C layer, compiled INTO THE APP (not into QEMU)
│   ├── vpcqemu.h / vpcqemu.c
│   ├── module.modulemap           `import VPCQemuC`
│   └── VirtualPC-Bridging-Header.h  (alternative to the module map)
├── swift/
│   ├── VPCQemu.swift              Swift wrapper (start/stop/QMP/serial/JIT region)
│   └── Integration/               suggested replacements for the app's Engine/*
│       ├── QEMUArguments.swift    split-wx, hostfwd 2222->22, -display none
│       ├── QEMURunner.swift       JIT/TCI selection, serial -> text
│       ├── VMEngineManager.swift  streams serial into consoleOutput
│       └── KeepAlive.swift        background-audio keep-alive (UTM style)
└── scripts/
    ├── embed_qemu.sh              copy + rename + sign frameworks into the .app
    └── check.sh                   iOS compile check (C) + Swift type-check
```

Verified here:
- `xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=17.0 -Wall -Wextra -c vpcqemu.c`: no warnings (also clean with `-Wpedantic -Wconversion -Wshadow`).
- The Swift files type-check against the app's real sources, with and without `-DWITH_QEMU`.
- On macOS, the C layer was run against a fake QEMU dylib. It passed: QMP greeting/capabilities/quit, serial read and write, the `exit()` trap, the second-start refusal, and the dual-mapped JIT region.

---

## 1. How it mirrors UTM

| UTM (`Services/UTMProcess.m`, `UTMQemuSystem.m`) | vpcqemu |
|---|---|
| `dlopen(<name>.framework/<name>, RTLD_LOCAL)` | `dlopen(path, RTLD_NOW\|RTLD_LOCAL)`, path chosen by caller (JIT or TCI) |
| `dlsym` `qemu_init`, `qemu_main_loop`, `qemu_cleanup` | same + optional `qemu_system_killed`, `qemu_ios_set_jit_region` |
| `pthread_create` with `QOS_CLASS_USER_INTERACTIVE` | same, plus a **16 MB stack** (`VPC_QEMU_STACK_SIZE`) |
| `startQemu`: `qemu_init(argc, argv, envp)`; if 0 → `qemu_main_loop()`; `qemu_cleanup()` | identical, on the same thread (qemu_init returns holding the BQL; the loop must run on that thread) |
| `atexit_b` block: if `exit()` is called on the QEMU thread → mark fatal, `pthread_exit` | `atexit(vpc_atexit_trap)` + a thread-local flag; `on_exit(VPC_EXIT_CALLED_EXIT)` |
| macOS: one XPC helper process per VM | iOS: impossible → **one VM per app launch** (enforced: `VPC_ERR_SPENT`) |

**Signature note.** UTM's QEMU fork (`utmapp/qemu` v10.0.12-utm, which `build_dependencies.sh` downloads) exports `int qemu_init(int, const char**, const char**)`. Upstream QEMU has `void qemu_init(int, char**)`. The extra `envp` argument is harmless on arm64. The return value is not, so build vpcqemu.c with `-DVPC_QEMU_INIT_RETURNS_VOID=1` if you ever use non-UTM QEMU. The coordinator's PR #1 calls `qemu_init(argc, argv)` with 2 args; that is ABI-compatible either way.

### One VM per process
QEMU's state is process-global: QOM type registry, main loop, chardevs, RCU thread, TCG region, glib context and atexit handlers. It cannot be re-initialised. Because of that:
- `vpc_vm_start` returns `VPC_ERR_BUSY` while a VM runs.
- After any exit, it returns `VPC_ERR_SPENT`. Swift sees `VPCQemuError.alreadyRanInThisProcess` and `VPCQemu.shared.canStart == false`.
- Workarounds on iOS: (a) tell the user to reopen the app (implemented in the suggested `VMEngineManager`), or (b) offer a "Restart engine" button that calls `exit(0)`. iOS will not relaunch the app by itself.
- Never `dlclose`/re-`dlopen` to "reset": the glib/pixman/slirp frameworks stay loaded with their globals, and QEMU's atexit handlers would point into unmapped code.
- `exit()` called on a **vCPU / RCU / worker** thread still kills the app. Only the QEMU main thread is trapped, same as UTM.

### Stop path (`vpc_vm_stop`)
1. QMP: connect to `-qmp unix:<path>` (auto-detected from argv), read the `{"QMP":...}` greeting, send `qmp_capabilities`, send `{"execute":"quit"}`. Async events are skipped, and an EOF after `quit` counts as success. Then wait up to 10 s for the thread to exit.
2. Fallback: call `qemu_system_killed(SIGTERM, getpid())` inside the library. This is the async-signal-safe request QEMU's own SIGTERM handler makes. We never `raise(SIGTERM)`, because without QEMU's handler that would kill the app.
3. If QEMU still does not exit, return `VPC_ERR_TIMEOUT`. A thread cannot be killed, so the UI should ask the user to force-quit.

`vpc_vm_powerdown()` sends `system_powerdown` (ACPI). This is the polite option: the guest shuts down, then `on_exit(0)` fires.

A `server=on` QMP socket takes **one client at a time**. vpcqemu opens a fresh connection per command. Do not keep another QMP client connected.

### Serial console
`-chardev socket,id=ser0,path=<tmp>/XXXXXXXX-s.sock,server=on,wait=off -serial chardev:ser0`. QEMU creates the socket during `qemu_init`, so `vpc_serial_connect` retries for up to 10 s. A reader thread feeds raw bytes to Swift. `UTF8StreamDecoder` keeps multi-byte characters intact across chunks, and `VMEngineManager` appends the text to `consoleOutput[vm.id]`, capped at 200 k characters. Input goes through `VMEngineManager.sendInput(_:)` → `vpc_serial_write`. Sockets live in `tmp/` because `sun_path` is limited to 104 bytes, and vpcqemu checks that limit.

---

## 2. Building QEMU (on the build Mac)

```sh
cd UTM
./scripts/build_dependencies.sh -p ios     -a arm64   # -> sysroot-ios-arm64     (TCG JIT)
./scripts/build_dependencies.sh -p ios-tci -a arm64   # -> sysroot-ios-tci-arm64 (TCI)
```
- `ios`: `--enable-shared-lib … --with-coroutine=libucontext`, all targets.
- `ios-tci`: adds `--enable-tcg-threaded-interpreter --target-list=aarch64-softmmu,…`. TCI needs no executable memory at all.
- `fixup.sh` (run by `fixup_all`) wraps every `lib/libX.dylib` into `Frameworks/X.framework/X`, sets `install_name` to `@rpath/X.framework/X`, and rewrites all imports to `@rpath/...`. So `libqemu-aarch64-softmmu.dylib` becomes **`qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu`**.
- Use the same UTM checkout for both builds, so the shared dependency frameworks are ABI-identical.

## 3. Embedding in the app

Both builds produce a framework with the same name. `scripts/embed_qemu.sh`:
1. Copies `qemu-aarch64-softmmu.framework` from the JIT sysroot.
2. Copies the TCI one as **`qemu-aarch64-softmmu-tci.framework`**. It renames the binary, runs `install_name_tool -id @rpath/qemu-aarch64-softmmu-tci.framework/qemu-aarch64-softmmu-tci`, and patches `CFBundleExecutable` and `CFBundleIdentifier` in Info.plist.
3. Walks `otool -L` recursively and copies **only** the `@rpath/*.framework` dependencies QEMU actually needs (glib, gettext/intl, iconv, ffi, pixman, slirp, zstd, gnutls/openssl, spice-server, usbredir, …). Gstreamer and spice-client are left out.
4. Re-signs every framework with `$EXPANDED_CODE_SIGN_IDENTITY`. Frameworks need **no** entitlements.

`QEMUBuild.libraryURL` looks for `Frameworks/<name>.framework/<name>` first and falls back to `Frameworks/lib<name>.dylib`, the plain-dylib layout PR #1 uses.

### Xcode / XcodeGen settings (target VirtualPC)
```yaml
    sources:
      - VirtualPC
      - path: VirtualPC/Engine/VPCQemuC       # copy vpcqemu/VPCQemuC here
        excludes: ["module.modulemap", "VirtualPC-Bridging-Header.h"]
    settings:
      base:
        SWIFT_INCLUDE_PATHS: $(SRCROOT)/VirtualPC/Engine/VPCQemuC
        LD_RUNPATH_SEARCH_PATHS: ["$(inherited)", "@executable_path/Frameworks"]
        ENABLE_BITCODE: NO
        ENABLE_USER_SCRIPT_SANDBOXING: NO      # embed script writes into the .app
        OTHER_SWIFT_FLAGS: $(inherited) -DWITH_QEMU   # enables the real engine
        # only for the Debug config if you want simulation in Release, etc.
    postBuildScripts:   # must run after "Embed Frameworks", before signing finishes
      - name: Embed QEMU
        script: |
          "$SRCROOT/scripts/embed_qemu.sh" "$SRCROOT/qemu/sysroot-ios-arm64" "$SRCROOT/qemu/sysroot-ios-tci-arm64"
        basedOnDependencyAnalysis: false
```
- **WITH_QEMU**: without it, `VMEngineManager` keeps the simulation path. With `-DWITH_QEMU` it compiles `QEMURunner`, which calls `VPCQemu`. Turn it on only after the frameworks are embedded, or `start` throws `libraryMissing`.
- Instead of `SWIFT_INCLUDE_PATHS` + `import VPCQemuC`, you can set `SWIFT_OBJC_BRIDGING_HEADER` to `VirtualPC-Bridging-Header.h` and delete the `import` (VPCQemu.swift uses `#if canImport`).
- Deployment target 17.0 is fine. Device builds only: the sysroots are `iphoneos arm64`. For the simulator, build `-p ios_simulator` separately.
- Resources: copy `edk2-aarch64-code.fd` from `sysroot/share/qemu/` into the bundle. The app already looks it up with `Bundle.main.url(forResource:"edk2-aarch64-code", withExtension:"fd")`. If QEMU needs other ROMs, add `-L <bundle>/qemu` and copy `share/qemu` as a folder reference.
- App size: expect roughly 100–150 MB for both QEMU builds plus deps. Strip with `strip -x` before signing if needed.

### Entitlements / Info.plist
| Key | Why |
|---|---|
| `com.apple.developer.kernel.increased-memory-limit` | guest RAM + TB cache (already present) |
| `com.apple.developer.kernel.extended-virtual-addressing` | large VA space for guest RAM + JIT mirror (already present) |
| `get-task-allow` = true | development-signed builds have it automatically. It lets a debugger or JIT enabler attach, which sets `CS_DEBUGGED` |
| `NSLocalNetworkUsageDescription` | "VirtualPC forwards SSH (port 2222) to your virtual machine so other devices on your Wi-Fi can connect." |
| `UIBackgroundModes` = `[audio]` | keep-alive trick (see §5) |

Both kernel entitlements need the capability enabled on the App ID (developer portal). A free account cannot get `increased-memory-limit`. SideStore/AltStore re-signing keeps them only if the user's account allows it.

---

## 4. JIT on iOS

- iOS only allows writable+executable memory for **debugged** processes (`CS_DEBUGGED`). This is what `JITStatus.isAvailable` checks with `csops`. You get it by attaching a debugger once: Xcode "Run", **StikDebug** / SideStore "Enable JIT", or JitStreamer. All of them need `get-task-allow`, i.e. a development signature.
- `MAP_JIT` + `pthread_jit_write_protect_np` is macOS-only for third-party apps (it needs `com.apple.security.cs.allow-jit`, which iOS does not grant). So on iOS, TCG uses **split W^X**: `-accel tcg,split-wx=on` makes QEMU map the code buffer twice (RW + RX) via `vm_remap`. UTM passes `split-wx=on` whenever it lacks real JIT entitlements; `QEMUArguments` now does the same.
- **Pre-allocated region (`qemu_ios_set_jit_region`).** PR #1 can hand QEMU a dual mapping created by the app. `vpc_jit_region_alloc(size, &rx, &rw)` does what UTM/QEMU split-wx does: `vm_allocate` (RW) → `vm_remap(copy=FALSE)` (second view of the same pages) → `mprotect(view, R|X)`. `vpc_vm_start_ex(..., rx, rw, size)` calls `qemu_ios_set_jit_region` on the QEMU thread right before `qemu_init`, **only if the dylib exports it**. Stock UTM QEMU does not, and in that case the region is ignored. The QEMU-side patch must make `tcg_region_init` use the given buffer and skip its own `alloc_code_gen_buffer_splitwx_vmremap`. That patch is not part of this folder. Pass `NULL, NULL, 0` for TCI.
  - Why do it in the app: the RX `mprotect` happens once, early, while the debugger is known to be attached, and failure gives a clean fall-back to TCI before QEMU starts (`QEMURunner` does this).
  - The region must never be freed while QEMU may run. It lives until process exit.
- **iOS 26+ / TXM devices.** Since iOS 26, devices with the Trusted Execution Monitor (A15/M2 and newer) no longer let a debugged process simply `mprotect` pages to RX. The attached debugger must approve executable mappings. StikDebug does this through per-app JIT "scripts" and a breakpoint (`brk`) handshake emitted by the app. UTM 5 and other JIT apps ship such a handshake. vpcqemu does **not** implement it. On TXM devices, `vpc_jit_region_alloc` fails with EPERM, and both QEMU's own split-wx and the app's region will fail. **Open risk:** the handshake has to be added in the app (before allocation) or in the QEMU patch, together with a StikDebug script for VirtualPC. Until then, these devices run TCI.
- **TCI** (`qemu-aarch64-softmmu-tci`) needs none of this. Expect roughly 5–10× slower than JIT. Use `-accel tcg,thread=single`.

## 5. Networking: SSH from a Mac on the same Wi-Fi

```
-netdev user,id=net0,hostfwd=tcp:0.0.0.0:2222-:22 -device virtio-net-pci,netdev=net0
```
(`hostfwd=tcp::2222-:22` means the same thing; the explicit `0.0.0.0` documents that the listener is on all interfaces, not loopback.) Then, on the Mac:
```
ssh -p 2222 user@<iphone-wifi-ip>     # Settings > Wi-Fi > (i) > IP Address
```
- slirp (user networking) runs inside QEMU in the app process. The listening socket belongs to the app, so no root is needed and port 2222 is fine (>1024).
- **Local network permission.** iOS 14+ asks the first time the app takes part in local networking, and a listener used from the LAN counts. Add `NSLocalNetworkUsageDescription`. If the user denies, incoming LAN connections fail silently; fix it in Settings > Privacy > Local Network. To get the prompt early (not mid-SSH), send a Bonjour browse or a UDP packet to the LAN at app start.
- Guest side: the guest needs `sshd` running, with DHCP on the virtio NIC (slirp gives `10.0.2.15`, gateway `10.0.2.2`).
- **Foreground only.** iOS suspends a backgrounded app within seconds, which freezes the guest and the forwarded port. Options:
  - Keep the app in front, with `isIdleTimerDisabled = true` while a VM runs.
  - UTM-style keep-alive: `UIBackgroundModes: audio` plus an active `AVAudioSession` playing silence (`Integration/KeepAlive.swift`). It works for sideloaded builds; **App Store review rejects it**.
  - iOS may still kill the app under memory pressure, more readily in the background.
- Wi-Fi client isolation (guest/hotel networks) blocks it. Use a personal hotspot or a home network.
- Extra forwards: `QEMUArguments.extraForwards = [(8080, 80)]`.

---

## 6. First boot test (step list)

1. **Build Mac:** build both sysroots (§2). Check with `otool -L sysroot-ios-arm64/Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu` that every non-system entry is `@rpath/*.framework/*`.
2. **Symbols:** `nm -gU …/qemu-aarch64-softmmu | grep -E ' _(qemu_init|qemu_main_loop|qemu_cleanup|qemu_system_killed|qemu_ios_set_jit_region)$'`. The first three are required.
3. **App project:** copy `VPCQemuC/` → `VirtualPC/Engine/VPCQemuC/`, `swift/VPCQemu.swift` → `VirtualPC/Engine/`, and replace `QEMUArguments`/`QEMURunner`/`VMEngineManager` with the `Integration/` versions; add `KeepAlive.swift`. Apply the §3 settings and the embed script, then `xcodegen`.
4. Run `scripts/check.sh`, then build Debug **without** `WITH_QEMU` and make sure the simulation still works.
5. Add `-DWITH_QEMU` and build to the device. In the built `.app/Frameworks`, check that both QEMU frameworks and their deps are there and signed: `codesign -dv`.
6. **TCI first** (no JIT variables). Launch from the home screen, not Xcode, so `JITStatus.isAvailable == false`. Create an aarch64 VM with a small serial-console Linux, e.g. the Alpine `virt` ISO + an empty qcow2, 1 CPU, 512 MB, Serial console. Press Start. You should see EDK2 / GRUB / kernel text in `consoleOutput` within ~30 s.
7. Type into the console (`sendInput`) and log in. Stop the VM: you should see the QMP quit and `[QEMU izašao: 0]`. Start again: you should get the "reopen the app" message. Relaunch the app and start again.
8. **JIT:** launch via Xcode, or enable JIT in StikDebug/SideStore, then start. The log should show `-accel tcg,thread=multi,tb-size=256,split-wx=on`, and boot should be several times faster. On iOS 26 TXM devices, expect a fallback to TCI (§4).
9. **SSH:** in the guest, `apk add openssh && rc-service sshd start` (Alpine) and set a password. Accept the Local Network prompt on the iPhone. From the Mac: `ssh -p 2222 root@<iphone-ip>`. Lock the screen for a minute: the session survives with KeepAlive, and freezes without it.
10. **Failure path:** pass a non-existent ISO. QEMU calls `exit(1)` inside `qemu_init`, the app survives, and the state becomes `failed("kod -101")`. The relaunch message follows. To see QEMU's stderr message, set the scheme's console or redirect stderr to a file in Documents.

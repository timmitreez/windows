# Task: GPU acceleration that follows the PC power mode
Branch: `personal-contributions`
Date: 2026-12-09

## Findings
- Image supports GPU acceleration: `GPU=Y` + `VGA=vmware` (VMware SVGA 3D adapter in Windows, host renders
  with DXVK on Vulkan). DXVK picks the Vulkan device itself, so `RENDERNODE` does not select the GPU in this mode.
- Host: NVIDIA RTX 5070 (nvidia 620.73, CDI `nvidia.com/gpu=all` configured) + AMD Radeon 880M/890M (RADV in image).
- The NVIDIA Vulkan ICD injected via CDI fails in the stock image: `libXext.so.6` missing. With `libxext6` both GPUs enumerate.
- `VK_LOADER_DRIVERS_SELECT=*nvidia*` / `*radeon*` restricts Vulkan to one GPU (verified with vulkaninfo in the image).
- Power profile: tuned-ppd, no `powerprofilesctl`; read `ActiveProfile` over D-Bus (`org.freedesktop.UPower.PowerProfiles`).
- Existing Windows install (Nov 2025) predates the unattended VMware driver install -> driver must be installed manually once.

## Plan
- [x] `compose.gpu.yml`: GPU=Y, VGA=vmware, /dev/dri, VK_LOADER_DRIVERS_SELECT
- [x] `compose.nvidia.yml`: CDI device + local image with libxext6
- [x] Launcher: `VM_GPU=auto|nvidia|amd|off`; auto = performance -> nvidia, else amd; via COMPOSE_FILE
- [x] install.sh: build the NVIDIA image; `.env` template gets VM_GPU
- [x] Copy VMware display driver (w11) to the shared folder for the existing install (~/Windows/Drivers/vmsvga-w11)
- [x] README + .env.example
- [x] Verify: compose config merge, NVIDIA start (log: hardware rendering device), AMD start, RDP still connects

## Decisions
- GPU mode chosen at launch only; changing the power profile while Windows runs needs a restart of the launcher.
- Overrides via COMPOSE_FILE so up/ps/logs/down all use the same files; base compose.yml stays GPU-free.
- NVIDIA image built locally (`fedora-windows-nvidia`) from dockurr/windows + libxext6, context `desktop/` (no .env in build context).
- power-saver and balanced both use the AMD iGPU (acceleration on the iGPU is cheaper than software rendering).

- NVIDIA mode loads all Vulkan drivers (VK_LOADER_DRIVERS_SELECT=""): NVIDIA ICD lacks VK_EXT_headless_surface
  (required by VMVGA), Mesa provides it; DXVK picks the discrete NVIDIA GPU itself. DXVK_FILTER_DEVICE_NAME is
  rejected by the image's VMVGA probe.

## Review
- Verified NVIDIA mode: container log "Device: NVIDIA GeForce RTX 5070", DXVK "Creating device: NVIDIA ... D3D11 FL 12_1".
- Verified AMD mode: only RADV enumerated, DXVK device created on AMD Radeon (RADV STRIX1), upstream image.
- Verified full launcher in performance profile: GPU nvidia -> RDP session after 26s -> close -> VM stopped.
- NOT verified: 3D rendering inside Windows (needs the guest driver install + RDP policy, steps in README).

## Incident 2026-12-09 14:33 — Windows crash in GPU (nvidia) mode
- After installing the VMware SVGA driver (vm3d, w11) in the existing guest, Windows crashed ~34s after RDP login
  (QEMU exited cleanly, no host segfault) and then booted into "Automatic Repair".
- Booting with VM_GPU=off (no VMware adapter -> vm3dmp.sys not loaded) works: desktop reached.
- `.env` set to VM_GPU=off. AMD mode untested with the driver installed (could crash the same way).
- Launcher fixes: xfreerdp rc 1 (Windows restart/shutdown) now waits and reconnects instead of stopping the VM
  mid-restart; container stop during a session -> "may have crashed" error; container log saved to
  ~/.local/state/windows-vm-connect-container.log before `down`.
- NOT verified: the restart/reconnect path (needs a restart from inside Windows).

## Incident 2026-12-09 16:39 — accidental `rm -rf ~` (pasted backup command picked up `~` from the prompt)
Restored: claude 2.1.340 + uv (copied from running processes), Nix profile links (store intact), .bash_profile/.bash_logout
(/etc/skel), Windows launcher + desktop entry (desktop/install.sh), uv tools (conan clearml clearml-agent debugpy-run
mendeley-mcp mcp), lefthook (pnpm -g), Bitwarden + Minecraft (flatpak --user). AppImage menu entries and a new keyring
were recreated by the desktop itself.
User to do (remote installers blocked for the agent): Vite+ (`vp`), codex, robin. GNOME extensions: all 4 back (tilingshell
2026-12-10 via InstallRemoteExtension, layouts kept in dconf; backup ~/.local/state/backups/tilingshell-2026-12-10.dconf). Was:
tilingshell, Vitals, dash-to-dock (Extension Manager). Lost for good: Firefox profile (~/.mozilla, use Firefox Sync),
old GNOME keyring passwords, podman images (~/.local/share/containers), user fonts.
Windows GPU task still open: backup (chattr +C) not done yet; VMware SVGA 3D in Error state, problem code pending.
- T3 Code empty after incident: its connection-catalog.json is encrypted with Electron safeStorage (key in the deleted
  GNOME keyring). Renamed to connection-catalog.json.undecryptable-2026-12-09; app recreated the local connection.
  Data (statev2.sqlite: 26 projects, 287 threads) intact. Other Electron apps using safeStorage may need re-login.

## Home snapshots (2026-12-09)
- snapper "home" config existed but TIMELINE_CREATE=no (root config takes hourly snapshots fine).
- Done with snapper directly (no repo script; user correction): ~/.windows is its own btrfs subvolume so snapper
  skips the VM disk (snapper has no exclude list; nested subvolumes are the standard way). Timeline via
  `sudo snapper -c home set-config TIMELINE_CREATE=yes ...`; snapper-timeline.timer already enabled.
- 2026-12-10: earlier script run stopped after copying data.img; old data complete in ~/.windows.pre-subvolume.
  Small files failed reflink (not No_COW) -> plain cp. Verified 2026-12-10: data.img + 6 state files identical (cmp),
  timeline on (24/7/4/3/0). Old dir removal left to user (root-owned).
- Decision: retention lowered from 10 monthly + 10 yearly because the disk is 84% full and old snapshots pin deleted data.

## NVIDIA GPU debug (2026-12-10)
- Old logs lost with ~/.local. Backup: ~/.windows-backups/2026-12-10-before-gpu-debug (reflink, +C).
- Signing ruled out as root cause in theory: upstream installs the same vm3d.cer + pnputil during setup.
- compose.gpu.yml now passes DEBUG_GPU (.env DEBUG_GPU=Y, temporary) -> vmware-svga debug=on on the host.
- Guest diag: ~/Windows/Drivers/gpu-diag.cmd -> gpu-diag.txt + gpu-dxdiag.txt (problem code, events, setupapi).
- [x] User boots NVIDIA mode + runs gpu-diag.cmd; [x] read results + container log; [ ] fix; [ ] DEBUG_GPU off.
- Result: VMware SVGA 3D Code 10 (CM_PROB_FAILED_START), status 0xC00000C0 (STATUS_DEVICE_DOES_NOT_EXIST).
  Driver trusted + installed (oem21.inf, Dockur cert in Root/TrustedPublisher). Host log: vm3d loads, vmport RPC
  works, reads SVGA caps over vmport (type 0 = 0xddf6ffff), then unloads without touching SVGA registers.
  DXVK on the RTX 5070 is fine -> failure is before rendering, so not NVIDIA-specific.
  Guest: hypervisorlaunchtype Auto, VBS policy loaded (VBS running unknown). gh CLI unauthenticated (keyring loss).
- Experiment: throwaway fresh install with GPU on, ~/.windows-gputest (own subvolume, project wingputest,
  ports 127.0.0.1:8007/3390, 4G RAM). OEM install.bat writes shared/gpu-report.txt (device status + VBS).
  Works -> compare with the user's install. Fails -> upstream issue. Delete ~/.windows-gputest afterwards (agent).
- Fresh install (image 6.06, Win11 25H2 build 26200, VBS off): VMware SVGA 3D OK, vm3dmp RUNNING in NVIDIA mode.
  Host log there continues after caps: "SVGA WDDM Full Display driver ... Device: SVGA2" -> 3D on.
  User install: same caps read, then "unloaded". User state: windows.ver 5.13, own older windows.rom.
- Old ROM (user's windows.rom) in the fresh VM still works -> firmware ruled out. Test VM stopped, own ROM back.
- Next: ~/Windows/Drivers/gpu-fix.cmd (report build + VBS/HVCI, then remove device + delete driver + reinstall,
  report again -> gpu-fix.txt). If still Code 10: VBS off or upgrade to 25H2 based on the report.
- 15:51 user boot (nvidia): 5 min no RDP -> launcher stopped VM. Cause: VirtIO NIC (NetKVM) CM_PROB_FAILED_START
  in GPU mode only (GPU off: RDP up in 34s). Worked in nvidia mode at 10:30. VMware SVGA still Code 10.
  Seen via QEMU sendkey + screendump console. Windows shut down (guest-initiated) at 16:09:50 while agent was typing.
  .env back to VM_GPU=off. VM left running (started by agent, GPU off) for the launcher to attach.

## Fresh install with GPU (2026-12-10, user chose option 3)
- Old install kept: ~/.windows-old-2026-12-10 (subvolume, renamed). New ~/.windows = new subvolume +C.
- ISO was deleted by dockur after the test install -> new download.
- desktop/oem/install.bat (mounted /oem in compose.yml): sets bEnumerateHWBeforeSW (RDP uses GPU). README updated.
- .env VM_GPU=auto (performance -> nvidia). Install started headless by agent with nvidia compose files.
- [x] install done (2nd attempt; 1st stopped by guest power-off at 16:50 during setup) + RDP login OK
- [x] vm3d "SVGA WDDM Full Display driver" + "WDDM 3D is on" in NVIDIA mode; network OK
- Guest power-offs at 16:09, 16:50, 17:10: no docker stop/kill event, exit 0 -> shut down inside Windows.
  Last screen before 17:10 had the Start menu open -> likely someone in the web viewer (asked the user).
- [x] cleanup: DEBUG_GPU removed from .env (default N), ~/.windows-gputest, ~/.windows-backups, ~/Windows/Drivers
- [ ] user connects via launcher and confirms; [ ] files from ~/.windows-old-2026-12-10 when needed; [ ] commit

## VM "crash" during GPU test (2026-12-11)
- 09:46 user ran a GPU tester -> VM gone, QEMU exit 0, no dump, Windows log stops abruptly.
- Cause 1: dockur CPU has hv_passthrough (incl. hv-crash). Blue screen -> guest panic -> QEMU default
  panic action = shutdown. So yesterday's 3 power-offs were probably blue screens too.
- Cause 2: dockur's setup script sets AutoReboot=0 + bcdedit nocrashautoreboot on -> after the dump Windows
  waits on the blue screen ("then you can restart"). Proven with NMI tests (GPU on and off).
  Note: in GPU mode screendump is stale once vm3d runs (showed boot logo during the blue screen).
- [x] compose.yml ARGUMENTS "-action panic=none" -> NMI test: QEMU stays up, minidump written (bugcheck 0x80)
- [x] desktop/oem/install.bat: AutoReboot=1, nocrashautoreboot off (future installs)
- [x] launcher: lost session (rc>=128) waits for RDP login (BOOT_WAIT) before reconnecting; failure count
      resets after a session >60 s
- [x] user ran reg add (AutoReboot=1); bcdedit failed in PowerShell ({current} must be quoted) -> README quoted
- [ ] user reruns bcdedit with "{current}", then reruns the GPU tester
- [ ] read the bugcheck from the dump / event 1001 -> what crashed (vm3d?)

## Decisions
- panic=none (QEMU) instead of CPU_FLAGS=-hv-crash: both give a dump; panic=none keeps dockur's CPU model.
- 12:02 gpu-check (RDP session): VMware SVGA 3D device OK, policy bEnumerateHWBeforeSW=1, AutoReboot=1.
  dxdiag in RDP: VMware adapter "D3D Status: Not Available", feature levels unknown; Edge uses Basic Render.
  -> RDP session cannot render on the VMware adapter. Next: same check in the console session (web viewer,
  VM started headless by agent, since a console login ends the RDP session and the launcher would stop the VM).
- 12-14: VM started headless (nvidia) for the console test; user reported odd internet, no result written.
- 12-16: restarted headless (nvidia). Host internet OK, container internet OK, guest DNS via dnsmasq OK
  (busybox helper in the container's netns), no Tailscale exit node, MTU 1500 everywhere.
  NVIDIA idle 4.4 W. Waiting for the user: console test (web viewer) + gpu-check.ps1.
- 12-16 console test result: bugcheck 0x109 CRITICAL_STRUCTURE_CORRUPTION (PatchGuard), arg4=0, ~4 min after
  boot: 12-14 13:11, 12-16 08:59, 09:03, + 1 more ~10:10. Crash fix works (VM stays up, auto restart, dumps).
  The 12-11 "GPU tester" crash (09:46, boot 09:41) fits the same timing -> probably also 0x109, not the tester.
  Console dxdiag: VMware SVGA 3D D3D Enabled but only FL 9_3 (WDDM 1.1) -> Edge (needs D3D11 FL10+) uses CPU.
- Experiment: GPU off (compose.yml only), watch 15+ min for 0x109. Started ~10:17.
- GPU off: no crash for 15+ min (GPU on: crash ~4 min after each of 4 boots) -> VMware GPU driver is the cause.
- [x] .env VM_GPU=off (user: "without GPU is best for now")

## Decisions
- 2026-12-16 VM_GPU=off. VMware SVGA 3D gives only D3D FL 9_3 and crashes Windows with 0x109 within minutes.
  GPU compose files and crash handling stay in the repo.
- [x] removed gpu-check.ps1/.txt from ~/Windows; README warning: GPU modes not usable (0x109, FL 9_3, no RDP)
- [x] GPU-off watch done: 0 crashes in 24 min (10:15-10:40, user logged in via web viewer)
- 2026-12-16 user: "GPU implementation is useless" -> GPU support removed (supersedes "GPU compose files stay").
  Removed: compose.gpu.yml, compose.nvidia.yml, VM_GPU (launcher, .env, .env.example, install.sh), RDP GPU
  policy in oem/install.bat, README GPU section (now a short "tested and dropped" note), image fedora-windows-nvidia.
  Kept: panic=none, oem AutoReboot, launcher reconnect/restart loop, container log on stop.
  Full GPU state saved in git stash "gpu-experiment-2026-12-16".

# Lessons Learned

- Desktop launchers must not hardcode the repo path or be copied out of the repo: moving the repo
  (`Personal/windows` -> `Personal/repos/windows`) silently broke the launcher (`Terminal=false`, exit before
  any notification). Symlink the launcher and resolve the repo via `readlink -f`; log to a file.
- `nc -z localhost 3389` is not a readiness check for a Docker-published port: docker-proxy accepts
  immediately. Use `xfreerdp +auth-only` instead.
- The user thinks of this as "the Docker container", not a VM. Explain the QEMU-in-Docker layer only when it
  matters for a decision, and keep it short. For GPU, the user wants shared acceleration, not PCI passthrough.
- When testing the launcher: check for a running instance first (the user may be using Windows), never truncate
  the shared log, and close the zenity error dialog of a failed test run, or it blocks on the user's screen.
- "Windows started successfully" in the container log only means the boot loader ran. Check the real guest
  screen with the QEMU monitor (`screendump` via /run/shm/monitor.sock) before concluding Windows is fine.
- Do not ask the user to install guest kernel drivers (e.g. VMware vm3d) on their only Windows install without
  a disk snapshot first: it crashed Windows into Automatic Repair.
- 2026-12-09: never hand the user an `rm -rf ~/...` command to paste. Their paste picked up the starship right
  prompt (`~ took 0s`), turning it into `rm -rf ~/x ~` and wiping ~/.local and old dotfiles. Do deletions
  myself, or design commands that need no rm (e.g. a new dated folder). Never put `~` paths after `rm -rf`.

## System config: use the system tool directly (2026-12-10)
- I wrapped snapper settings in a repo script (desktop/enable-home-snapshots.sh). User: "we use snapper for this".
- Rule: for host setup that a standard tool already manages (snapper, systemd, dnf), give the tool's own commands
  instead of adding a script to an unrelated repo. Only the step the tool cannot do (here: subvolume to exclude the
  VM disk) needs extra commands.

## Driving the user's VM console (2026-12-10)
- I typed PowerShell commands into the user's Windows VM via QEMU `sendkey`; Windows shut down mid-session
  (possibly a stray key outside the PowerShell window). Use sendkey only on throwaway VMs. On the user's VM, ask
  the user to run a script, or show them the web viewer (http://127.0.0.1:8006) instead.
- When a VM "boots slowly", check whether the guest is actually up (screendump) before blaming boot time: here
  Windows was at the desktop and the network adapter had failed.

## VMware GPU mode: QEMU screendump goes stale
Once the vm3d driver runs, `screendump` keeps returning the last firmware frame (boot logo).
It showed "booting" while Windows sat on a blue screen. Check vCPU state with `info registers -a`
(kernel RIPs = Windows is running) or repeat the test with GPU off to see the real screen.

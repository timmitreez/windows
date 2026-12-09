# Lessons Learned

- Desktop launchers must not hardcode the repo path or be copied out of the repo: moving the repo
  (`Personal/windows` -> `Personal/repos/windows`) silently broke the launcher (`Terminal=false`, exit before
  any notification). Symlink the launcher and resolve the repo via `readlink -f`; log to a file.
- `nc -z localhost 3389` is not a readiness check for a Docker-published port: docker-proxy accepts
  immediately. Use `xfreerdp +auth-only` instead.

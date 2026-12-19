# 0077. Patch SteamVR's vrclient.so robust-list check in place, by hand

- Status: Accepted
- Date: 2026-12-19

## Context

Quitting a VR game from the Steam Frame can leave SteamVR broken on
ali-desktop. The chain, from the 2026-12-18 journal and coredumps
(vrcompositor pids 3400269 at 13:39Z and 3812111 at 16:39Z):

1. Proton gets SIGINT on quit. The game dies holding a SteamVR IPC mutex.
2. vrcompositor logs "IPC: recovering abandoned mutex".
3. It then asserts "pthreads futex robust_list is corrupt"
   (`ipcposix.cpp:217`) and aborts with SIGABRT (Fail -203).
4. vrserver SEGVs after it, in `driver_vrlink.so` (pid 3811712, 16:42Z).

This is ValveSoftware/SteamVR-for-Linux#1106. It is unfixed in 2.19.7
(build 27305959), which is both the public and the beta branch on
2026-12-19.

The abort frame is in `vrclient.so`, loaded by `bin/linux64/vrcompositor`.
SteamVR keeps its own glibc-style robust list per thread: mutex `+0x18` is
`prev`, `+0x20` is `next`, and a list entry is `&mutex + 0x20`. When a client
goes away, the slot destructors `rep stos`-zero a mutex that is still held
and still linked. The next lock on that thread finds `head->next->prev !=
head` and asserts. If the assert did not fire, the next unlock would chase
the zeroed node's NULL `next` and segfault.

Rejected alternatives:

- **A watcher that closes games or restarts SteamVR after a disconnect.**
  The owner rejected it on 2026-12-19: a disconnect is often followed by a
  reconnect, and the watcher would kill a session she wants back.
- **WiVRn, Monado or ALVR instead of SteamVR.** All have compatibility
  problems with her games in practice.
- **A drop-in replacement for `vrclient.so`.** It is closed source and
  carries the whole OpenVR client; not practical.
- **`LD_PRELOAD` interposition.** The lock and unlock are internal
  functions, not exported symbols, so there is nothing to interpose.

## Decision

Patch two sites in `vrclient.so`, for build 27305959 only, with a manual,
reversible tool: `pkgs/steamvr-ipc-patch`.

- **Lock (`0x426330`, the assert stub).** The stub is reached only from the
  corrupt-list `jne` at `0x4262d0`. It becomes `head->next = head;
  r12 = head; jmp insert`. The bad node is always the first, so truncating
  there equals resetting the list. The rest of the stub's 66 bytes become a
  code cave.
- **Unlock (`0x4265a6`, 34 bytes).** The unlink skips a node whose `next` is
  NULL (zeroed) and unlinks only when `next->prev == self` and
  `prev->next == self`. The checks live in the cave at `0x42633b`.

`vrcompositor` carries its own copy of the same code, with 20 direct calls
to its lock and 23 to its unlock. No coredump shows it in the abort, but
leaving it unpatched would make the fix partial. Its sites (`0x2d91d0`,
`0x2d9446`) get the same bytes, checked by `objdump`. The harness cannot
load it, because it is an executable, not a library.

The tool refuses any file whose sha256 is not in `patches.json`, checks the
original bytes at each site, refuses while vrserver, vrcompositor or
vrmonitor run, keeps a sha-named backup, and writes atomically. It has
`status`, `apply`, `revert` and `--dry-run`. Nothing runs it automatically:
a SteamVR update replaces the file, and re-patching a new build needs a new
analysis.

## Consequences

- A game quit no longer trips this assert, if the analysis is right. The
  vrserver SEGV in `driver_vrlink.so` may be a separate bug and may remain.
- Robust entries dropped by the reset lose owner-died recovery for that
  thread. Those mutexes were already zeroed by SteamVR, so nothing usable is
  lost.
- The reset drops every entry on that thread's list, including any glibc
  robust mutex the thread holds. glibc's own unlock of such a mutex is
  unguarded and could write through stale pointers. SteamVR is not seen to
  use glibc robust mutexes on these threads, but this is not covered.
- The destructors still zero held mutexes (no "patch C"). Only the list
  handling is repaired.
- Any SteamVR update, or Steam's "Verify integrity", silently restores the
  original. `steamvr-ipc-patch status` then says `original` or `unknown`.
- Patching Valve's binary is for personal use. SteamVR's licence may
  restrict reverse engineering; nothing patched is redistributed.

Verification, 2026-12-19, on copies outside the Steam library:

- `objdump` of the patched file shows both sites as designed, with every
  jump target correct.
- `steamvr-ipc-patch-harness` `dlopen`s a `vrclient.so` and calls the lock
  and unlock directly, with no headset. Unpatched, the zeroed-head and
  zeroed-middle cases segfault. In gdb, zeroed-head reaches the assert stub
  at `0x426330`. Outside SteamVR the assert returns instead of aborting, so
  the run goes on and segfaults in the unlink at `0x4265b8`. That shows the
  unlink guard is needed as well as the lock repair. Patched: all three
  cases pass, and the robust list stays sane.
- Unit tests on a synthetic ELF cover plan, dry-run, apply idempotence,
  revert and refusal of an unknown build.

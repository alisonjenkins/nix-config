# Shell

Almost all the time in a slow script is starting processes. Count them first.

## Profiling

| Question | Command |
|---|---|
| Which line is slow | `PS4='+ $EPOCHREALTIME ${BASH_SOURCE}:$LINENO: ' bash -x script.sh 2>trace.log` |
| Same, without mixing with stderr | `exec 9>trace.log; BASH_XTRACEFD=9`, then `set -x` |
| How many processes | `strace -f -c -e trace=execve,clone,clone3,vfork ./script.sh` |
| Which command waits | `strace -f -r -e trace=execve ./script.sh` |
| Whole script, old against new | `hyperfine --warmup 3 './old.sh' './new.sh'` |
| A command of a few milliseconds | `hyperfine -N 'cmd'`, which leaves out the shell's own start-up |
| Slow shell start-up | `zmodload zsh/zprof` at the top of `.zshrc`, `zprof` at the end |

`-x` prints every expanded argument, **including secrets**. Keep the trace out
of CI logs. Do not call `date` in `PS4`: it starts a process per line, and
then that is what you measure.

## What to change

1. **No process per line of input.** Replace a `while read` loop that calls
   `cut`, `sed` or `grep` with one `awk`, `sed` or `jq` over the whole file.
2. **Use the shell's own features in loops.** `${x##*/}` for `basename`,
   `${x%/*}` for `dirname`, `${x//a/b}` for `sed`, `[[ $x =~ re ]]` for
   `grep -q`, `printf -v` and `mapfile`.
3. **Batch arguments.** `find … -exec cmd {} +` or `xargs -0`, not `\;`.
4. **Call the slow thing once.** One `jq` that prints five fields, one `git`,
   `kubectl` or `nix` call with the output kept in a variable.
5. **Run independent work in parallel.** `xargs -0 -P "$(nproc)" -n 16`.
   Output from several jobs can mix, so write a file per job.
6. **Stop early.** `grep -q`, `grep -m1`, `head -n1`. With `pipefail`, the
   left side can then fail with SIGPIPE.
7. **Drop the pipe.** `<file cmd` for `cat file | cmd`.
8. **`LC_ALL=C` for `sort` and `grep`** on ASCII data. It **changes the sort
   order** and what `[a-z]` matches, so use the same setting on everything
   that reads the result.

Bash 5.3 has `${ cmd; }`, which captures output without a new process. Check
`BASH_VERSION` first. macOS still ships 3.2.

`rg` and `fd` are faster than `grep -r` and `find`, and also skip hidden and
ignored files. Compare with `-uu` (`rg`) or `-HI` (`fd`), or you are timing
less work.

**Know when to stop.** If the loop holds real logic over thousands of items,
rewrite it in Python, Go or Rust.

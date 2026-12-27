# Calling a C library from Blood with blood-bindgen

Tried on 2026-12-27 with blood-bindgen 0.4.0 and Blood 0.0.25 on NixOS
x86-64: a small test library, zlib (86 functions) and SQLite (289 functions).
Generated calls worked for structs, buffers, strings, callbacks, opaque
handles, variadic and inline functions.

## Steps
1. **Generate.** Takes under a second:
   `blood-bindgen generate zlib.h --name zlib --lib z -o zlib`
2. **Read what was skipped.** `zlib/report.json` gives a reason for each.
   - Inline functions: add `--wrap`.
   - Variadic functions: add `--variadic 'my_sum=i32,i32'`. Types are Blood's
     (`i32`), not C's (`int`). The result is called `my_sum_i32_i32`.
   - `va_list` functions and function-like macros are not generated.
3. **Verify.** `blood-bindgen verify zlib --link -L <lib folder>`
4. **Call it.** Put tests in `zlib/src/zlib_tests.blood` and run `blood test`
   in `zlib`. Calls go inside `provide { C } { C.crc32(...) }`.
5. **Use it in an app** as a workspace member, with
   `Dep { name: "zlib", source: .Path { path: "../zlib" }, allow_ffi: true }`.

Never edit the generated files. Run `generate` again instead.

## Reading the results
Each command prints JSON. Exit 0 is good, 1 is wrong bindings, 2 is a bad
call or header. Read `details` as well as `error`.
- **`verify` says "struct layouts differ from C"**: it also said this when the
  linker was broken. Look for a linker message in `details`.
- **`verify --link` lists missing functions**: the header can declare functions
  the installed library was built without. SQLite had 12. The rest still
  work; do not call the listed ones.
- **`check` exits 0 for things it did not check.** A misspelt symbol lands in
  `unchecked`, not `incorrect`. Read `unchecked` every time.
- `check` compares imports written `fn add(a: i32) -> i32 = "c_add"`. It does
  not compare `@c_symbol` imports.
- Neither command checks who frees memory or how long a pointer lives. Read
  the C documentation for that.

## Passing values
| C | Blood |
|---|---|
| `size_t` | `std.ffi.CSize.from_u64(n)`, back with `.to_u64()` |
| `const char *` | `.Some(c"text")` |
| `const T *` array | `.Some([1, 2, 3])` |
| `T *` output buffer | a `Vec`, passed as `mut out`. An array literal is refused |
| struct in and out | `let r: Option<S> = .Some(...)`, passed as `mut r` |
| `NULL` | `.None` |

If an array parameter comes out as a raw `Ptr<T>`, generate again with
`--array FUNCTION.PARAM`.

A callback is a Blood function with a C symbol. List `app_double` in the
app's `ffi.symbols`, then pass `.Some(Mine.double())`:

```blood
extern service Mine {
    @c_symbol("app_double")
    fn double() -> std.ffi.CFn<fn(i32, Option<std.ffi.MutPtr<()>>) -> i32>
}

@c_fn("app_double")
fn double(value: i32, user: Option<std.ffi.MutPtr<()>>) -> i32 { value * 2 }
```

## On NixOS
blood-bindgen was not packaged here when this was written. This shell worked
for generate, verify and run:

```nix
{ pkgs ? import <nixpkgs> { } }:
let
  bbg = pkgs.python3Packages.buildPythonApplication {
    pname = "blood-bindgen";
    version = "0.4.0";
    pyproject = true;
    src = pkgs.fetchFromGitHub {
      owner = "DiegoCraft26";
      repo = "blood-bindgen";
      rev = "4df9a76e239aadd80612f91978b7d1b458d1f91b";
      hash = "sha256-TDeNU2HTNZfF+A6EaMmR7wDacDZJyl5WRQUZ43IFHh0=";
    };
    build-system = [ pkgs.python3Packages.setuptools ];
    dependencies = [ pkgs.python3Packages.libclang ];
    dontCheckRuntimeDeps = true; # nixpkgs names the libclang package "clang"
    makeWrapperArgs = [ "--prefix" "PATH" ":" "${pkgs.clang}/bin" ];
  };
  libs = [ pkgs.zlib ];
in
pkgs.mkShellNoCC {
  packages = [ bbg ];
  CPATH = "${pkgs.lib.getDev pkgs.glibc}/include";
  LIBRARY_PATH = pkgs.lib.makeLibraryPath libs;
  LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath libs;
}
```

- **Do not put `pkgs.clang` in the shell's `packages`.** It also adds the
  unwrapped clang to `PATH`, and then every Blood link fails with
  `cannot find Scrt1.o`, even without a C library.
- `CPATH` fixes `'sys/types.h' file not found`.
- `LIBRARY_PATH` is for linking and `LD_LIBRARY_PATH` is for running. Blood
  refused an absolute `-L` in `ld_flags`, and blood-bindgen drops the one
  pkg-config gives.

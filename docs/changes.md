# Changes

[中文](zh-CN/changes.md) | [English](changes.md)

## Unreleased

- On Windows, the python.org EXE installer accepts mise's boolean pipe-close result
  as well as vfox's numeric zero. A final completion marker is required before
  installing any MSI package, so a failed or partial listing is still rejected.
- When uv moves its minor version link on upgrade, a Python newly linked with
  `vfox link --detect python` keeps running the patch version in its name.
  This also applies to custom directories set with `UV_PYTHON_INSTALL_DIR`.
- On Windows, `vfox link --detect python` now finds installed Python interpreters.
- vfox now selects the Python version specified in `.python-version` even when
  PowerShell writes the file with a UTF-8 or UTF-16 byte order mark (BOM).
- `vfox link --detect python` finds versioned Homebrew formulas such as
  `python@3.13` on macOS and Linux. Selecting one puts its `python3` on
  `PATH` even when Homebrew keeps it in `libexec/bin`.
- Detect no longer offers a Python under `~/.version-fox/cache` as an external installation.
- On Windows, a uv-build install now has `python3.exe`, `python312.exe` and
  `python3.12.exe` (for 3.12) and the matching `pythonw` names, so `python3` runs the
  selected version.
- `vfox install --as <name>` now works for source builds, GraalPy and the python.org
  installer, not only for uv-build archives. The registry entry of a copy describes
  the installed Python under the name of the copy. On Windows, `PATH` now always gets
  both the install directory and its `bin`, so a GraalPy copy is found by any name.
- On Windows, a python.org installer is checked before it is unpacked or run. It needs a
  valid signature by the Python Software Foundation and must be for the requested version
  and architecture; the unsigned installers of 2.5 to 2.5.2 are compared with a pinned
  SHA-256. A mirror that serves any other file now fails the install with
  `Installer rejected`. See [Platforms](platforms.md#windows).
- A source build no longer runs a file in the current directory that is named like the
  requested version, such as `3.11.8`. python-build now gets the full path of its own
  definition, so definitions in `PYTHON_BUILD_DEFINITIONS` directories are not used.
- The version list now places a pre-release or free-threaded build whose final
  release is not listed after every final release. vfox resolves `@latest` from the
  first entry before PreInstall runs, so `vfox install python@latest` now installs
  the newest standard release instead of a newer pre-release such as `3.16.0a3`.
- On Linux, the shebang repair after an install and on `vfox use` works again. GNU find
  rejects the old `-perm +111` test, so 0 files were checked. Scripts are now listed with
  `find -perm -100`, and a `find` that fails is reported with its own message.
- On macOS, `vfox link --detect python` now lists a python.org Python once, as
  `-pythonorg`, instead of also as `-local` or `-system`. A Homebrew Python on an
  Intel Mac is now `-brew` instead of `-local`.
- On Linux and macOS, `vfox search python` lists only the GraalPy names that can be
  installed on the platform. `graalpy-23.0.0` now installs, and `graalpy-dev` is no
  longer listed. The check reads the GraalPy release list from the GitHub API, one
  more request per listing. See [GraalPy](graalpy.md).

## 0.6.5

- Hardened version and installation edge cases: `latest` now ignores pre-releases and
  named implementations, GraalPy and linked-install lists sort by the real release,
  uv/asdf platform suffixes do not leak into `.python-version` requests, and exact
  source builds read the latest pyenv tag. Broken uv-build layouts now expose the
  nested executable through `PATH`, PreUse refuses an install without `bin/python`,
  and Unix build/diagnostic commands quote paths containing spaces or shell characters.
- uv-build now accepts 32-bit host names from vfox: `arm` is matched to `armv7`,
  glibc armv7 builds use `gnueabihf` by default and `gnueabi` on soft-float hosts,
  and Windows `386`/`x86` is matched to `i686`. These builds no longer fall through
  to a source install merely because Go and python-build-standalone use different names.
- The GraalPy release list is retried once without `GITHUB_TOKEN` or `GH_TOKEN`
  when GitHub answers 401. The public release list remains available for expired or
  unrelated tokens, and one warning reports the rejected token.
- PyPy names in the pyenv list are ordered by the Python language release first:
  PyPy 3.12, 3.11, 3.10 and 3.5 no longer drift to the top in release-number order.
- The pyenv list no longer goes through `vault.vfox.dev`. The plugin asks the
  GitHub API for the tag of the latest pyenv release and then for the files of
  `plugins/python-build/share/python-build` at that tag, so the list is whole:
  the old list stopped at 1000 entries and left out names such as `pypy3.11`.
  The source build still clones pyenv at that tag. `GITHUB_TOKEN` or `GH_TOKEN`
  is sent when set, as for GraalPy; if GitHub rejects it with 401, the plugin
  warns and reads the list without it. Both requests are retried like an index; if
  either cannot be read, listing fails as before. See [Versions](versions.md).
- uv-build no longer goes through `vault.vfox.dev`. The plugin reads the latest
  python-build-standalone release from its `latest-release.json` and the builds and
  their SHA-256 from the release's `SHA256SUMS`, both on GitHub and neither through
  the GitHub API. The architecture is matched exactly, as before, so `x86_64` never
  takes an `x86_64_v2`, `v3` or `v4` build. With `VFOX_PYTHON_UV_BUILD_MIRROR` set,
  the archives still come from the mirror, but both files come from GitHub, so a
  mirror that serves other bytes still fails the checksum. If either file cannot
  be read, the request is retried like an index and the install then fails. See
  [Mirror](mirror.md).

## 0.6.4

- Index requests to the uv-build and pyenv indexes are sent again on a network error,
  HTTP 429, a 5xx, or a 200 response that is not the index: up to three attempts in
  all. The wait follows the server's `Retry-After` in seconds when it is at most ten,
  and otherwise one second and then two. A failure that persists still fails the
  install; the default mode does not fall back to a source build for it.
- The uv-build index and pyenv version lists are sorted newest first with one
  comparator. With `VFOX_PYTHON_USE_UV_BUILD=1`, the list used to keep the order
  the index returned, so `latest` depended on that order. The pyenv list compared
  a name with a suffix, such as `3.13.18t`, as if it were `3.13.0`. `latest` now
  picks the newest standard release and skips free-threaded builds, which are
  installed only when named.
- On Linux and macOS, `vfox install python@<version>` now installs a CPython
  release from its prebuilt uv-build archive when the uv-build index lists it,
  and builds from source only when the index does not. Set
  `VFOX_PYTHON_USE_UV_BUILD=0` to keep building every CPython from source, or
  `VFOX_PYTHON_USE_UV_BUILD=1` to use uv-build only. GraalPy, PyPy and Conda
  installs are unchanged. `vfox search python` lists the pyenv names together
  with the CPython releases only uv-build lists. Installs made before this
  change are not touched. A `VFOX_PYTHON_MIRROR` setting keeps CPython on the
  source path, unless `VFOX_PYTHON_UV_BUILD_MIRROR` is set too.
- In the default mode on Linux and macOS, a partial name such as `python@3.12`
  resolves in the uv-build index first, so it installs the newest 3.12 that has an
  archive. An exact name still selects any release, including a newer pyenv patch
  that the index does not list.
- When the pyenv version index cannot be read, the error names the HTTP status
  instead of failing with a Lua concatenation error.
- A partial version such as `python@3.12` now selects a linked install named
  with `-opt`, such as `3.12.8-opt`, and `python@3.13t` selects a linked
  free-threaded install, such as `3.13.1t-uv`. The source suffix is no longer
  read as part of the release.
- A `.python-version` file that names a partial version such as `3.13` follows
  the rule `vfox use` follows: it no longer selects a free-threaded (`t`) or
  pre-release install. `3.13t` still selects a free-threaded install; a
  pre-release needs its full name, such as `3.14.0a4`.
- When two installs share a version, such as `3.12.8-local` and
  `3.12.8-system`, `.python-version`, the `latest_installed` fallback and
  `system` pick the bare name first, then the name that sorts first. Before,
  the choice depended on the order in which the names were listed.
- `system` and the `latest_installed` fallback now choose a regular CPython
  install. Before, they compared release numbers across every installed name,
  so `system` picked `graalpy-24.2.0-system` over `3.12.3-system`, and a
  free-threaded or pre-release install could win on its number alone. Both
  still fall back to any installed name when no CPython install exists. Name a
  free-threaded, pre-release or GraalPy install in full to select it.
- Windows EXE installs no longer ship or run the WiX tools. The MSI packages are
  read from the cabinet inside the installer with `expand.exe`, which ships with
  Windows, and the `bin/` directory is gone. Antivirus software has no WiX tools
  to quarantine. The same MSI packages are installed as before.
- CI: a docs check in `lint.yml` compares the Chinese pages with the English ones. The
  Linux E2E suite installs CPython from uv-build with the default settings in a bare
  Ubuntu 24.04 container, and the Windows test job checks that index retries wait.

## 0.6.3

- When a source build fails, the error names the usual cause, a missing build
  dependency such as `zlib1g-dev`, and links to the platform notes. Without the zlib
  headers, `make install` fails in ensurepip.
- On Windows, `vfox install` stops before the download when python.org publishes no
  installer for the version, such as 3.12.12, instead of failing after the download.
- `vfox use` stops with a reinstall hint when a Python version has no `bin` directory,
  instead of reporting "Now using" for a broken installation.
- When a Windows EXE install fails to extract, the error names a missing WiX
  `dark.exe`, which antivirus software can quarantine, and reports the exit code of
  `dark.exe`.
- Partial versions such as `python@3.12` resolve in `vfox install` and `vfox use` for every
  mode. Install picks the newest stable release that the mode lists (pyenv, python.org or the
  uv-build index); use picks the newest installed match. uv-build installs are recorded under
  their full version, and Windows MSI installs create the same `python3` aliases as EXE installs.
- GraalPy is supported: Oracle GraalVM and Community distributions install from
  Oracle's official archives on Linux, macOS and Windows amd64. The Linux and
  macOS version list still comes from pyenv. Version notes mark the
  distribution. Windows arm64 and 386, and uv-build, remain CPython-only.
- `vfox link --detect python` adopts GraalPy installations and names them
  `graalpy[-community][<python>]-<release>-<source>`.
- Windows GraalPy installs can be registered with `py.exe` through PEP 514;
  `SysVersion` is the Python language version and `WindowedExecutablePath` is
  omitted.
- E2E now includes Linux and Windows container images in `tests/e2e/` that
  install GraalPy from Oracle's archives and check `python`, `pip` and
  `.python-version`, alongside the existing runner matrix.
- `vfox link --detect python` adopts system, uv, pyenv, asdf, mise, Conda,
  Homebrew, Nix, Snap, python.org, Store and py-launcher Pythons (vfox 1.1.0
  or later). Linked versions are named `<version>-<source>`.
- `.python-version` is read through `ParseLegacyFile`, so pyenv and uv projects
  select their Python when vfox enters the directory.
- `PreUse` leaves a linked installation alone instead of checking its packaging
  tools and rewriting its shebangs.
- English and Chinese documentation: versions, uv, linking, platforms, mirrors,
  development and changes.
- CI: checksum-pinned vfox 1.1.0 on Linux and Windows for the offline tests,
  GopherLua layout tests, StyLua, LuaLS, actionlint, Apache license headers,
  and E2E installs on Linux and Windows.
- Apache headers, `.gitattributes` (LF), StyLua, LuaLS and license
  configuration, and new offline tests for Detect, `.python-version`, uv-build,
  the mirror and linked versions.
- E2E coverage for `vfox link --detect python` on Linux and for a project
  `.python-version` on Linux and Windows.
- `VFOX_PYTHON_MIRROR` accepts a URL without a trailing slash and ignores an
  empty value, which is what CI passes for an unset matrix entry.
- Windows installs are registered with `py.exe` through PEP 514 under vfox's
  own `VersionFox` company key by default; set
  `VFOX_PYTHON_REGISTER_PY_LAUNCHER=0` to turn this off. The plugin never writes
  `PythonCore`; `py -3.x` remains PythonCore-only, and vfox versions are selected
  with `py -V:VersionFox/<version>`. `PreUninstall` removes the entry when it
  still points at the version.
- Windows MSI installs of old CPython releases, such as 3.4.4, need the Visual C++
  runtime that the release was built with. When `ensurepip` exits with
  `-1073741515`, the install fails and its output names the missing runtime. The
  x64 redistributable for 3.4 and the install steps are in
  [platforms.md](platforms.md#windows).

## 0.6.2

- Windows installer paths with spaces, percent signs, `!` and single quotes are
  passed through base64 PowerShell commands; targets containing `%` use a
  temporary junction during MSI installation.
- The Windows installer checks exit codes and cleans up temporary files and
  junctions.

## 0.6.1

- Authenticate installer requests and select an available uv-build release for
  the installation smoke test.
- Filter Windows Python versions by the installers python.org actually
  publishes for the architecture.

## 0.6.0

- Add the optional uv-build prebuilt archives with libc detection and SHA-256
  verification.
- Add shebang repair for source and uv-build installs.

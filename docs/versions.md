# Versions

[中文](zh-CN/versions.md) | [English](versions.md)

## Names

A version is a CPython release, such as `3.12.2`, `3.13.1` or `3.14.0a4`, or a
GraalPy release, such as `graalpy-24.2.0`, `graalpy-community-24.2.0` or
`graalpy3.13-25.5.5`. Free-threaded CPython builds end in `t`:

```bash
vfox install python@3.13.1t
vfox install python@3.14.0a4t
vfox install python@graalpy-24.2.0
```

The GraalPy naming is described in [GraalPy](graalpy.md). The release number is
the GraalPy/GraalVM release; the Python language version is separate.

`vfox install` with a bare major installs the newest release of that line;
`vfox use` with one selects the newest installed release, as it does for other
SDKs:

```bash
vfox install python@3.12       # newest 3.12.x available
vfox install python@3.12.2     # the release itself
vfox use python@3.12           # newest installed 3.12.x
```

A partial name resolves in both directions. `PreInstall` picks the newest stable
release that the mode's version list names; in the default mode on Linux and macOS
it first picks the newest match in the uv-build index, and uses the list only when
the index has none. `PreUse` picks the newest installed
name that matches, and a bare name beats the same release with a source suffix
such as `-system`. A plain request never picks a free-threaded (`t`) or
pre-release name, so `python@3.13` is not `python@3.13t`.

For `latest`, vfox takes the first entry of the list `Available` returns and passes
that name to `PreInstall`. The list puts final releases first, newest first: a final
release comes before its pre-release and its free-threaded build, and a pre-release
or free-threaded build whose final release is not listed yet comes after every final
release. So `latest` is the newest standard CPython release the platform lists
whenever the list has one. When `PreInstall` itself receives `latest`, it picks the
first standard CPython release in the list, and stops and asks for a version if there
is none. A free-threaded build such as `3.13.18t` is meant to be installed by its full
name, even when it is newer than every standard release. GraalPy is selected by its
full name. In the default mode on Linux and macOS, `latest` is not resolved in the
uv-build index, so it stays the newest release in the list: it installs from its
archive when the index lists that release, and is built from source, with a line
saying so, when pyenv lists a newer one.

## Where the list comes from

| Platform | Source | What is listed |
| --- | --- | --- |
| Linux, macOS | pyenv's python-build definitions on GitHub; in the default mode also the uv-build index | every release pyenv knows, including CPython, PyPy and Conda, and the GraalPy releases that can be installed on the platform; in the default mode also the CPython releases only uv-build lists |
| Windows | the python.org download page and Oracle's GraalPy releases | stable CPython installers for the running architecture, plus GraalPy amd64 releases |
| any, `VFOX_PYTHON_USE_UV_BUILD=1` | the uv-build index | CPython archives for the platform, architecture and libc |

In the default mode on Linux and macOS, a CPython release that both lists name is
listed once. The newest release comes first, and a final release comes before its
pre-release and its free-threaded build. A pre-release or free-threaded build whose
final release is not listed yet comes after every final release, so the first entry
is a final release whenever one is listed. The source of each install is chosen by
PreInstall, not by the list: see [uv.md](uv.md).

On Windows the plugin reads the download page once and keeps only the exact
installer name for the architecture: `python-<version>-amd64.exe`,
`python-<version>.exe` on 386, or `python-<version>-arm64.exe`, and the matching
MSI names. Source-only security releases, embeddable zips, the Python Manager
and duplicate architecture entries are left out. Releases before 2.5 are not
listed. A pre-release installer whose filename carries a suffix (for example
`python-3.13.0a1-amd64.exe`) does not match the exact stable name and is not
listed; on Windows, use uv-build when a pre-release is needed.

On Linux and macOS the version list is not fetched from python.org. The plugin
asks the GitHub API for the tag of the latest pyenv release, then for the files of
`plugins/python-build/share/python-build` at that tag; every file is a name.
All of them are listed except the GraalPy names that cannot be installed on the
platform; see [GraalPy](graalpy.md). `GITHUB_TOKEN` or `GH_TOKEN`, when set, is sent with
both requests, which raises GitHub's anonymous rate limit; a 403 from GitHub is
not retried, a 429 is retried like any index request, and after either the error
names both variables. A token GitHub rejects with 401, such as an expired one,
does not take the list away: the plugin prints a warning and reads the list
again without it. CPython is built with
`python-build` from that tag; GraalPy is downloaded
from Oracle's release archives and unpacked. Apart from those GraalPy names, this is
the list `pyenv install --list` shows, so it includes non-CPython distributions such as
GraalPy, PyPy and Conda. The plugin only documents and tests CPython and
GraalPy; the other entries are whatever pyenv's definitions provide.
Installing an old CPython release can fail on a modern distribution when its
source no longer compiles; the build output names the missing header or
compiler.

The `Available` result is cached by vfox for 12 hours by default; see vfox's
cache settings if you need to refresh it sooner.

## Installed names

A version installed by this plugin keeps its bare name: `3.12.2`, `3.14.0a4t`
or `graalpy-24.2.0`. The name is what `vfox list python`, `vfox use` and
`vfox uninstall` show and take.

Versions adopted with `vfox link --detect python` add the source, so they do not
collide with the release installed by vfox:

| Source | Example name |
| --- | --- |
| system package manager | `3.12.3-system` |
| `/usr/local` | `3.12.3-local` |
| uv | `3.13.1-uv` |
| pyenv | `3.11.9-pyenv` |
| asdf | `3.12.8-asdf` |
| mise | `3.13.1-mise` |
| Conda | `3.10.14-conda` |
| python.org installer | `3.12.10-pythonorg` |
| Microsoft Store | `3.13.1-store` |
| Homebrew | `3.12.8-brew` |
| Nix | `3.12.8-nix` |
| `/opt` | `3.12.8-opt` |
| Snap | `3.12.8-snap` |
| Scoop | `3.12.8-scoop` |

The suffixes are described in [link.md](link.md). `vfox use python@3.12` still
matches `3.12.3-system` by its version prefix; name the suffix when both a bare
and a linked 3.12 are installed and you want a particular one.

## `.python-version`

`metadata.lua` registers `.python-version` as a legacy version file. When vfox
changes into a directory that has one, the hook selects an installed version:

```text
3.12.8
3.12
cpython-3.12.8
cpython-3.12.8+freethreaded-linux-x86_64-gnu
graalpy-24.2.0
graalpy3.13-community-25.5.5
system
```

- `3.12` selects the newest installed 3.12.x, and like `vfox use` it never
  selects a free-threaded (`t`) or pre-release install. `3.13t` selects a
  free-threaded one; a pre-release needs its full name, such as `3.14.0a4`.
- `cpython-3.12.8` selects `3.12.8`, or its linked `3.12.8-system` when only
  that is installed. When several installs share the version, the bare name
  wins, then the name that sorts first, so `3.12.8-local` is chosen over
  `3.12.8-system`; write the full name to choose another.
- The `+freethreaded` form selects the `t` version.
- `system` selects the newest linked `-system` CPython install that is a
  regular build. A free-threaded or pre-release install needs its full name,
  such as `3.13.1t-system`; GraalPy is selected by its full name too.
- GraalPy names such as `graalpy-24.2.0` and
  `graalpy3.13-community-25.5.5` select the matching installed GraalPy.
- PyPy and other implementations are not handled; neither is a path or a
  `3.12.3/envs/...` entry.
- A version that is not installed selects nothing, so vfox leaves the current
  version in place instead of installing one behind your back.

The file is read for the `specified` strategy. With
`legacyVersionFile.strategy: latest_installed` in vfox's configuration, a
missing or unreadable entry falls back to the newest regular CPython install, or
to the newest installed name when there is none.

## Windows installers

Windows uses the python.org installer rather than compiling. The EXE is used
when python.org publishes `python-<version>-amd64.exe` for the release
(`-arm64.exe` on ARM64, `python-<version>.exe` on 386). The MSI
(`python-<version>.amd64.msi`, `.arm64.msi`, or `python-<version>.msi` on 386)
is used only when there is no EXE. For example, python.org publishes only an EXE
for 3.12.10, and only an MSI for 2.7.18. See [platforms.md](platforms.md#windows)
for the order of the checks.

- `.exe` installers are unpacked with `expand.exe`. The MSIs
  inside are installed into the `python-<version>` directory with `msiexec /quiet /a`; the
  launcher, PATH and pip MSIs are skipped, and pip is bootstrapped with
  `ensurepip`.
- `.msi` installers (older releases) are installed into the `python-<version>` directory
  with `msiexec /quiet /a`, and pip is bootstrapped with `ensurepip`.
- Alias executables such as `python3.exe` and `python3.12.exe` are created next
  to `python.exe`, because the python.org installer normally creates them in a
  shared directory outside the target.
- Paths with spaces, percent signs, `!` and quotes are handled through
  PowerShell commands with base64 arguments; see
  [development.md](development.md).

GraalPy uses a different path: the plugin downloads the official archive from
Oracle's GitHub releases, verifies its SHA-256, and unpacks it. On Linux and
macOS it is a `.tar.gz`; on Windows it is a `graalpy*-windows-amd64.zip`.
`python.exe` stays under `bin`, and pip is installed with the bundled
`ensurepip`. Windows only has amd64. See [GraalPy](graalpy.md).

## uv-build names

In uv-build mode, the version comes from the archive name, and a `freethreaded`
build gets the `t` suffix, so
`cpython-3.13.1+20241016-x86_64-unknown-linux-gnu-freethreaded-install_only_stripped.tar.gz`
is `3.13.1t`. Only CPython builds with an HTTPS archive URL are
listed. With `VFOX_PYTHON_USE_UV_BUILD=1`, a GraalPy version is rejected with a
message that asks you to unset `VFOX_PYTHON_USE_UV_BUILD` or set it to `0`. See
[uv.md](uv.md).

A partial name such as `3.12` or `3.13t` resolves to the newest matching release
in the index, and the install is recorded under the full name, such as `3.12.16`.

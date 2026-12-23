# Mirror

[中文](zh-CN/mirror.md) | [English](mirror.md)

## python.org

`VFOX_PYTHON_MIRROR` points the python.org downloads at a mirror. It must be a
URL with the same tree as `https://www.python.org/ftp/python/`; a trailing
slash is added when it is missing:

```bash
export VFOX_PYTHON_MIRROR=https://mirrors.huaweicloud.com/python/
```

What it changes:

- On Windows, installers are downloaded from
  `<mirror>/<version>/python-<version>-<arch>.exe`, or from
  `<mirror>/<version>/python-<version>.<arch>.msi` when python.org publishes
  only an MSI. The file must be the one python.org publishes for that version: see
  [the installer check](platforms.md#windows). A repackaged or re-signed installer
  stops the install with `Installer rejected`.
- On Linux and macOS, the plugin gives python-build the mirror through
  `PYTHON_BUILD_MIRROR_URL`, so the source archive comes from the mirror.
- The `PreInstall` check for a source release asks the mirror, not python.org.

The version list still comes from pyenv's definitions on GitHub or the
python.org Windows release page; a mirror changes downloads, not which versions exist.

When the variable is set, the plugin also sets
`PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1`. This makes python-build take
python.org URLs from the mirror under the same path. It does not skip checksum
verification for the source build on Linux and macOS: python-build still checks
each source archive against the checksum recorded in pyenv's definition, and a
mirror that serves different bytes fails the build with a checksum mismatch.

On Windows, the plugin checks the installer before it unpacks and runs it, as
described in [Platforms](platforms.md#windows). A mirror that changes the file fails
the install with `Installer rejected`.

### What the mirror needs

The mirror must mirror the files and bytes of
`https://www.python.org/ftp/python/` at the same paths:

```
<mirror>/
  3.12.2/
    Python-3.12.2.tar.xz         # needed on Windows too
    Python-3.12.2.tar.bz2        # when the release only has bz2
    python-3.12.2-amd64.exe      # Windows
  3.4.4/
    Python-3.4.4.tar.xz          # needed on Windows too
    python-3.4.4.amd64.msi       # Windows releases that only have an MSI
```

Not every version has every file. `VFOX_PYTHON_MIRROR` applies to both the
source and the Windows installer paths. A mirror for Linux and macOS needs only
the source archives. A mirror for Windows needs both: `PreInstall` asks for the
source archive to check that the version is released, before it looks for the
installer.

## uv-build

`VFOX_PYTHON_UV_BUILD_MIRROR` mirrors the prebuilt uv-build archives. It must be
HTTPS and must lay archives out as GitHub release downloads:

```
<mirror>/<release>/<filename>
```

The default GitHub URL
`https://github.com/astral-sh/python-build-standalone/releases/download/<release>/<filename>`
becomes `<mirror>/<release>/<filename>`. For example:

```bash
export VFOX_PYTHON_UV_BUILD_MIRROR=https://registry.npmmirror.com/-/binary/python-build-standalone/
```

The plugin verifies each archive with the SHA-256 from the release's
`SHA256SUMS` before unpacking. A mirror that serves different bytes fails the
install with `Checksum error`, which is the intended behaviour: change the
mirror, do not bypass the check.

The mirror carries the archives only. Listing the versions and verifying them
still need GitHub: `latest-release.json` comes from `raw.githubusercontent.com`
and `SHA256SUMS` from `github.com`, even with `VFOX_PYTHON_UV_BUILD_MIRROR` set,
so that the checksum never comes from the server that sends the archive. Where
GitHub is blocked, reach it through `HTTPS_PROXY` (see [Proxies](#proxies)). When
either file cannot be read, the request is retried like any index and the install
then fails; it does not fall back to a source build.

On Linux and macOS, when `VFOX_PYTHON_MIRROR` is not set, the default mode downloads
every CPython archive the index lists through `VFOX_PYTHON_UV_BUILD_MIRROR`, or from
GitHub when that is not set. A `VFOX_PYTHON_MIRROR`
setting keeps CPython on the python.org mirror and builds it from source, unless
`VFOX_PYTHON_UV_BUILD_MIRROR` is set too. A source build still clones pyenv from
GitHub, and neither mirror variable changes that clone. Set
`VFOX_PYTHON_USE_UV_BUILD=0` to build from source, or `VFOX_PYTHON_USE_UV_BUILD=1`
to use uv-build only.

## GraalPy

Neither mirror variable applies to GraalPy. Every platform downloads Oracle's
release archive directly from GitHub and verifies its SHA-256. A proxy is the
supported way to route those downloads. See [GraalPy](graalpy.md).

## Proxies

vfox's HTTP client and python-build's `curl`/`wget` use the usual proxy
variables:

```bash
export HTTPS_PROXY=http://proxy.example:8080
export HTTP_PROXY=http://proxy.example:8080
```

A proxy is simpler than a mirror when only the connection is slow. A mirror
also helps when the download itself is blocked.

## Which variable to use

| Goal | Variable |
| --- | --- |
| python.org installers and source archives | `VFOX_PYTHON_MIRROR` |
| uv-build prebuilt archives | `VFOX_PYTHON_UV_BUILD_MIRROR` |
| uv's own `uv python install` downloads | `UV_PYTHON_INSTALL_MIRROR` |
| Linux libc override for uv-build | `VFOX_PYTHON_UV_LIBC` |

The first two are the plugin's; the uv one belongs to uv and works only when you
run uv yourself. See [uv.md](uv.md).

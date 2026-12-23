# 镜像

[中文](mirror.md) | [English](../mirror.md)

## python.org

`VFOX_PYTHON_MIRROR` 让 python.org 的下载走镜像。它必须是和
`https://www.python.org/ftp/python/` 目录结构相同的地址；结尾没有 `/` 时会
自动补上：

```bash
export VFOX_PYTHON_MIRROR=https://mirrors.huaweicloud.com/python/
```

它会影响：

- Windows 上从 `<镜像>/<版本>/python-<版本>-<架构>.exe` 下载安装包；python.org
  只发布 MSI 时，从 `<镜像>/<版本>/python-<版本>.<架构>.msi` 下载。文件必须是
  python.org 为该版本发布的那一个，见[安装包检查](platforms.md#windows)。重新打包或重新签名的
  安装包会让安装以 `Installer rejected` 停止。
- Linux 和 macOS 上，插件通过 `PYTHON_BUILD_MIRROR_URL` 把镜像交给
  python-build，源码包从镜像下载。
- `PreInstall` 检查源码版本是否存在时，问的是镜像，不是 python.org。

版本列表仍来自 GitHub 上 pyenv 的定义或 python.org 的 Windows 发布页；镜像改变的是下载
地址，不是有哪些版本。

设置这个变量后，插件还会设置 `PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM=1`。
它让 python-build 按相同路径从镜像下载 python.org 的地址。对 Linux 和 macOS 的
源码构建，它不会跳过校验：python-build 仍会用 pyenv 定义里记录的校验和检查每个
源码包，内容不一致时构建会因校验和不匹配而失败。

Windows 上，插件在解包和运行安装包之前会检查它，见[平台](platforms.md#windows)。镜像改动过的文件会让安装以
`Installer rejected` 失败。

### 镜像需要包含什么

镜像必须按相同路径提供与 `https://www.python.org/ftp/python/` 相同的文件和内容：

```
<镜像>/
  3.12.2/
    Python-3.12.2.tar.xz         # Windows 也需要
    Python-3.12.2.tar.bz2        # 只有 bz2 的版本
    python-3.12.2-amd64.exe      # Windows
  3.4.4/
    Python-3.4.4.tar.xz          # Windows 也需要
    python-3.4.4.amd64.msi       # 只有 MSI 的 Windows 版本
```

不是每个版本都有每个文件。`VFOX_PYTHON_MIRROR` 同时作用于源码和 Windows 安装
包路径。只给 Linux 和 macOS 用的镜像只需要源码包。给 Windows 用的镜像两类文件
都需要：`PreInstall` 会先查询源码包来确认版本已发布，然后才查找安装包。

## uv-build

`VFOX_PYTHON_UV_BUILD_MIRROR` 镜像 uv-build 的预编译包。它必须是 HTTPS，并按
GitHub release 下载的结构存放：

```
<镜像>/<release>/<文件名>
```

默认的 GitHub 地址
`https://github.com/astral-sh/python-build-standalone/releases/download/<release>/<文件名>`
会变成 `<镜像>/<release>/<文件名>`。例如：

```bash
export VFOX_PYTHON_UV_BUILD_MIRROR=https://registry.npmmirror.com/-/binary/python-build-standalone/
```

解压前，插件会用该 release 的 `SHA256SUMS` 里的 SHA-256 校验每个包。镜像提供的
字节不一致时安装会以 `Checksum error` 失败，这是有意的：应该换镜像，不要绕过校验。

镜像只提供包本身。列出版本和校验仍然需要访问 GitHub：即使设置了
`VFOX_PYTHON_UV_BUILD_MIRROR`，`latest-release.json` 也来自
`raw.githubusercontent.com`，`SHA256SUMS` 来自 `github.com`，这样校验和永远不会来自
发送包的那台服务器。无法直连 GitHub 时，请通过 `HTTPS_PROXY` 访问（见[代理](#代理)）。
任一文件无法读取时，请求会像索引一样重试，之后安装失败，不会改为源码构建。

在 Linux 和 macOS 上，未设置 `VFOX_PYTHON_MIRROR` 时，默认模式会通过 `VFOX_PYTHON_UV_BUILD_MIRROR` 下载索引列出的每个 CPython 版本的包；未设置它时从 GitHub 下载。
若设置了 `VFOX_PYTHON_MIRROR`，CPython 会保持经 python.org 镜像从源码构建，除非同时设置了 `VFOX_PYTHON_UV_BUILD_MIRROR`。
源码构建仍然从 GitHub 克隆 pyenv，两个镜像变量都不会改变这次克隆。设置 `VFOX_PYTHON_USE_UV_BUILD=0` 可以从源码构建；
设置 `VFOX_PYTHON_USE_UV_BUILD=1` 则只使用 uv-build。

## GraalPy

两个镜像变量都不适用于 GraalPy。所有平台都直接从 GitHub 下载 Oracle 的发布
压缩包，并校验 SHA-256。需要走代理时用下面的代理变量。见
[GraalPy](graalpy.md)。

## 代理

vfox 的 HTTP 客户端和 python-build 的 `curl`/`wget` 都认常用的代理变量：

```bash
export HTTPS_PROXY=http://proxy.example:8080
export HTTP_PROXY=http://proxy.example:8080
```

如果只是连接慢，代理比镜像简单；下载本身被封锁时，镜像更有用。

## 用哪个变量

| 目的 | 变量 |
| --- | --- |
| python.org 安装包和源码包 | `VFOX_PYTHON_MIRROR` |
| uv-build 预编译包 | `VFOX_PYTHON_UV_BUILD_MIRROR` |
| uv 自己 `uv python install` 的下载 | `UV_PYTHON_INSTALL_MIRROR` |
| uv-build 的 Linux libc 覆盖 | `VFOX_PYTHON_UV_LIBC` |

前两个属于插件；uv 那个属于 uv，只在你亲自运行 uv 时生效。详见
[uv.md](uv.md)。

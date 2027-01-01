# uv 与 uv-build

[中文](uv.md) | [English](../uv.md)

这里有两个互不相干的东西都叫 uv：

1. **uv-build** 是这个插件可以安装的预编译 CPython 包，用来代替源码编译或
   Windows 安装包。它不需要编译器或构建依赖。
2. **uv 这个工具** 会在 `uv python dir` 下安装、管理自己的 Python。
   `vfox link --detect python` 会纳入这些 Python，两个工具可以共用一个解释器。

## uv-build

在 Linux 和 macOS 上，CPython 默认使用 uv-build：索引列出该版本时，插件安装它的预编译包；
否则用 pyenv 从源码编译。部分版本号先在索引里解析，所以 `python@3.12` 装的是索引列出的最新 3.12，
`python@3.13t` 装的是索引列出的最新 3.13 自由线程版本。只有索引没有列出的版本系列，才会改用
`vfox search python` 列出的列表，并从源码编译：

```bash
vfox install python@3.12
```

这条路径不需要源码构建所需的任何 `apt` 包，也不需要 `sudo`。源码构建仍然需要它们，
见 [平台](platforms.md#linux-构建依赖)。

索引只列出部分版本，通常是每个版本线的最新补丁版。pyenv 列出的补丁版比索引新时，`python@3.12` 仍然安装索引列出的最新补丁版；较新的补丁版只有写出精确版本号时才会从源码编译。

`latest` 不在索引里解析：它仍是列表里最新的常规版本（跳过自由线程版）。pyenv 列出的版本比索引新时，它会从源码编译。

`VFOX_PYTHON_USE_UV_BUILD` 决定使用哪种模式：

- 未设置：索引列出的 CPython 版本用 uv-build，其他 CPython 版本用源码构建；GraalPy、PyPy 和 Conda 保持各自的路径。当设置了 `VFOX_PYTHON_MIRROR`
  且未设置 `VFOX_PYTHON_UV_BUILD_MIRROR` 时，CPython 是经 python.org 镜像的源码构建，
  因为 uv-build 的下载会来自 GitHub。
- `0`、`false`、`no` 或 `off`：在 Linux 和 macOS 上源码构建。
- `1`、`true`、`yes` 或 `on`：只用 uv-build。索引里没有列出的版本会报错。

索引请求遇到网络错误、HTTP 429 或 5xx 状态码，或者 200 响应里不是索引（比如强制门户的页面）时会重发，总共最多三次。重试前，如果服务器返回了 `Retry-After` 头且不超过 10 秒，就等待它指定的秒数；否则依次等待 1 秒和 2 秒。超过 10 秒的 `Retry-After` 不等待：请求立即失败，错误信息里写明服务器要求的等待时间。HTTP 日期格式的 `Retry-After` 不会被读取。其他状态码（如 404）不重试。重试后仍无法读取索引，安装会失败，并提示 `VFOX_PYTHON_USE_UV_BUILD=0`，因此不会在没有说明的情况下开始源码构建。

在默认模式下，如果索引在该平台上没有这个版本的包（比如索引不覆盖某个架构），安装会改为源码构建，并打印一行说明。在 Linux 上，如果无法识别 libc，默认模式同样从源码构建；要使用 uv-build，请设置 `VFOX_PYTHON_UV_LIBC`。

插件从
`https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json`
读取 python-build-standalone 的最新 release，再读取该 release 的 `SHA256SUMS`
（GitHub 上的 release 下载文件）。这两个请求都不经过 GitHub API。`SHA256SUMS`
里的包名给出每个构建的版本、平台、架构和 libc；插件只保留当前机器的构建，架构
必须完全一致，所以 `x86_64` 上不会选中 `x86_64_v2`、`v3` 或 `v4` 的构建。插件把
包地址和 `SHA256SUMS` 里的 SHA-256 交给 vfox。vfox 下载、校验、解压，再调用
`PostInstall`：

- Unix 上，如果 `bin` 里脚本的 shebang 指向临时构建目录，会被修正。
- Windows 上，如果包里带了 `ensurepip` 却没有 pip 命令，会安装 pip，并生成
  `pip.cmd`、`pip3.cmd` 两个 shim。
- Windows 上，`python.exe` 会复制为 `python3.exe`、`python312.exe` 和
  `python3.12.exe`（以 3.12 为例），`pythonw.exe` 会复制为对应的 `pythonw` 名称，
  这样 `python3` 运行的就是这个版本。

归档由 vfox 下载，不由插件下载。vfox 1.1.0 没有下载重试的设置，插件也无法重试下载，所以下载失败时请重新运行安装。上面描述的重试只作用于索引请求。

列表里只有 CPython 的包。GraalPy 和其他实现不在 uv-build 里。设置
`VFOX_PYTHON_USE_UV_BUILD=1` 时，执行 `vfox install python@graalpy-24.2.0` 会失败，
并提示取消该变量或把它设为 `0`。不设置该变量时，GraalPy 从 Oracle 的压缩包安装，
见 [GraalPy](graalpy.md)。插件按这个顺序优先：

1. `install_only_stripped`
2. `install_only`
3. `pgo+lto-full`
4. 其他非调试包
5. 其他扩展名受支持的包

`freethreaded` 构建会变成带 `t` 的版本，版本取自包名：
`cpython-3.13.18+20261208-...-freethreaded-install_only_stripped.tar.gz` 的版本是 `3.13.18t`。
包地址必须是 HTTPS；没有可用 SHA-256 的构建会直接安装失败，而不是不校验就下载。

### 平台与 libc

构建按操作系统、架构以及（Linux 上）包名里的 libc 匹配。macOS 和 Windows 的包名不带 libc，
所以在这两个系统上 `VFOX_PYTHON_UV_LIBC` 会被忽略：

| 变量 | 作用 |
| --- | --- |
| `VFOX_PYTHON_USE_UV_BUILD` | 未设置：索引列出该 CPython 版本时用 uv-build，否则源码构建。`0`、`false`、`no` 或 `off`：源码构建。`1`、`true`、`yes` 或 `on`：只用 uv-build |
| `VFOX_PYTHON_UV_LIBC` | `gnu` 或 `musl`，覆盖 Linux 的识别结果；在 macOS 和 Windows 上忽略 |
| `VFOX_PYTHON_UV_BUILD_MIRROR` | 让预编译包走镜像下载 |

Linux 上先运行 `ldd --version`，再找 musl 的加载器，最后问
`getconf GNU_LIBC_VERSION`。都失败时，`VFOX_PYTHON_USE_UV_BUILD=1` 打印警告并按 `gnu` 处理；默认模式则改为源码构建。识别不对时设置
上面的变量。

镜像必须是 HTTPS 地址，并按 `<镜像>/<release>/<文件名>` 镜像 GitHub 的 release
下载。默认的 GitHub 地址会变成 `https://mirror.example/<release>/<文件名>`：

```bash
export VFOX_PYTHON_UV_BUILD_MIRROR=https://registry.npmmirror.com/-/binary/python-build-standalone/
```

它和 `VFOX_PYTHON_MIRROR` 不是一回事；后者镜像 python.org 的 FTP 目录，见
[mirror.md](mirror.md)。

## uv 管理的 Python

`uv python install` 把 CPython 下载到 uv 自己的目录：

```bash
uv python install 3.12
uv python dir
```

默认目录在 Windows 上是 `%APPDATA%\uv\python`，其他系统上是
`$XDG_DATA_HOME/uv/python` 或 `~/.local/share/uv/python`。
`UV_PYTHON_INSTALL_DIR` 可以改。`vfox link --detect python` 会问
`uv python dir`（也认这个变量），把每个安装列成 `-uv` 名字：

```bash
vfox link --detect python
# 3.13.1-uv  ~/.local/share/uv/python/cpython-3.13.1-linux-x86_64-gnu
```

**未发布。** uv 还会保留一个次版本链接。例如，`cpython-3.13-linux-x86_64-gnu`
会随升级指向新的补丁版本。链接 `3.13.1-uv` 时，vfox 记录的是
`cpython-3.13.1-linux-x86_64-gnu` 目录，所以升级后选中它仍然运行 3.13.1。

安装仍然归 uv 所有。vfox 只是链接它，像别的版本一样选中它，卸载时只删链接。
详见 [link.md](link.md)。

## 让 uv 使用 vfox 选中的解释器

uv 默认优先使用自己管理的 Python。所以 vfox 已经选中同一个 CPython 版本时，
`uv venv` 还可能再下载一份。让 uv 优先用 `PATH` 上的解释器：

```bash
export UV_PYTHON_PREFERENCE=system
uv venv --python 3.12
```

`system` 表示“优先用非 uv 的解释器，没有匹配的再退回 uv 管理的版本”。
`only-system` 则绝不下载，没有匹配项就失败。`managed` 是 uv 的默认值，优先
uv 自己的副本；`only-managed` 完全不用系统解释器。

要固定某一个解释器，不管优先级：

```bash
uv venv --python "$(command -v python3)"
# 或者
UV_PYTHON=/path/to/python uv venv
```

`UV_PYTHON` 也可以写版本请求；由 `UV_PYTHON_PREFERENCE` 决定用哪个安装来满足。

`.python-version` 是双向的：uv 读写它，vfox 切换进项目目录时也读它。所以用 uv
建的项目，在 vfox 里会打开同一个版本——前提是这个版本已安装，而且名字能匹配
文件里的请求。文件里写路径或 PyPy 时，vfox 不选任何版本。

## 最佳实践

- 每个解释器只认一个主人。要么 vfox 安装，要么 uv 安装后由 vfox 链接；不要
  为同一个版本留一份 vfox 副本和一份 uv 副本。
- 不要用 `uv pip install --system` 往 uv 的基础 Python 里装项目依赖，也不要
  往链接进来的系统 Python 里装。创建虚拟环境：

  ```bash
  uv venv
  uv pip install requests
  ```

- Debian 和 Ubuntu 的系统 Python 是 externally managed（PEP 668）。
  `uv venv` 是最快的可写环境方案；`python3 -m venv` 要先装 `python3-venv`。
- 要让 uv 使用 vfox 选中的 Python，在 Shell 或项目环境里设置
  `UV_PYTHON_PREFERENCE=system`。机器上还依赖 uv 下载 vfox 没有的版本时，不要
  设成 `only-system`。
- 用 `UV_PYTHON_INSTALL_MIRROR` 镜像 uv 自己的 Python 下载，用
  `VFOX_PYTHON_UV_BUILD_MIRROR` 镜像本插件的 uv-build 包。两者是不同的下载
  路径。
- `.python-version` 提交 `3.12`、`cpython-3.12.8` 这样的版本，不要写某台机器
  的路径，两个工具才能都解析。

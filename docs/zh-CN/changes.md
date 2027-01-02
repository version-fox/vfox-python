# 变更记录

[中文](changes.md) | [English](../changes.md)

## 未发布

- 在 Windows 上，python.org EXE 安装程序现在同时接受 mise 的布尔型管道关闭结果
  和 vfox 的数字零。安装任何 MSI 包之前仍必须收到最后的完成标记，因此失败或不完整的
  包列表会继续被拒绝。
- 用 `vfox link --detect python` 新链接的 uv 解释器会保留名称中的补丁版本。
  即使 uv 升级后移动了次版本链接，原来的选择也不会跟着变。
  用 `UV_PYTHON_INSTALL_DIR` 自定义安装目录时也一样。
- 在 Windows 上，`vfox link --detect python` 现在能找到已安装的 Python 解释器。
- 即使 PowerShell 写入的 `.python-version` 文件带有 UTF-8 或 UTF-16 字节顺序标记（BOM），
  vfox 现在也能选中其中指定的 Python 版本。
- 在 macOS 和 Linux 上，`vfox link --detect python` 现在能找到 `python@3.13` 等
  带版本号的 Homebrew 配方。切换版本时，即使 Homebrew 将 `python3` 放在
  `libexec/bin` 下，也会将其所在目录加入 `PATH`。
- Detect 不再将 `~/.version-fox/cache` 下的 Python 作为外部安装提供。
- Windows 上，uv-build 安装现在带有 `python3.exe`、`python312.exe` 和 `python3.12.exe`（以 3.12 为例），
  以及对应的 `pythonw` 名称，因此 `python3` 运行的就是所选版本。
- `vfox install --as <名字>` 现在也支持源码构建、GraalPy 和 python.org 安装包，不再只支持 uv-build
  归档。副本的注册表条目以副本的名字登记，内容描述实际安装的 Python。Windows 上，`PATH` 现在总是
  同时加入安装目录和其中的 `bin`，所以 GraalPy 副本叫什么名字都能找到。
- Windows 上，python.org 安装包在解包或运行之前会先经过检查：必须带有 Python Software Foundation 的
  有效签名，并且版本和架构与请求的一致；2.5 到 2.5.2 没有签名的安装包则与固定的 SHA-256 比较。镜像提供
  其他文件时，安装现在会以 `Installer rejected` 失败。见[平台](platforms.md#windows)。
- 源码构建不再运行当前目录下与所请求版本同名的文件（如 `3.11.8`）。现在传给 python-build 的是它
  自带定义文件的完整路径，因此 `PYTHON_BUILD_DEFINITIONS` 目录里的定义不会被使用。
- 版本列表现在会把尚未有正式版的预发布版或自由线程版排在所有正式版之后。vfox 在运行 PreInstall
  之前就按第一条解析 `@latest`，因此 `vfox install python@latest` 现在会安装最新的标准正式版，
  而不是更新的预发布版（如 `3.16.0a3`）。
- Linux 上，安装后和 `vfox use` 时的 shebang 修复重新生效。GNU find 不接受原来的 `-perm +111`，
  所以之前检查了 0 个文件。现在用 `find -perm -100` 列出脚本；`find` 失败时，警告里会带上它自己的错误信息。
- macOS 上，`vfox link --detect python` 现在只把 python.org 的 Python 列出一次，后缀为 `-pythonorg`，
  不再另外列为 `-local` 或 `-system`。Intel Mac 上 Homebrew 的 Python 现在是 `-brew`，不再是 `-local`。
- Linux 和 macOS 上，`vfox search python` 只列出当前平台能安装的 GraalPy 版本名。`graalpy-23.0.0`
  现在可以安装，`graalpy-dev` 不再列出。这项检查会从 GitHub API 读取 GraalPy 发布列表，每次列出版本
  多一个请求。见 [GraalPy](graalpy.md)。

## 0.6.5

- 加固版本与安装边界：`latest` 不再选中预发布版或命名实现；GraalPy 与链接安装按真实发布版本排序；uv/asdf 平台后缀不会泄漏进 `.python-version` 请求；精确源码安装会读取最新 pyenv tag。uv-build 的嵌套安装目录现在会正确加入 `PATH`，`PreUse` 会拒绝缺少 `bin/python` 的损坏安装，Unix 构建和诊断命令会引用含空格或 shell 字符的路径。
- uv-build 现在会识别 vfox 报出的 32 位主机名：将 `arm` 匹配为 `armv7`，glibc armv7 构建默认使用 `gnueabihf`，软浮点主机使用 `gnueabi`，Windows 的 `386`/`x86` 匹配为 `i686`。Go 与 python-build-standalone 使用不同名字时，不再因此回退到源码构建。
- GitHub 对 GraalPy 发布列表以 401 响应时，插件会再请求一次并去掉 `GITHUB_TOKEN` 或 `GH_TOKEN`。过期或不适用的令牌不会再隐藏公开发布列表，并且只报告一次被拒绝的令牌警告。
- pyenv 列表中的 PyPy 名字现在先按 Python 语言版本排序：PyPy 3.12、3.11、3.10 和 3.5 不再按实现的版本号依次漂到最前面。
- pyenv 列表不再经过 `vault.vfox.dev`。插件先向 GitHub API 询问 pyenv 最新 release 的 tag，再读取该 tag 下 `plugins/python-build/share/python-build` 里的文件，所以列表是完整的：旧列表在 1000 条处截断，漏掉了 `pypy3.11` 等名字。源码构建仍然在这个 tag 上克隆 pyenv。设置了 `GITHUB_TOKEN` 或 `GH_TOKEN` 时会带上它，和 GraalPy 一样；如果 GitHub 以 401 拒绝它，插件会给出警告并在不带令牌的情况下读取列表。两个请求都像索引一样重试；任一请求无法读取时，列出版本会和以前一样失败。见[版本](versions.md)。
- uv-build 不再经过 `vault.vfox.dev`。插件从 python-build-standalone 的 `latest-release.json` 读取最新 release，再从该 release 的 `SHA256SUMS` 读取构建和它们的 SHA-256；两个文件都在 GitHub 上，都不经过 GitHub API。架构仍然完全匹配，所以 `x86_64` 不会选中 `x86_64_v2`、`v3` 或 `v4` 的构建。设置了 `VFOX_PYTHON_UV_BUILD_MIRROR` 时，包仍从镜像下载，但这两个文件都来自 GitHub，因此提供不同字节的镜像仍会校验失败。任一文件无法读取时，请求会像索引一样重试，之后安装失败。见[镜像](mirror.md)。

## 0.6.4

- uv-build 和 pyenv 索引的请求遇到网络错误、HTTP 429、5xx，或 200 响应不是索引时会重发：总共最多三次。等待时间跟随服务器的 `Retry-After`（秒数，不超过 10 秒），否则依次为 1 秒和 2 秒。持续失败仍会使安装失败；默认模式不会因此改为源码构建。
- uv-build 索引和 pyenv 版本列表现在用同一个比较函数从新到旧排序。过去 `VFOX_PYTHON_USE_UV_BUILD=1`
  的列表保留索引返回的顺序，`latest` 依赖这个顺序；pyenv 列表则把带后缀的名字（如 `3.13.18t`）当成
  `3.13.0` 来比较。`latest` 现在选最新的常规版本，并跳过自由线程版；自由线程版只有写出名字时才会安装。
- 在 Linux 和 macOS 上，`vfox install python@<版本>` 现在会在 uv-build 索引列出某个 CPython 版本时，
  从它的 uv-build 预编译包安装；只有索引没有列出时才从源码构建。设置 `VFOX_PYTHON_USE_UV_BUILD=0`
  可以让每个 CPython 都从源码构建，设置 `VFOX_PYTHON_USE_UV_BUILD=1` 则只使用 uv-build。GraalPy、
  PyPy 和 Conda 的安装保持不变。`vfox search python` 会把 pyenv 的名字和只有 uv-build 列出的 CPython 版本一起列出。
  此变更之前已完成的安装不会被改动。若设置了 `VFOX_PYTHON_MIRROR`，CPython 保持走源码构建的路径，
  除非同时设置了 `VFOX_PYTHON_UV_BUILD_MIRROR`。
- 在 Linux 和 macOS 的默认模式下，部分版本号（如 `python@3.12`）先在 uv-build 索引里解析，
  所以会安装索引列出的最新 3.12 预编译包。精确版本号仍可选中任何版本，包括索引里没有的较新 pyenv 补丁版。
- 无法读取 pyenv 版本索引时，报错会写出 HTTP 状态码，而不是因为 Lua 字符串拼接错误而失败。
- 部分版本号（如 `python@3.12`）现在会选中名字带 `-opt` 的链接安装，如 `3.12.8-opt`；
  `python@3.13t` 会选中自由线程的链接安装，如 `3.13.1t-uv`。来源后缀不再被当作版本的一部分。
- `.python-version` 中的部分版本号（如 `3.13`）与 `vfox use` 遵循同一规则：不再选中自由线程
  （`t`）或预发布版。`3.13t` 仍然选中自由线程版本；预发布版请写完整名字，如 `3.14.0a4`。
- 两个安装的版本号相同（如 `3.12.8-local` 和 `3.12.8-system`）时，`.python-version`、`system`
  和 `latest_installed` 的回退都先选裸版本，其余按名字排序取第一个，不再取决于名字的列出顺序。
- `system` 和 `latest_installed` 的回退现在只选常规的 CPython 安装。过去它们把所有已安装名字的版本号放在一起比较，
  所以 `system` 会选中 `graalpy-24.2.0-system` 而不是 `3.12.3-system`，自由线程和预发布版也可能仅凭版本号更大而被选中。
  没有 CPython 安装时，回退仍然选已安装的任意名字。要选中自由线程、预发布版或 GraalPy，请写完整名字。
- Windows 上的 EXE 安装不再携带或运行 WiX 工具。插件用 Windows 自带的 `expand.exe` 从安装包里解出 MSI，
  `bin/` 目录已移除。杀毒软件因此没有 WiX 工具可以隔离。安装的 MSI 与以前相同。
- CI：`lint.yml` 里的文档检查会比较中文页与英文页的结构。Linux 的 E2E 套件在没有构建包的
  Ubuntu 24.04 容器里，用默认设置从 uv-build 安装 CPython；Windows 测试任务会检查索引重试是否真的等待。

## 0.6.3

- 源码构建失败时，报错会指出常见原因：缺少构建依赖，例如 Debian/Ubuntu 上的 `zlib1g-dev`，并链接到
  平台说明。没有 zlib 头文件时，`make install` 会在 ensurepip 步骤失败。
- Windows 上，如果 python.org 没有某个版本的安装包（如 3.12.12），`vfox install` 会在下载前
  停止，不再等下载完成后才失败。
- `vfox use` 遇到缺少 `bin` 目录的 Python 版本时会停止并提示重新安装，不再对损坏的安装报告
  “Now using”。
- Windows EXE 安装解压失败时，错误信息会指出缺失的 WiX `dark.exe`（杀毒软件可能会把它隔离），
  并报告 `dark.exe` 的退出码。
- 部分版本号（如 `python@3.12`）在所有模式下都能用于 `vfox install` 和 `vfox use`：安装选出该模式
  列出的最新稳定版（pyenv、python.org 或 uv-build 索引），使用则选出已安装的最新匹配项。uv-build
  安装记录完整版本名，Windows 的 MSI 安装和 EXE 安装一样创建 `python3` 别名。
- 支持 GraalPy：Linux、macOS 和 Windows amd64 都从 Oracle 官方的发布压缩包安装
  Oracle GraalVM 和 Community 两种发行版；Linux 和 macOS 的版本列表仍然来自
  pyenv。版本备注会标出发行版。Windows arm64/386 和 uv-build 仍然只支持
  CPython。
- `vfox link --detect python` 会纳入 GraalPy，命名为
  `graalpy[-community][<python>]-<release>-<来源>`。
- Windows 上的 GraalPy 安装可以按 PEP 514 注册给 `py.exe` 使用；`SysVersion`
  是 Python 语言版本，不写 `WindowedExecutablePath`。
- E2E 新增 `tests/e2e/` 下的 Linux 和 Windows 容器镜像，从 Oracle 的发布包
  安装 GraalPy，并检查 `python`、`pip` 和 `.python-version`，与原有 runner
  矩阵并存。
- `vfox link --detect python` 纳入系统、uv、pyenv、asdf、mise、Conda、
  Homebrew、Nix、Snap、python.org、Store 和 py 启动器的 Python（需要 vfox
  1.1.0 或更高版本）。链接进来的版本命名为 `<版本>-<来源>`。
- 通过 `ParseLegacyFile` 读取 `.python-version`，vfox 进入目录时，为 pyenv 和
  uv 写的项目会选中自己的 Python。
- `PreUse` 不再检查链接安装的打包工具，也不再改它的 shebang。
- 中英文文档：版本、uv、链接、平台、镜像、开发和变更记录。
- CI：Linux 和 Windows 上用校验和固定的 vfox 1.1.0 跑离线测试，加 GopherLua
  布局测试、StyLua、LuaLS、actionlint、Apache 许可证头，以及 Linux 和
  Windows 的 E2E 安装。
- Apache 头、`.gitattributes`（LF）、StyLua、LuaLS 和许可证配置，以及
  Detect、`.python-version`、uv-build、镜像和链接版本的新离线测试。
- E2E 覆盖 Linux 上的 `vfox link --detect python`，以及 Linux 和 Windows
  上的项目 `.python-version`。
- `VFOX_PYTHON_MIRROR` 允许结尾不带 `/`，并忽略空值（CI 对未设置的矩阵项
  会传空值）。
- Windows 安装默认会按 PEP 514 注册到 vfox 自己的 `VersionFox` company key，供
  `py.exe` 使用；设置 `VFOX_PYTHON_REGISTER_PY_LAUNCHER=0` 可以关闭。插件不写
  `PythonCore`；`py -3.x` 仍然只选 PythonCore，vfox 的版本用
  `py -V:VersionFox/<版本>` 选中。`PreUninstall` 在注册项仍指向该版本时删除它。
- Windows 上老版本的 MSI 安装（如 3.4.4）需要该版本构建时对应的 Visual C++ 运行库。
  `ensurepip` 以退出码 `-1073741515` 退出时，安装失败，输出会指出缺少的运行库；3.4 的 x64
  运行库和安装步骤见 [平台](platforms.md#windows)。

## 0.6.2

- Windows 安装路径中的空格、百分号、`!` 和单引号通过 base64 PowerShell 命令
  传递；目标含 `%` 时，MSI 安装期间使用临时 junction。
- Windows 安装检查退出码，并清理临时文件和 junction。

## 0.6.1

- 安装请求带认证，安装冒烟测试选择一个可用的 uv-build 版本。
- 按 python.org 实际为当前架构发布的安装包过滤 Windows Python 版本。

## 0.6.0

- 增加可选的 uv-build 预编译包，支持 libc 识别和 SHA-256 校验。
- 源码和 uv-build 安装后修复 shebang。

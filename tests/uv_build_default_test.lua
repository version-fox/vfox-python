-- Copyright 2026 Han Li and contributors
--
-- Licensed under the Apache License, Version 2.0 (the "License");
-- you may not use this file except in compliance with the License.
-- You may obtain a copy of the License at
--
--   http://www.apache.org/licenses/LICENSE-2.0
--
-- Unless required by applicable law or agreed to in writing, software
-- distributed under the License is distributed on an "AS IS" BASIS,
-- WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
-- See the License for the specific language governing permissions and
-- limitations under the License.

-- With VFOX_PYTHON_USE_UV_BUILD unset, Linux and macOS install a CPython release
-- from its uv-build archive when the index lists it, and build any other release
-- from source. A partial request resolves in the index first. Available keeps every
-- pyenv name and adds the uv-only CPython releases. VFOX_PYTHON_USE_UV_BUILD=0 keeps
-- the source build, and =1 stays strict.
local test = require("vfox.test")
local json = require("json")

local realOpen, realPopen = io.open, io.popen

local PREFIX = "https://github.com/astral-sh/python-build-standalone/releases/download/20260101"
local UV_INDEX =
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
local SHA256SUMS = PREFIX .. "/SHA256SUMS"
local PYENV_RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local PYENV_TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.6.0:plugins/python-build/share/python-build"

--- A SHA256SUMS line for a build. The platform defaults to x86_64 Linux with glibc.
local function uvBuild(version, variant, checksum, platform)
    return string.rep(checksum, 64)
        .. "  cpython-"
        .. version
        .. "+20260101-"
        .. (platform or "x86_64-unknown-linux-gnu")
        .. "-"
        .. (variant == "freethreaded" and "freethreaded-" or "")
        .. "install_only_stripped.tar.gz"
end

local state = {
    requests = {},
    uvStatus = 200,
    pyenvStatus = 200,
    uvItems = {
        uvBuild("3.12.16", "default", "1"),
        uvBuild("3.13.18", "default", "2"),
        uvBuild("3.13.18", "freethreaded", "3"),
        uvBuild("3.16.0", "default", "4"),
        uvBuild("3.16.0a2", "default", "5"),
        -- The macOS and Windows builds are listed on their own OS only.
        uvBuild("3.12.16", "default", "6", "aarch64-apple-darwin"),
        uvBuild("3.12.16", "default", "7", "x86_64-pc-windows-msvc"),
        -- 32-bit ARM Linux and Windows builds use their own arch and ELF/ABI names.
        uvBuild("3.12.16", "default", "8", "armv7-unknown-linux-gnueabihf"),
        uvBuild("3.12.16", "default", "9", "armv7-unknown-linux-gnueabi"),
        uvBuild("3.12.16", "default", "a", "i686-pc-windows-msvc"),
    },
}

-- 3.13.19 is a pyenv-only patch that the index does not list. A partial request
-- for 3.13 takes the index's 3.13.18; only the exact name selects 3.13.19.
-- 3.16-dev is a pyenv development snapshot: it must not be the newest entry.
local pyenvVersions =
    { "2.7.18", "3.12.16", "3.13.18", "3.13.18t", "3.13.19", "3.16-dev", "pypy3.10-7.3.15", "graalpy-24.2.0" }

local function http(request)
    table.insert(state.requests, request.url)
    if request.url == PYENV_RELEASE then
        if state.pyenvStatus ~= 200 then
            return { status_code = state.pyenvStatus }
        end
        return { status_code = 200, body = json.encode({ tag_name = "v2.6.0" }) }
    end
    if request.url == PYENV_TREE then
        local tree = {}
        for i, version in ipairs(pyenvVersions) do
            tree[i] = { path = version, type = "blob" }
        end
        return { status_code = 200, body = json.encode({ truncated = false, tree = tree }) }
    end
    if request.url == UV_INDEX then
        if state.uvStatus ~= 200 then
            return { status_code = state.uvStatus }
        end
        return {
            status_code = 200,
            body = json.encode({ version = 1, tag = "20260101", asset_url_prefix = PREFIX }),
        }
    end
    if request.url == SHA256SUMS then
        return { status_code = 200, body = table.concat(state.uvItems, "\n") .. "\n" }
    end
    error("unexpected request: " .. request.url)
end

-- test.load may run once per file, so the environment is switched here. The
-- plugin reads os.getenv at call time, so each case sets the variables it needs.
local env = { VFOX_PYTHON_UV_LIBC = "gnu" }

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { VFOX_PYTHON_UV_LIBC = "gnu" },
    http = http,
})

os.getenv = function(name)
    return env[name]
end

-- A transient failure is sent again after a pause. The pause is replaced here, since
-- os.execute is disabled in plugin tests; index_retry_test.lua checks the retries.
pauseBeforeIndexRetry = function() end

local function uvRequests()
    local count = 0
    for _, url in ipairs(state.requests) do
        if url == UV_INDEX then
            count = count + 1
        end
    end
    return count
end

local function reset()
    state.requests = {}
end

local function capturePrint(fn)
    local oldPrint = print
    local lines = {}
    print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring(select(i, ...))
        end
        lines[#lines + 1] = table.concat(parts, " ")
    end
    local ok, result = pcall(fn)
    print = oldPrint
    if not ok then
        error(result)
    end
    return result, table.concat(lines, "\n")
end

-- A source install returns no archive. The test harness reports the missing URL
-- as an empty string, and vfox treats an empty URL the same way.
local function isSource(package)
    return package.url == nil or package.url == ""
end

local function namesOf(list)
    local names = {}
    for i, item in ipairs(list) do
        names[i] = item.version
    end
    return names
end

-- Available: the CPython releases of both lists, newest first and once each,
-- then the names only pyenv lists. A final release outranks its pre-release.
local names = namesOf(plugin:Available({}))
local expected = { "3.16.0", "3.16.0a2", "3.13.19", "3.13.18", "3.13.18t", "3.12.16", "2.7.18", "3.16-dev" }
for i, version in ipairs(expected) do
    assert(names[i] == version, "Available[" .. i .. "] is " .. tostring(names[i]) .. ", want " .. version)
end
assert(#names == 10, table.concat(names, " "))
assert(
    (names[9] == "pypy3.10-7.3.15" and names[10] == "graalpy-24.2.0")
        or (names[9] == "graalpy-24.2.0" and names[10] == "pypy3.10-7.3.15"),
    table.concat(names, " ")
)

-- An exact CPython release in the index installs its archive.
reset()
local package = plugin:PreInstall({ version = "3.12.16" })
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(
    package.url == PREFIX .. "/cpython-3.12.16%2B20260101-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz",
    package.url
)
assert(package.sha256 == string.rep("1", 64), tostring(package.sha256))
assert(uvRequests() == 1, "one index request for an exact CPython version")

package = plugin:PreInstall({ version = "3.13.18t" })
assert(package.sha256 == string.rep("3", 64), "free-threaded request must take its own build")

-- A partial request resolves in the index first: the newest release the index lists
-- on that line. The pyenv-only 3.13.19 is not picked for "3.13". The request reads
-- the index twice: once to resolve the name, and once for the archive.
reset()
package = plugin:PreInstall({ version = "3.13" })
assert(package.version == "3.13.18" and package.sha256 == string.rep("2", 64), tostring(package.version))
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(uvRequests() == 2, "a partial request reads the index to resolve, then for the archive")

-- A free-threaded partial request resolves to the free-threaded build.
package = plugin:PreInstall({ version = "3.13t" })
assert(package.version == "3.13.18t" and package.sha256 == string.rep("3", 64), tostring(package.version))

-- The exact pyenv-only patch has no archive, so it is built from source,
-- and the message names the version instead of blaming the platform.
local printed
package, printed = capturePrint(function()
    return plugin:PreInstall({ version = "3.13.19" })
end)
assert(package.version == "3.13.19" and isSource(package), tostring(package.version))
assert(printed:find("uv-build has no 3.13.19 archive for linux/x86_64/gnu", 1, true), printed)
assert(not printed:find("uv-build has no build for linux/x86_64/gnu", 1, true), printed)

-- A platform with no uv-build archives at all still blames the platform, not the version.
env = { VFOX_PYTHON_UV_LIBC = "musl" }
reset()
package, printed = capturePrint(function()
    return plugin:PreInstall({ version = "3.12.16" })
end)
env = { VFOX_PYTHON_UV_LIBC = "gnu" }
assert(isSource(package), "a platform without archives falls back to source")
assert(printed:find("uv-build has no build for linux/x86_64/musl", 1, true), printed)
assert(not printed:find("3.12.16 archive", 1, true), printed)

-- A line the index does not list resolves in the pyenv list, and is built from source.
package = plugin:PreInstall({ version = "2" })
assert(package.version == "2.7.18" and isSource(package), tostring(package.version))

-- latest is the newest release of the list. It is never an older release that the
-- index lists instead, and it takes the archive when the index lists that release.
package = plugin:PreInstall({ version = "latest" })
assert(package.version == "3.16.0" and package.note == "uv-build: " .. package.version, tostring(package.version))

-- When pyenv lists a newer release than the index, latest is that release, and it is
-- built from source. The extra entry is removed again straight after the check.
table.insert(pyenvVersions, "3.16.1")
package = plugin:PreInstall({ version = "latest" })
table.remove(pyenvVersions)
assert(package.version == "3.16.1" and isSource(package), tostring(package.version))

-- A free-threaded build newer than every standard release is never latest: latest is
-- the newest standard release, here the index's 3.16.0 with its archive.
table.insert(pyenvVersions, "3.16.1t")
package = plugin:PreInstall({ version = "latest" })
table.remove(pyenvVersions)
assert(package.version == "3.16.0" and package.note == "uv-build: " .. package.version, tostring(package.version))

-- A release only pyenv lists is built from source: no archive is returned.
reset()
package = plugin:PreInstall({ version = "2.7.18" })
assert(
    package.version == "2.7.18" and isSource(package),
    "version=" .. tostring(package.version) .. " url=" .. tostring(package.url)
)
assert(uvRequests() == 1, "the index is checked before the source build")

-- A non-CPython name never reads the uv-build index.
reset()
package = plugin:PreInstall({ version = "pypy3.10-7.3.15" })
assert(package.version == "pypy3.10-7.3.15" and isSource(package), tostring(package.url))
assert(uvRequests() == 0, "a non-CPython name must not read the uv-build index")

-- An index that cannot be read is an error that names the opt-out; it is not a
-- silent source build. The list still shows the pyenv names.
state.uvStatus = 503
reset()
local ok, err = pcall(function()
    plugin:PreInstall({ version = "3.12.16" })
end)
assert(not ok and tostring(err):find("Could not read the uv-build index", 1, true), tostring(err))
assert(tostring(err):find("VFOX_PYTHON_USE_UV_BUILD=0", 1, true), tostring(err))
assert(uvRequests() == 3, "a failing index is sent three times before the install gives up")

-- A partial request fails the same way: it must not fall back to a source build.
reset()
ok, err = pcall(function()
    plugin:PreInstall({ version = "3.13" })
end)
assert(not ok and tostring(err):find("Could not read the uv-build index", 1, true), tostring(err))
assert(uvRequests() == 3, "a partial request also retries the index before it fails")
assert(#plugin:Available({}) == 8, "the pyenv names are listed when the index fails")
state.uvStatus = 200

-- A pyenv failure still lists the uv-build CPython releases.
state.pyenvStatus = 500
names = namesOf(plugin:Available({}))
assert(#names == 5 and names[1] == "3.16.0", table.concat(names, " "))
state.pyenvStatus = 200

-- macOS takes the build for its own platform, with no libc to match. The plugin
-- reads the platform at call time, so it is switched for this case only.
local runtimeOs, runtimeArch, hostOs = RUNTIME.osType, RUNTIME.archType, OS_TYPE
RUNTIME.osType, RUNTIME.archType, OS_TYPE = "darwin", "arm64", "darwin"
env = {}
reset()
package = plugin:PreInstall({ version = "3.12.16" })
env = { VFOX_PYTHON_UV_LIBC = "gnu" }
RUNTIME.osType, RUNTIME.archType, OS_TYPE = runtimeOs, runtimeArch, hostOs
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(string.find(package.url, "-aarch64-apple-darwin-", 1, true), package.url)
assert(package.sha256 == string.rep("6", 64), tostring(package.sha256))

-- VFOX_PYTHON_UV_LIBC is a Linux setting. Set on macOS or Windows, where the archive
-- names carry no libc, it must not hide their builds.
RUNTIME.osType, RUNTIME.archType, OS_TYPE = "darwin", "arm64", "darwin"
env = { VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
package = plugin:PreInstall({ version = "3.12.16" })
RUNTIME.osType, RUNTIME.archType, OS_TYPE = "windows", "amd64", "windows"
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
local windowsPackage = plugin:PreInstall({ version = "3.12.16" })
env = { VFOX_PYTHON_UV_LIBC = "gnu" }
RUNTIME.osType, RUNTIME.archType, OS_TYPE = runtimeOs, runtimeArch, hostOs
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(package.sha256 == string.rep("6", 64), tostring(package.sha256))
assert(windowsPackage.note == "uv-build: " .. windowsPackage.version, tostring(windowsPackage.note))
assert(windowsPackage.sha256 == string.rep("7", 64), tostring(windowsPackage.sha256))

-- Go reports 32-bit ARM Linux as "arm" and 32-bit Windows as "386". Map those
-- names to the armv7 and i686 builds python-build-standalone publishes.
io.popen = function(command)
    if command == "uname -m 2>/dev/null" then
        return {
            read = function()
                return "armv7l"
            end,
            close = function()
                return 0
            end,
        }
    end
    return nil
end
RUNTIME.osType, RUNTIME.archType, OS_TYPE = "linux", "arm", "linux"
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
package = plugin:PreInstall({ version = "3.12.16" })
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(string.find(package.url, "-armv7-unknown-linux-gnueabihf-", 1, true), package.url)
assert(package.sha256 == string.rep("8", 64), tostring(package.sha256))

-- A 32-bit userland on a 64-bit ARM kernel (for example Raspberry Pi OS on a
-- BCM2711) reports aarch64 from uname -m, while getconf LONG_BIT says 32.
io.popen = function(command)
    if command == "uname -m 2>/dev/null" then
        return {
            read = function()
                return "aarch64\n"
            end,
            close = function()
                return 0
            end,
        }
    elseif command == "getconf LONG_BIT 2>/dev/null" then
        return {
            read = function()
                return "32\n"
            end,
            close = function()
                return 0
            end,
        }
    end
    return nil
end
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
package = plugin:PreInstall({ version = "3.12.16" })
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(string.find(package.url, "-armv7-unknown-linux-gnueabihf-", 1, true), package.url)
assert(package.sha256 == string.rep("8", 64), tostring(package.sha256))

-- On a 64-bit userland LONG_BIT is 64, so aarch64 is not treated as armv7.
io.popen = function(command)
    if command == "uname -m 2>/dev/null" then
        return {
            read = function()
                return "aarch64\n"
            end,
            close = function()
                return 0
            end,
        }
    elseif command == "getconf LONG_BIT 2>/dev/null" then
        return {
            read = function()
                return "64\n"
            end,
            close = function()
                return 0
            end,
        }
    end
    return nil
end
ok, err = pcall(function()
    plugin:PreInstall({ version = "3.12.16" })
end)
assert(not ok and tostring(err):find("/arm/gnu", 1, true), tostring(err))

-- Without an answer from getconf, or when it cannot be run, the host stays unknown.
for _, longBit in ipairs({ "", false }) do
    io.popen = function(command)
        local output = command == "uname -m 2>/dev/null" and "aarch64\n" or longBit
        if not output then
            return nil
        end
        return {
            read = function()
                return output
            end,
            close = function()
                return 0
            end,
        }
    end
    ok, err = pcall(function()
        plugin:PreInstall({ version = "3.12.16" })
    end)
    assert(not ok and tostring(err):find("/arm/gnu", 1, true), tostring(err))
end

-- An explicit gnueabi override selects the soft-float build instead.
io.popen = function(command)
    if command == "uname -m 2>/dev/null" then
        return {
            read = function()
                return "armv7l"
            end,
            close = function()
                return 0
            end,
        }
    end
    return nil
end
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnueabi" }
reset()
package = plugin:PreInstall({ version = "3.12.16" })
assert(string.find(package.url, "-armv7-unknown-linux-gnueabi-", 1, true), package.url)
assert(package.sha256 == string.rep("9", 64), tostring(package.sha256))

-- An unknown or older 32-bit ARM host must not be guessed to be armv7.
io.popen = function(command)
    if command == "uname -m 2>/dev/null" then
        return {
            read = function()
                return "armv6l"
            end,
            close = function()
                return 0
            end,
        }
    end
    return nil
end
ok, err = pcall(function()
    plugin:PreInstall({ version = "3.12.16" })
end)
assert(not ok and tostring(err):find("/armv6/", 1, true), tostring(err))

RUNTIME.osType, RUNTIME.archType, OS_TYPE = "windows", "386", "windows"
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
package = plugin:PreInstall({ version = "3.12.16" })
RUNTIME.osType, RUNTIME.archType, OS_TYPE = runtimeOs, runtimeArch, hostOs
io.popen = realPopen
env = { VFOX_PYTHON_UV_LIBC = "gnu" }
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(string.find(package.url, "-i686-pc-windows-msvc-", 1, true), package.url)
assert(package.sha256 == string.rep("a", 64), tostring(package.sha256))

-- With no detectable libc, the source build is used rather than a guessed archive.
env = {}
io.open = function(path, mode)
    if string.find(path, "musl", 1, true) then
        return nil
    end
    return realOpen(path, mode)
end
io.popen = function()
    return nil
end
reset()
package = plugin:PreInstall({ version = "3.12.16" })
io.open, io.popen = realOpen, realPopen
assert(isSource(package), "without a detectable libc the source build is used")
assert(uvRequests() == 0, "no index request without a libc")
env = { VFOX_PYTHON_UV_LIBC = "gnu" }

-- A python.org mirror keeps CPython on the source path. The uv-build mirror,
-- when it is set too, moves the uv-build downloads to that mirror.
env = { VFOX_PYTHON_MIRROR = "https://mirror.example/python/", VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
names = namesOf(plugin:Available({}))
assert(#names == 8, table.concat(names, " "))
package = plugin:PreInstall({ version = "3.12.16" })
assert(isSource(package), "a python.org mirror keeps the source build")
assert(uvRequests() == 0, "no uv-build index request with a python.org mirror")
env = {
    VFOX_PYTHON_MIRROR = "https://mirror.example/python/",
    VFOX_PYTHON_UV_BUILD_MIRROR = "https://uv.example/",
    VFOX_PYTHON_UV_LIBC = "gnu",
}
package = plugin:PreInstall({ version = "3.12.16" })
assert(
    package.url
        == "https://uv.example/20260101/cpython-3.12.16%2B20260101-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz",
    package.url
)
env = { VFOX_PYTHON_UV_LIBC = "gnu" }

-- VFOX_PYTHON_USE_UV_BUILD=0: the source build and the pyenv list only.
env = { VFOX_PYTHON_USE_UV_BUILD = "0", VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
names = namesOf(plugin:Available({}))
assert(#names == 8, table.concat(names, " "))
for _, version in ipairs(names) do
    assert(version ~= "3.16.0" and version ~= "3.16.0a2", "uv-only release listed in source mode")
end
-- The pyenv list is newest first too. A 3.13.5 that pyenv lists falls below 3.13.18t,
-- since 3.13.18t sorts by its release; the snapshot 3.16-dev comes after the releases.
table.insert(pyenvVersions, "3.13.5")
names = namesOf(plugin:Available({}))
table.remove(pyenvVersions)
assert(
    table.concat(names, " ", 1, 7) == "3.13.19 3.13.18 3.13.18t 3.13.5 3.12.16 2.7.18 3.16-dev",
    table.concat(names, " ")
)
package = plugin:PreInstall({ version = "3.12.16" })
assert(isSource(package), "=0 must build from source")
assert(uvRequests() == 0, "=0 must not read the uv-build index")

-- VFOX_PYTHON_USE_UV_BUILD=1: only the index, with the strict errors.
env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
names = namesOf(plugin:Available({}))
assert(#names == 5, table.concat(names, " "))
package = plugin:PreInstall({ version = "3.12.16" })
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
ok, err = pcall(function()
    plugin:PreInstall({ version = "2.7.18" })
end)
assert(not ok and tostring(err):find("No uv-build prebuilt Python found for version 2.7.18", 1, true), tostring(err))
ok, err = pcall(function()
    plugin:PreInstall({ version = "graalpy-24.2.0" })
end)
assert(not ok and tostring(err):find("uv-build provides CPython only", 1, true), tostring(err))
assert(tostring(err):find("(or set it to 0)", 1, true), tostring(err))

-- PostInstall takes the archive path when PreInstall set the uv-build note, which
-- vfox passes on in sdkInfo. It does not ask the index again. uvBuildInstall and
-- linuxCompile are replaced so only the choice is checked. The real linuxCompile
-- is kept for the check that refuses to build over an unpacked archive.
local realLinuxCompile = linuxCompile
local calls = {}
uvBuildInstall = function()
    calls[#calls + 1] = "uv"
end
linuxCompile = function()
    calls[#calls + 1] = "source"
end

-- A path holds a Python only when a test puts one there, as vfox does for an archive.
local present = {}
io.open = function(path, mode)
    if present[path] then
        return {
            close = function() end,
        }
    end
    return realOpen(path, mode)
end

local root = "/home/test/.vfox"
local function installPath(version)
    return root .. "/cache/python/v-" .. version .. "/python-" .. version
end

-- EnvKeys must follow uv-build archives that unpack one level below the SDK root.
local nestedRoot = installPath("3.12.16")
local nestedPrefix = nestedRoot .. "/python-3.12.16"
present[nestedPrefix .. "/bin"] = true
local envKeys = plugin:EnvKeys({ path = nestedRoot, main = { version = "3.12.16" } })
present[nestedPrefix .. "/bin"] = nil
assert(envKeys[1].value == nestedPrefix .. "/bin", tostring(envKeys[1].value))

local function postInstall(version, note)
    calls = {}
    plugin:PostInstall({
        rootPath = root,
        sdkInfo = {
            python = { path = installPath(version), version = version, note = note },
        },
    })
    return table.concat(calls, ",")
end

env = { VFOX_PYTHON_UV_LIBC = "gnu" }
reset()
assert(postInstall("3.12.16", "uv-build: 3.12.16") == "uv", "the uv-build note takes the archive path")
assert(postInstall("2.7.18", "") == "source", "an install without the note is built from source")
assert(postInstall("2.7.18", nil) == "source", "an install with no note at all is built from source")
assert(postInstall("pypy3.10-7.3.15", nil) == "source", "a non-CPython name is built from source")
assert(uvRequests() == 0, "PostInstall does not ask the index")

env = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
assert(postInstall("2.7.18", nil) == "uv", "=1 always takes the archive path")

env = { VFOX_PYTHON_USE_UV_BUILD = "0", VFOX_PYTHON_UV_LIBC = "gnu" }
assert(postInstall("3.12.16", nil) == "source", "=0 builds from source")

env = { VFOX_PYTHON_MIRROR = "https://mirror.example/python/", VFOX_PYTHON_UV_LIBC = "gnu" }
assert(postInstall("3.12.16", nil) == "source", "a python.org mirror keeps the source build")
env = { VFOX_PYTHON_UV_LIBC = "gnu" }

-- A Python already in the install path was unpacked from an archive. The source
-- build refuses to start rather than build over it, and the message says how to
-- recover.
present = { [installPath("3.12.16") .. "/bin/python"] = true }
local guardOk, guardErr = pcall(realLinuxCompile, {
    rootPath = root,
    sdkInfo = { python = { path = installPath("3.12.16"), version = "3.12.16" } },
})
assert(not guardOk and tostring(guardErr):find("is already in", 1, true), tostring(guardErr))
assert(tostring(guardErr):find("vfox uninstall python@3.12.16", 1, true), tostring(guardErr))
present = {}

io.open, io.popen = realOpen, realPopen

print("PASS: uv-build by default for CPython on Linux and macOS, with source fallbacks and opt-outs")

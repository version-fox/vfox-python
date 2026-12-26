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

-- The Linux and macOS list takes its names from pyenv, but the plugin downloads
-- GraalPy from Oracle. A name without an archive for the platform must not be
-- listed, and graalpy-23.0.0 must find the archive Oracle named graalpython-23.0.0.
-- pyenv installs the legacy graalpython-* names itself, on 64-bit x86 only.
local test = require("vfox.test")
local json = require("json")

local RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.9.1:plugins/python-build/share/python-build"
local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local GRAALPY_PAGE_2 = "https://api.github.com/repositories/129883600/releases?per_page=100&page=2"
local UV_RELEASE =
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
local UV_PREFIX = "https://github.com/astral-sh/python-build-standalone/releases/download/20260101"
local base = "https://github.com/oracle/graalpython/releases/download/"

local pyenvNames = {
    "3.15.3",
    "graalpy-23.0.0",
    "graalpy-24.2.0",
    "graalpy-25.0.2",
    "graalpy-dev",
    "graalpython-22.2.0",
    "pypy3.11-7.3.20",
}
local assetNames = {
    ["graal-23.0.0"] = {
        "graalpython-23.0.0-linux-amd64.tar.gz",
        "graalpython-23.0.0-linux-aarch64.tar.gz",
        "graalpython-23.0.0-macos-amd64.tar.gz",
        "graalpython-23.0.0-macos-aarch64.tar.gz",
    },
    ["graal-24.2.0"] = {
        "graalpy-24.2.0-linux-amd64.tar.gz",
        "graalpy-24.2.0-linux-aarch64.tar.gz",
        "graalpy-24.2.0-macos-amd64.tar.gz",
        "graalpy-24.2.0-macos-aarch64.tar.gz",
        "graalpy-24.2.0-windows-amd64.zip",
    },
    -- 23.1 already has the current name. 22.2.0 has only its legacy name.
    ["graal-23.1.0"] = { "graalpy-23.1.0-linux-amd64.tar.gz" },
    ["vm-22.2.0"] = {
        "graalpython-22.2.0-linux-amd64.tar.gz",
        "graalpython-22.2.0-macos-amd64.tar.gz",
        -- Oracle has no such file. It pins that the Windows list skips a legacy name.
        "graalpython-22.2.0-windows-amd64.zip",
    },
    -- Oracle stopped publishing macos-amd64 archives with 25.0.2.
    ["graal-25.0.2"] = {
        "graalpy-25.0.2-linux-amd64.tar.gz",
        "graalpy-25.0.2-linux-aarch64.tar.gz",
        "graalpy-25.0.2-macos-aarch64.tar.gz",
    },
}

local releases, checksums = {}, {}
for tag, names in pairs(assetNames) do
    local assets = {}
    for _, name in ipairs(names) do
        local url = base .. tag .. "/" .. name
        checksums[url .. ".sha256"] = true
        table.insert(assets, { name = name, browser_download_url = url })
    end
    table.insert(releases, { tag_name = tag, assets = assets })
end

local state = { status = 403, requests = 0, releases = releases, env = { VFOX_PYTHON_USE_UV_BUILD = "0" } }
local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {},
    http = function(request)
        if request.url == RELEASE then
            return { status_code = 200, body = json.encode({ tag_name = "v2.9.1" }) }
        elseif request.url == TREE then
            local tree = {}
            for _, name in ipairs(pyenvNames) do
                table.insert(tree, { path = name, type = "blob" })
            end
            return { status_code = 200, body = json.encode({ truncated = false, tree = tree }) }
        elseif request.url == GRAALPY_URL then
            state.requests = state.requests + 1
            return { status_code = state.status, headers = state.headers, body = json.encode(state.releases) }
        elseif request.url == GRAALPY_PAGE_2 and state.page2 then
            state.requests = state.requests + 1
            return state.page2
        elseif request.url == UV_RELEASE then
            local release = { version = 1, tag = "20260101", asset_url_prefix = UV_PREFIX }
            return { status_code = 200, body = json.encode(release) }
        elseif request.url == UV_PREFIX .. "/SHA256SUMS" then
            local file = "cpython-3.15.3+20260101-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz"
            return { status_code = 200, body = string.rep("c", 64) .. "  " .. file .. "\n" }
        elseif checksums[request.url] then
            return { status_code = 200, body = string.rep("a", 64) }
        end
        if request.url:find("https://example.com/", 1, true) == 1 then
            state.foreign = request.url
        end
        return { status_code = 404 }
    end,
})

-- The plugin reads os.getenv at call time.
os.getenv = function(name)
    return state.env[name]
end

local function assertListed(osType, arch, expected)
    RUNTIME.osType, RUNTIME.archType = osType, arch
    local names = {}
    for _, item in ipairs(plugin:Available({})) do
        table.insert(names, item.version)
    end
    table.sort(names)
    local actual = table.concat(names, " ")
    assert(actual == expected, osType .. "/" .. arch .. ": " .. actual)
end

-- When the archives are not known, numbered names stay, since an install does not need the
-- list, and a warning says so.
local ALL = "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.2.0 pypy3.11-7.3.20"
local function assertUnchecked(label, requests)
    local printed = {}
    local oldPrint = print
    print = function(message)
        table.insert(printed, tostring(message))
    end
    state.requests = 0
    assertListed("darwin", "amd64", ALL)
    print = oldPrint
    assert(state.requests == requests, label .. ": requests: " .. state.requests)
    assert(
        table.concat(printed, "\n"):find("Could not check which GraalPy releases have an archive", 1, true),
        label .. ": a list that was not checked must say so"
    )
end
assertUnchecked("HTTP 403", 1)

-- Leaving names out does not move the ones that stay. mambaforge-23.1.0-0 and
-- graalpy-23.1.0 compare as equal, so a sort of the shorter list can swap them.
local function listedOrder(arch)
    RUNTIME.archType = arch
    local names = {}
    for _, item in ipairs(plugin:Available({})) do
        if not item.version:find("^graalpython%-") then
            table.insert(names, item.version)
        end
    end
    return table.concat(names, " ")
end
local shortNames = pyenvNames
pyenvNames = {
    "graalpy-23.0.0",
    "graalpy-23.1.0",
    "graalpy-23.1.2",
    "graalpy-24.1.2",
    "graalpy-24.2.0",
    "graalpy-24.2.1",
    "graalpython-20.1.0",
    "graalpython-20.2.0",
    "graalpython-20.3.0",
    "graalpython-21.0.0",
    "graalpython-21.1.0",
    "graalpython-21.2.0",
    "graalpython-21.3.0",
    "graalpython-22.0.0",
    "graalpython-22.1.0",
    "graalpython-22.2.0",
    "mambaforge-23.1.0-0",
    "mambaforge-23.1.0-1",
    "mambaforge-23.1.0-2",
    "mambaforge-23.1.0-3",
    "mambaforge-23.1.0-4",
    "mambaforge-23.10.0-0",
    "mambaforge-24.1.2-0",
}
RUNTIME.osType = "linux"
local fullOrder, shorterOrder = listedOrder("amd64"), listedOrder("arm64")
assert(fullOrder == shorterOrder, "order changed from " .. fullOrder .. " to " .. shorterOrder)
pyenvNames = shortNames

state.status, state.releases = 200, {}
assertUnchecked("no releases", 1)
state.releases = { { tag_name = "other", assets = { { name = "other.zip", browser_download_url = base .. "o.zip" } } } }
assertUnchecked("unrelated releases", 1)

-- The list has more than one page. All of them are read, and one that fails is not skipped.
local function link(url)
    return { Link = '<https://api.github.com/x?page=9>; rel="last", <' .. url .. '>; rel="next"' }
end
state.headers = link(GRAALPY_PAGE_2)
state.releases = { releases[1] }
state.page2 = { status_code = 502 }
assertUnchecked("second page fails", 2)
state.page2 = { status_code = 200, body = json.encode({ releases[2], releases[3], releases[4], releases[5] }) }
state.requests = 0
assertListed("darwin", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpython-22.2.0 pypy3.11-7.3.20")
assert(state.requests == 2, "both pages must be read, got " .. state.requests)
-- The request carries the token, so a link to another host is not followed.
state.headers = link("https://example.com/releases?page=2")
state.releases = releases
assertListed("darwin", "arm64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 pypy3.11-7.3.20")
assert(not state.foreign, "a request went to " .. tostring(state.foreign))
state.headers, state.status = nil, 403
RUNTIME.osType, RUNTIME.archType = "linux", "amd64"

-- Without the API the 23.0.0 URL is built from the version name.
local URL = base .. "graal-23.0.0/graalpython-23.0.0-linux-amd64.tar.gz"
local constructed = plugin:PreInstall({ version = "graalpy-23.0.0" })
assert(constructed.url == URL, tostring(constructed.url))
-- Only the 23.0 files have that name.
constructed = plugin:PreInstall({ version = "graalpy-23.1.0" })
assert(constructed.url == base .. "graal-23.1.0/graalpy-23.1.0-linux-amd64.tar.gz", tostring(constructed.url))

state.status = 200
local listed = plugin:PreInstall({ version = "graalpy-23.0.0" })
assert(listed.url == URL and listed.version == "graalpy-23.0.0", tostring(listed.url))
assert(listed.sha256 == string.rep("a", 64), tostring(listed.sha256))

assertListed("linux", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.2.0 pypy3.11-7.3.20")
assertListed("darwin", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpython-22.2.0 pypy3.11-7.3.20")
assertListed("darwin", "arm64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 pypy3.11-7.3.20")
-- pyenv has the legacy names for 64-bit x86 only, so they are not listed here.
assertListed("linux", "arm64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 pypy3.11-7.3.20")
-- Neither Oracle nor pyenv has anything for these platforms.
assertListed("linux", "armv7", "3.15.3 pypy3.11-7.3.20")
assertListed("linux", "386", "3.15.3 pypy3.11-7.3.20")
-- The Windows list comes from the archives, and a legacy 22.2.0 archive is not graalpy-22.2.0.
RUNTIME.osType, RUNTIME.archType = "windows", "amd64"
local windowsList = parseGraalPyWindowsVersions()
assert(#windowsList == 1, "expected only graalpy-24.2.0, got " .. #windowsList .. " versions")
assert(windowsList[1].version == "graalpy-24.2.0", windowsList[1].version)
RUNTIME.osType, RUNTIME.archType = "linux", "amd64"

local ok, err = pcall(function()
    plugin:PreInstall({ version = "graalpy-dev" })
end)
assert(not ok and tostring(err):find("Unsupported GraalPy version: graalpy-dev", 1, true), tostring(err))
assert(tostring(err):find("`vfox search python`", 1, true), tostring(err))

-- The directory inside the 23.0.0 archive is graalpy-23.0.0-*, unlike the file name.
local root = "/home/test/.vfox/cache/python/v-graalpy-23.0.0"
local prefix = root .. "/graalpy-23.0.0-linux-amd64"
local oldOpen = io.open
io.open = function(path)
    if path == prefix .. "/bin" then
        return { close = function() end }
    end
    return nil
end
local resolved = resolvePythonInstallPath(root, "graalpy-23.0.0")
io.open = oldOpen
assert(resolved == prefix, tostring(resolved))

-- The default mode, which users run, takes the same names from pyenv.
state.env = { VFOX_PYTHON_UV_LIBC = "gnu" }
assertListed("linux", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.2.0 pypy3.11-7.3.20")
assertListed("darwin", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpython-22.2.0 pypy3.11-7.3.20")

print("PASS: only GraalPy names with an archive for the platform are listed")

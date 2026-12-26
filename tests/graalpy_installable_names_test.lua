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
local test = require("vfox.test")
local json = require("json")

local RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.9.1:plugins/python-build/share/python-build"
local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local base = "https://github.com/oracle/graalpython/releases/download/"

local pyenvNames = {
    "3.15.3",
    "graalpy-23.0.0",
    "graalpy-24.2.0",
    "graalpy-25.0.2",
    "graalpy-dev",
    "graalpython-22.3.0",
    "pypy3.11-7.3.20",
}
local assetNames = {
    ["graal-23.0.0"] = {
        "graalpython-23.0.0-linux-amd64.tar.gz",
        "graalpython-23.0.0-macos-amd64.tar.gz",
        "graalpython-23.0.0-macos-aarch64.tar.gz",
    },
    ["graal-24.2.0"] = {
        "graalpy-24.2.0-linux-amd64.tar.gz",
        "graalpy-24.2.0-macos-amd64.tar.gz",
        "graalpy-24.2.0-macos-aarch64.tar.gz",
    },
    -- 23.1 already has the current name. 22.3.0 has only its legacy name.
    ["graal-23.1.0"] = { "graalpy-23.1.0-linux-amd64.tar.gz" },
    ["vm-22.3.0"] = { "graalpython-22.3.0-linux-amd64.tar.gz", "graalpython-22.3.0-windows-amd64.zip" },
    -- Oracle stopped publishing macos-amd64 archives with 25.0.2.
    ["graal-25.0.2"] = {
        "graalpy-25.0.2-linux-amd64.tar.gz",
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

local state = { status = 403, requests = 0 }
local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { VFOX_PYTHON_USE_UV_BUILD = "0" },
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
            return { status_code = state.status, body = json.encode(releases) }
        elseif checksums[request.url] then
            return { status_code = 200, body = string.rep("a", 64) }
        end
        return { status_code = 404 }
    end,
})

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

-- The archive list cannot be read: numbered names stay, since an install does not need it.
local printed = {}
local oldPrint = print
print = function(message)
    table.insert(printed, tostring(message))
end
assertListed("linux", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.3.0 pypy3.11-7.3.20")
print = oldPrint
assert(state.requests == 1, "one request for all names, got " .. state.requests)
assert(
    table.concat(printed, "\n"):find("Could not check which GraalPy releases have an archive", 1, true),
    "a list that was not checked must say so"
)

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

assertListed("linux", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.3.0 pypy3.11-7.3.20")
assertListed("darwin", "amd64", "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpython-22.3.0 pypy3.11-7.3.20")
assertListed(
    "darwin",
    "arm64",
    "3.15.3 graalpy-23.0.0 graalpy-24.2.0 graalpy-25.0.2 graalpython-22.3.0 pypy3.11-7.3.20"
)
-- Oracle has no archive at all for this platform.
assertListed("linux", "armv7", "3.15.3 graalpython-22.3.0 pypy3.11-7.3.20")
-- The Windows list comes from the archives, and a legacy 22.3.0 archive is not graalpy-22.3.0.
RUNTIME.osType, RUNTIME.archType = "windows", "amd64"
for _, item in ipairs(parseGraalPyWindowsVersions()) do
    assert(not item.version:find("22.3.0", 1, true), item.version)
end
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

print("PASS: only GraalPy names with an archive for the platform are listed")

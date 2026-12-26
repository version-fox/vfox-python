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

-- `vfox install python@<version> --as <name>` passes the name of the copy to
-- PostInstall as sdkInfo.version, and only the note still tells the version
-- (issue #76). Every route must install the version PreInstall resolved, and the
-- registry entry must describe that Python under the tag of the copy.
local test = require("vfox.test")
local json = require("json")

local UV_PREFIX = "https://github.com/astral-sh/python-build-standalone/releases/download/20260101"
local GRAALPY = "https://github.com/oracle/graalpython/releases/download/graal-24.2.0/graalpy-community-24.2.0"
local bodies = {
    ["https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"] = json.encode({
        version = 1,
        tag = "20260101",
        asset_url_prefix = UV_PREFIX,
    }),
    [UV_PREFIX .. "/SHA256SUMS"] = string.rep("a", 64)
        .. "  cpython-3.12.16+20260101-x86_64-pc-windows-msvc-install_only_stripped.tar.gz\n",
    ["https://api.github.com/repos/oracle/graalpython/releases?per_page=100"] = json.encode({
        {
            tag_name = "graal-24.2.0",
            assets = {
                {
                    name = "graalpy-community-24.2.0-linux-amd64.tar.gz",
                    browser_download_url = GRAALPY .. "-linux-amd64.tar.gz",
                },
                {
                    name = "graalpy-community-24.2.0-windows-amd64.zip",
                    browser_download_url = GRAALPY .. "-windows-amd64.zip",
                },
            },
        },
    }),
    [GRAALPY .. "-linux-amd64.tar.gz.sha256"] = string.rep("b", 64),
    [GRAALPY .. "-windows-amd64.zip.sha256"] = string.rep("c", 64),
}

local releasesReachable = true
local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {},
    http = function(request)
        -- python.org publishes the source tarball and the installer of any version here.
        if request.method == "HEAD" then
            return { status_code = 200 }
        end
        if not releasesReachable and request.url:find("https://api.github.com/", 1, true) == 1 then
            return { status_code = 403 }
        end
        return { status_code = 200, body = assert(bodies[request.url], request.url) }
    end,
})

-- The plugin reads os.getenv at call time, so each case sets the variables it needs.
local env = {}
os.getenv = function(name)
    return env[name]
end

-- The installers are replaced, so only the route and the version they get are checked.
local installed, note
for name, route in pairs({
    graalPyInstall = "graalpy",
    uvBuildInstall = "uv-build",
    windowsInstall = "python.org",
    linuxCompile = "source",
}) do
    _G[name] = function(ctx)
        installed = route .. " " .. ctx.sdkInfo["python"].version
    end
end

local registered
require("windows_command").registrySet = function(subkey, path, tagValues, installValues)
    registered = { subkey = subkey, path = path }
    for _, values in ipairs({ tagValues, installValues }) do
        for _, item in ipairs(values) do
            registered[item.name] = item.value
        end
    end
    return "register"
end
os.execute = function()
    return 0
end

local present = {}
io.open = function(path)
    return present[path] and { close = function() end } or nil
end

--- Installs a version as vfox does with --as: the name replaces the version.
local function installAs(version, name, path)
    installed, registered = nil, nil
    local package = plugin:PreInstall({ version = version })
    note = package.note
    plugin:PostInstall({
        rootPath = "/home/test/.vfox",
        sdkInfo = { python = { name = "python", path = path, version = name, note = package.note } },
    })
    return installed
end

local function equal(actual, expected)
    assert(actual == expected, tostring(actual) .. " instead of " .. tostring(expected))
end

env = { VFOX_PYTHON_USE_UV_BUILD = "0" }
equal(installAs("3.11.8", "3.11-db", "/copy"), "source 3.11.8")
equal(note, "python-build: 3.11.8")
-- Without the release list, which is not cached yet, the package is built from the version.
releasesReachable = false
equal(installAs("graalpy-community-24.2.0", "graal-ci", "/copy"), "graalpy graalpy-community-24.2.0")
equal(note, "GraalPy Community: graalpy-community-24.2.0")
releasesReachable = true
equal(installAs("graalpy-community-24.2.0", "graal-ci", "/copy"), "graalpy graalpy-community-24.2.0")
-- A copy can also have a name that looks like another implementation.
equal(installAs("3.11.8", "graalpy-app", "/copy"), "source 3.11.8")

RUNTIME.osType, OS_TYPE = "windows", "windows"
env = {}
equal(installAs("3.12.10", "web", "C:\\copy"), "python.org 3.12.10")
equal(note, "python.org: 3.12.10")
equal(registered.subkey, "Software\\Python\\VersionFox\\web")
equal(registered.DisplayName, "Python 3.12.10 (vfox)")
equal(registered.SysVersion, "3.12")
equal(registered.ExecutablePath, "C:\\copy\\python.exe")

env = { VFOX_PYTHON_USE_UV_BUILD = "1" }
equal(installAs("3.12.16", "web", "C:\\copy"), "uv-build 3.12.16")
equal(registered.SysVersion, "3.12")

-- A payload directory is named after the copy. PreUninstall removes the entry only when
-- it computes the same path, and it knows only the name.
present["C:\\copy\\python-web\\python.exe"] = true
installAs("3.12.16", "web", "C:\\copy")
equal(registered.path, "C:\\copy\\python-web")
local removed
require("windows_command").registryDeleteIfOwned = function(subkey, path)
    removed = { subkey = subkey, path = path }
    return "unregister"
end
plugin:PreUninstall({ main = { name = "python", path = "C:\\copy", version = "web" } })
equal(removed.subkey, registered.subkey)
equal(removed.path, registered.path)
present = {}

-- vfox strips the top-level directory of the GraalPy archive.
env = {}
present["C:\\copy\\bin\\python.exe"] = true
equal(installAs("graalpy-community-24.2.0", "graal-ci", "C:\\copy"), "graalpy graalpy-community-24.2.0")
equal(registered.subkey, "Software\\Python\\VersionFox\\graal-ci")
equal(registered.path, "C:\\copy")
equal(registered.DisplayName, "GraalPy Community 24.2.0 (vfox)")
equal(registered.SysVersion, "3.11")
equal(registered.ExecutablePath, "C:\\copy\\bin\\python.exe")
equal(registered.WindowedExecutablePath, nil)

-- For `vfox use -g` vfox calls EnvKeys before it creates the link, so the path has no
-- files yet. The result must not depend on them, nor on the name of the copy.
local link = "C:\\vfox\\sdks\\python"
for _, name in ipairs({ "graal-ci", "graalpy-24.2.0", "graalpy-app", "web", "3.12.10" }) do
    for _, executable in ipairs({ "none", link .. "\\python.exe", link .. "\\bin\\python.exe" }) do
        present = { [executable] = true }
        local keys = plugin:EnvKeys({ path = link, main = { version = name } })
        local values = {}
        for _, item in ipairs(keys) do
            equal(item.key, "PATH")
            values[#values + 1] = item.value
        end
        equal(table.concat(values, ";"), link .. ";" .. link .. "\\bin;" .. link .. "\\Scripts")
    end
end

print("PASS: vfox install --as installs, registers and exposes the resolved version")

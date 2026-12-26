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

-- vfox takes the first entry of Available for `latest` before PreInstall runs.
-- A pre-release or free-threaded build whose final release is not listed must
-- therefore come after every final release, so @latest installs 3.15.3 rather
-- than the newer 3.16.0a3. The same order must hold in all three modes, and an
-- exact pre-release name must still install it.
local test = require("vfox.test")
local json = require("json")

local PREFIX = "https://github.com/astral-sh/python-build-standalone/releases/download/20260101"
local UV_INDEX =
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
local SHA256SUMS = PREFIX .. "/SHA256SUMS"
local PYENV_RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local PYENV_TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.6.0:plugins/python-build/share/python-build"

local pyenvVersions = {
    "3.16.0a3",
    "3.16.0a3t",
    "3.15.4t",
    "3.15.3",
    "3.15.3t",
    "3.15.2",
    "3.15.0",
    "3.15.0a1",
    "3.16-dev",
    "pypy3.10-7.3.15",
    "graalpy-24.2.0",
}

local function uvBuild(version, variant, checksum)
    return string.rep(checksum, 64)
        .. "  cpython-"
        .. version
        .. "+20260101-x86_64-unknown-linux-gnu-"
        .. (variant == "freethreaded" and "freethreaded-" or "")
        .. "install_only_stripped.tar.gz"
end

local uvAssets = {
    uvBuild("3.16.0a3", "default", "1"),
    uvBuild("3.16.0a3", "freethreaded", "2"),
    uvBuild("3.15.4", "freethreaded", "3"),
    uvBuild("3.15.3", "default", "4"),
    uvBuild("3.15.3", "freethreaded", "5"),
    uvBuild("3.15.2", "default", "6"),
    uvBuild("3.15.0", "default", "7"),
    uvBuild("3.15.0a1", "default", "8"),
}

local requests = {}

local function http(request)
    requests[#requests + 1] = request.url
    if request.url == PYENV_RELEASE then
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
        return {
            status_code = 200,
            body = json.encode({ version = 1, tag = "20260101", asset_url_prefix = PREFIX }),
        }
    end
    if request.url == SHA256SUMS then
        return { status_code = 200, body = table.concat(uvAssets, "\n") .. "\n" }
    end
    error("unexpected request: " .. request.url)
end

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
pauseBeforeIndexRetry = function() end

local python_version = require("python_version")

local function namesOf(list)
    local names = {}
    for i, item in ipairs(list) do
        names[i] = item.version
    end
    return names
end

local expectedDigits = {
    "3.15.3",
    "3.15.3t",
    "3.15.2",
    "3.15.0",
    "3.15.0a1",
    "3.16.0a3",
    "3.16.0a3t",
    "3.15.4t",
    "3.16-dev",
}

local modes = {
    { name = "source", env = { VFOX_PYTHON_UV_LIBC = "gnu", VFOX_PYTHON_USE_UV_BUILD = "0" }, archive = false },
    { name = "default", env = { VFOX_PYTHON_UV_LIBC = "gnu" }, archive = true },
    { name = "uv-build", env = { VFOX_PYTHON_UV_LIBC = "gnu", VFOX_PYTHON_USE_UV_BUILD = "1" }, archive = true },
}

for _, mode in ipairs(modes) do
    env = mode.env
    requests = {}
    local available = plugin:Available({})
    local names = namesOf(available)
    assert(names[1] == "3.15.3", mode.name .. ": Available[1] is " .. tostring(names[1]) .. ", want 3.15.3")
    assert(
        python_version.is_plain(names[1]),
        mode.name .. ": Available[1] must be a plain release: " .. tostring(names[1])
    )

    local expected = {}
    for _, name in ipairs(expectedDigits) do
        if mode.name ~= "uv-build" or name ~= "3.16-dev" then
            expected[#expected + 1] = name
        end
    end
    local digitIndex = 0
    for _, name in ipairs(names) do
        if name:match("^%d") then
            digitIndex = digitIndex + 1
            assert(
                name == expected[digitIndex],
                mode.name
                    .. ": CPython entry "
                    .. digitIndex
                    .. " is "
                    .. name
                    .. ", want "
                    .. tostring(expected[digitIndex])
            )
        end
    end
    assert(digitIndex == #expected, mode.name .. ": listed " .. digitIndex .. " CPython entries")

    local latest = plugin:PreInstall({ version = "latest" })
    assert(
        latest.version == available[1].version,
        mode.name .. ": PreInstall latest chose " .. tostring(latest.version) .. ", Available[1] is " .. names[1]
    )
    if mode.archive then
        assert(
            latest.note == "uv-build: " .. latest.version,
            mode.name .. ": latest must take the archive, note=" .. tostring(latest.note)
        )
    else
        assert(
            latest.url == nil or latest.url == "",
            mode.name .. ": source latest must not have an archive: " .. tostring(latest.url)
        )
    end

    local pre = plugin:PreInstall({ version = "3.16.0a3" })
    assert(pre.version == "3.16.0a3", mode.name .. ": exact pre-release resolved to " .. tostring(pre.version))
    if mode.archive then
        assert(pre.note == "uv-build: " .. pre.version, mode.name .. ": pre-release must take its archive")
    end
end

print("PASS: latest and Available agree on the newest final release in every mode")

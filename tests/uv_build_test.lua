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

-- uv-build is the optional prebuilt source. The listing reads the latest release
-- from latest-release.json and its builds from SHA256SUMS, both on GitHub, and
-- must keep only CPython builds for this platform and variant. PreInstall must
-- prefer the install_only_stripped archive, pass its checksum to vfox and route
-- the download through VFOX_PYTHON_UV_BUILD_MIRROR when that is set.
local test = require("vfox.test")
local json = require("json")

local LATEST_RELEASE =
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
local prefix = "https://github.com/astral-sh/python-build-standalone/releases/download/20241016"
local SHA256SUMS = prefix .. "/SHA256SUMS"

local function asset(filename, checksum)
    return { filename = filename, sha256 = string.rep(checksum, 64) }
end

local assets = {
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-install_only.tar.gz", "a"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-install_only_stripped.tar.gz", "b"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-pgo+lto-full.tar.zst", "a"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-pgo-full.tar.zst", "a"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-lto-full.tar.zst", "a"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-noopt-full.tar.zst", "a"),
    asset("cpython-3.12.8+20241016-x86_64-unknown-linux-musl-debug-full.tar.zst", "a"),
    asset("cpython-3.13.1+20241016-x86_64-unknown-linux-musl-freethreaded-install_only_stripped.tar.gz", "c"),
    -- Another implementation is not listed.
    asset("pypy-3.10.14+20241016-x86_64-unknown-linux-musl-install_only.tar.gz", "d"),
    -- x86_64_v2 needs newer CPU instructions than x86_64: the arch must match exactly.
    asset("cpython-3.11.10+20241016-x86_64_v2-unknown-linux-musl-install_only.tar.gz", "e"),
    -- Another libc, another OS and another arch are not listed.
    asset("cpython-3.10.15+20241016-x86_64-unknown-linux-gnu-install_only.tar.gz", "f"),
    asset("cpython-3.10.15+20241016-x86_64-apple-darwin-install_only.tar.gz", "f"),
    asset("cpython-3.9.20+20241016-aarch64-unknown-linux-musl-install_only.tar.gz", "f"),
    -- A name without a build word is not listed.
    asset("cpython-3.9.20+20241016-x86_64-unknown-linux-musl-debug+static-full.tar.zst", "f"),
    asset("cpython-3.11.11+20241016-x86_64-unknown-linux-musl-install_only.tar.gz", "9"),
}

local function sumsBody(list)
    local lines = {}
    for _, item in ipairs(list) do
        table.insert(lines, item.sha256 .. "  " .. item.filename)
    end
    return table.concat(lines, "\n") .. "\n"
end

local state = {
    status = 200,
    assets = assets,
    sums = nil,
    urls = {},
}

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {
        VFOX_PYTHON_USE_UV_BUILD = "1",
        VFOX_PYTHON_UV_LIBC = "musl",
        VFOX_PYTHON_UV_BUILD_MIRROR = "https://mirror.example/",
    },
    http = function(request)
        table.insert(state.urls, request.url)
        if state.status ~= 200 then
            return { status_code = state.status }
        end
        if request.url == LATEST_RELEASE then
            return {
                status_code = 200,
                body = json.encode({ version = 1, tag = "20241016", asset_url_prefix = prefix }),
            }
        end
        -- The checksums come from GitHub even with a uv-build mirror set.
        assert(request.url == SHA256SUMS, request.url)
        return { status_code = 200, body = state.sums or sumsBody(state.assets) }
    end,
})

-- A transient failure is sent again after a pause. os.execute is disabled in plugin
-- tests, so the pause is replaced here; index_retry_test.lua checks the retries.
pauseBeforeIndexRetry = function() end

local available = plugin:Available({})
assert(#available == 3, tostring(#available))
-- The list is newest final release first: 3.13.1t is free-threaded and its final
-- 3.13.1 is not listed, so it comes after the final releases.
assert(available[1].version == "3.12.8", available[1].version)
assert(available[2].version == "3.11.11", available[2].version)
assert(available[3].version == "3.13.1t", available[3].version)

local package = plugin:PreInstall({ version = "3.12.8" })
assert(package.version == "3.12.8", package.version)
assert(package.note == "uv-build: " .. package.version, tostring(package.note))
assert(
    package.url
        == "https://mirror.example/20241016/cpython-3.12.8%2B20241016-x86_64-unknown-linux-musl-install_only_stripped.tar.gz",
    package.url
)
assert(package.sha256 == string.rep("b", 64), tostring(package.sha256))

-- latest skips the free-threaded 3.13.1t: it is newer, but is installed only when named.
local latest = plugin:PreInstall({ version = "latest" })
assert(latest.version == "3.12.8", latest.version)

local function fails(version, expected)
    local ok, err = pcall(function()
        plugin:PreInstall({ version = version })
    end)
    assert(not ok and tostring(err):find(expected, 1, true), tostring(err))
end

fails("3.9.20", "No uv-build prebuilt Python found")
fails("graalpy-24.2.0", "uv-build provides CPython only")

-- A partial request selects the newest stable release it starts, split at a
-- dot. The checksum tells the builds apart, so each case checks the archive.
local function build(version, variant, checksum)
    return asset(
        "cpython-"
            .. version
            .. "+20241016-x86_64-unknown-linux-musl-"
            .. (variant == "freethreaded" and "freethreaded-" or "")
            .. "install_only_stripped.tar.gz",
        checksum
    )
end

state.assets = {
    build("3.11.18", "default", "1"),
    build("3.12.9", "default", "2"),
    build("3.12.16", "default", "3"),
    build("3.13.18", "default", "4"),
    build("3.13.18", "freethreaded", "5"),
    build("3.16.0a2", "default", "6"),
    build("3.16.0a2", "freethreaded", "7"),
}

local function selects(version, expectedVersion, checksum)
    local package = plugin:PreInstall({ version = version })
    assert(package.version == expectedVersion, version .. " selected " .. tostring(package.version))
    assert(package.sha256 == string.rep(checksum, 64), version .. " selected the wrong archive")
end

selects("3.12", "3.12.16", "3") -- newest 3.12, not the lexically larger 3.12.9
selects("3.12.9", "3.12.9", "2") -- an exact name always wins
selects("3", "3.13.18", "4") -- the pre-release 3.16.0a2 is never a partial answer
selects("3.13", "3.13.18", "4") -- a plain minor request never picks free-threaded
selects("3.13t", "3.13.18t", "5") -- the free-threaded request names its own builds
selects("3.13.18t", "3.13.18t", "5")
selects("3.16.0a2", "3.16.0a2", "6")
selects("3.16.0a2t", "3.16.0a2t", "7")
fails("3.12.1", "No uv-build prebuilt Python found for version 3.12.1")
fails("3.1", "No uv-build prebuilt Python found for version 3.1")
fails("3.16", "No uv-build prebuilt Python found for version 3.16")

state.status = 503
local ok, err = pcall(function()
    plugin:Available({})
end)
assert(not ok and tostring(err):find("503", 1, true), tostring(err))
assert(tostring(err):find("after 3 attempts", 1, true), tostring(err))
state.status = 200

-- SHA256SUMS that is not a list of checksums, such as a page from a proxy, is read
-- as a failed request: it is sent again, then the listing fails and says so.
state.sums = "<html>captive portal</html>"
state.urls = {}
ok, err = pcall(function()
    plugin:Available({})
end)
assert(not ok and tostring(err):find("SHA256SUMS failed after 3 attempts", 1, true), tostring(err))
assert(tostring(err):find("the body is not the expected index", 1, true), tostring(err))
assert(#state.urls == 4, "one release request and three SHA256SUMS attempts, saw " .. #state.urls)

-- A checksum of the wrong length is not a SHA-256 line either.
state.sums = string.rep("a", 63) .. "  cpython-3.12.8+20241016-x86_64-unknown-linux-musl-install_only.tar.gz\n"
ok, err = pcall(function()
    plugin:PreInstall({ version = "3.12.8" })
end)
assert(not ok and tostring(err):find("SHA256SUMS failed", 1, true), tostring(err))
state.sums = nil

print("PASS: uv-build listing, archive priority, checksum and mirror")

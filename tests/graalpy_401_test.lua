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

-- GraalPy's release list is public. A bad or expired GITHUB_TOKEN or GH_TOKEN
-- must not hide Windows GraalPy entries: on 401, ask once without Authorization,
-- and read the later pages without it too.
local test = require("vfox.test")
local json = require("json")

local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local base = "https://github.com/oracle/graalpython/releases/download/"
local function pageUrl(page)
    if page == 1 then
        return GRAALPY_URL
    end
    return "https://api.github.com/repositories/129883600/releases?per_page=100&page=" .. page
end

local PAGES = 3
local pages = {}
for page = 1, PAGES do
    local tag = "graal-25.5." .. page
    local name = "graalpy3.13-25.5." .. page .. "-windows-amd64.zip"
    pages[pageUrl(page)] = {
        releases = {
            { tag_name = tag, assets = { { name = name, browser_download_url = base .. tag .. "/" .. name } } },
        },
        headers = page < PAGES and { Link = "<" .. pageUrl(page + 1) .. '>; rel="next"' } or nil,
    }
end

local state = { reject = "always", requests = {} }
local plugin = test.load({
    os = "windows",
    arch = "amd64",
    env = { GITHUB_TOKEN = "expired" },
    http = function(request)
        table.insert(state.requests, request)
        local page = pages[request.url]
        if page == nil then
            error("unexpected request: " .. request.url)
        end
        local sent = request.headers ~= nil and request.headers["Authorization"] ~= nil
        if state.reject == "always" or (state.reject == "token" and sent) then
            return { status_code = 401, body = '{"message":"Bad credentials"}' }
        end
        return { status_code = 200, headers = page.headers, body = json.encode(page.releases) }
    end,
})

local env = {}
os.getenv = function(name)
    return env[name]
end

-- Without a token, a 401 is reported once and is not sent again.
env = {}
state.reject = "always"
state.requests = {}
local ok, err = pcall(parseGraalPyWindowsVersions)
assert(not ok and tostring(err):find("HTTP 401", 1, true), tostring(err))
assert(#state.requests == 1, "no token: expected one request")
assert(state.requests[1].headers["Authorization"] == nil, "no token: no Authorization header")

-- A rejected token is dropped for the rest of the list: only page 1 is asked for twice.
env = { GITHUB_TOKEN = "expired" }
os.getenv = function(name)
    return env[name]
end
assert(os.getenv("GITHUB_TOKEN") == "expired", "the rejected-token case must set GITHUB_TOKEN")
state.reject = "token"
state.requests = {}
local versions = parseGraalPyWindowsVersions()
assert(#versions == PAGES, "every page must be read, got " .. #versions .. " versions")
local expected = {
    { pageUrl(1), "Bearer expired" },
    { pageUrl(1), nil },
    { pageUrl(2), nil },
    { pageUrl(3), nil },
}
assert(#state.requests == #expected, "expected " .. #expected .. " requests, got " .. #state.requests)
for i, want in ipairs(expected) do
    local request = state.requests[i]
    assert(request.url == want[1], "request " .. i .. " read " .. request.url)
    local authorization = request.headers["Authorization"]
    assert(authorization == want[2], "request " .. i .. " sent Authorization " .. tostring(authorization))
end

-- The cache keeps the successful fallback result.
local sent = #state.requests
versions = parseGraalPyWindowsVersions()
assert(#versions == PAGES, "the cached GraalPy list must remain available")
assert(#state.requests == sent, "the cached GraalPy list must not send another request")

print("PASS: GraalPy release listing retries a 401 without GITHUB_TOKEN or GH_TOKEN")

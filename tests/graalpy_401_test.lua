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
-- must not hide Windows GraalPy entries: on 401, ask once without Authorization.
local test = require("vfox.test")
local json = require("json")

local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local base = "https://github.com/oracle/graalpython/releases/download/graal-25.5.5/"
local releases = {
    {
        tag_name = "graal-25.5.5",
        assets = {
            {
                name = "graalpy3.13-25.5.5-windows-amd64.zip",
                browser_download_url = base .. "graalpy3.13-25.5.5-windows-amd64.zip",
            },
        },
    },
}

local state = { reject = "always", requests = {} }
local plugin = test.load({
    os = "windows",
    arch = "amd64",
    env = { GITHUB_TOKEN = "expired" },
    http = function(request)
        table.insert(state.requests, request)
        if request.url ~= GRAALPY_URL then
            error("unexpected request: " .. request.url)
        end
        local sent = request.headers ~= nil and request.headers["Authorization"] ~= nil
        if state.reject == "always" or (state.reject == "token" and sent) then
            return { status_code = 401, body = '{"message":"Bad credentials"}' }
        end
        return { status_code = 200, body = json.encode(releases) }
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

-- A rejected token is dropped and the public request succeeds once.
env = { GITHUB_TOKEN = "expired" }
os.getenv = function(name)
    return env[name]
end
assert(os.getenv("GITHUB_TOKEN") == "expired", "the rejected-token case must set GITHUB_TOKEN")
state.reject = "token"
state.requests = {}
local versions = parseGraalPyWindowsVersions()
assert(#versions == 1 and versions[1].version == "graalpy3.13-25.5.5", tostring(versions[1] and versions[1].version))
assert(
    #state.requests == 2,
    "with a rejected token: expected two requests, got "
        .. #state.requests
        .. " first="
        .. tostring(state.requests[1] and state.requests[1].headers and state.requests[1].headers["Authorization"])
)
assert(state.requests[1].headers["Authorization"] == "Bearer expired", "the first request must carry the token")
assert(state.requests[2].headers["Authorization"] == nil, "the retry must drop the token")

-- The cache keeps the successful fallback result.
local sent = #state.requests
versions = parseGraalPyWindowsVersions()
assert(#versions == 1, "the cached GraalPy list must remain available")
assert(#state.requests == sent, "the cached GraalPy list must not send another request")

print("PASS: GraalPy release listing retries a 401 without GITHUB_TOKEN or GH_TOKEN")

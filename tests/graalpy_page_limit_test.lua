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

-- The GraalPy release list is read up to 20 pages. A `next` link that never ends, such
-- as one that names its own page, must stop with an error instead of looping.
local test = require("vfox.test")
local json = require("json")

local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local MAX_PAGES = 20

local function pageUrl(page)
    if page == 1 then
        return GRAALPY_URL
    end
    return "https://api.github.com/repositories/129883600/releases?per_page=100&page=" .. page
end

local state = { requests = 0 }
test.load({
    os = "windows",
    arch = "amd64",
    env = {},
    http = function(request)
        state.requests = state.requests + 1
        local page = tonumber(request.url:match("&page=(%d+)$") or 1)
        assert(request.url == pageUrl(page), "unexpected request: " .. request.url)
        local name = "graalpy-25.1." .. page .. "-windows-amd64.zip"
        local url = "https://github.com/oracle/graalpython/releases/download/graal-25.1." .. page .. "/" .. name
        local headers
        if state.selfLink then
            headers = { Link = "<" .. request.url .. '>; rel="next"' }
        elseif page < MAX_PAGES then
            headers = { Link = "<" .. pageUrl(page + 1) .. '>; rel="next"' }
        end
        return {
            status_code = 200,
            headers = headers,
            body = json.encode({ { tag_name = "graal", assets = { { name = name, browser_download_url = url } } } }),
        }
    end,
})
os.getenv = function()
    return nil
end

state.selfLink = true
local ok, err = pcall(parseGraalPyWindowsVersions)
assert(not ok, "a page that links to itself must stop the list")
assert(tostring(err):find("Failed to list GraalPy releases: more than 20 pages", 1, true), tostring(err))
assert(state.requests == MAX_PAGES, "expected " .. MAX_PAGES .. " requests, got " .. state.requests)

-- The failed list is not cached, and a list of exactly 20 pages is read to the end.
state.selfLink = false
state.requests = 0
local versions = parseGraalPyWindowsVersions()
assert(#versions == MAX_PAGES, "expected a version from each page, got " .. #versions)
assert(state.requests == MAX_PAGES, "expected " .. MAX_PAGES .. " requests, got " .. state.requests)

print("PASS: the GraalPy release list stops after 20 pages")

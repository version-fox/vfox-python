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

-- The pyenv list is read from GitHub: the tag of the latest pyenv release, then the
-- tree of plugins/python-build/share/python-build at that tag. Every file of the tree
-- is a name, however long the list, and the patches directory is not. GITHUB_TOKEN or
-- GH_TOKEN is sent on both requests when set. The source build clones pyenv at the tag.
local test = require("vfox.test")
local json = require("json")

local RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.9.0:plugins/python-build/share/python-build"

-- More than 1000 entries, as the directory has today. The names after the first
-- thousand, such as pypy3.11, were the ones missing from the old list.
local tree = { { path = "patches", type = "tree" } }
for i = 0, 1099 do
    table.insert(tree, { path = "3.4." .. i, type = "blob" })
end
table.insert(tree, { path = "pypy3.11-7.3.20", type = "blob" })
table.insert(tree, { path = "stackless-3.7.5", type = "blob" })

local state = { tag = "v2.9.0", requests = {} }
local env = { VFOX_PYTHON_USE_UV_BUILD = "0" }

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { VFOX_PYTHON_USE_UV_BUILD = "0" },
    http = function(request)
        table.insert(state.requests, request)
        if request.url == RELEASE then
            return { status_code = 200, body = json.encode({ tag_name = state.tag }) }
        end
        if request.url == TREE then
            return { status_code = 200, body = json.encode({ truncated = false, tree = tree }) }
        end
        error("unexpected request: " .. request.url)
    end,
})

os.getenv = function(name)
    return env[name]
end
pauseBeforeIndexRetry = function() end

local function available()
    state.requests = {}
    local names = {}
    for _, item in ipairs(plugin:Available({})) do
        names[item.version] = true
    end
    return names
end

-- Every definition is listed, the ones after the first thousand too.
local names = available()
local count = 0
for _ in pairs(names) do
    count = count + 1
end
assert(count == #tree - 1, "listed " .. count .. ", want " .. (#tree - 1))
assert(names["pypy3.11-7.3.20"], "pypy3.11-7.3.20 comes after entry 1000 and must be listed")
assert(names["stackless-3.7.5"], "stackless-3.7.5 must be listed")
assert(not names["patches"], "the patches directory is not a version")
assert(#state.requests == 2, "two requests: the release and its tree")
assert(state.requests[1].url == RELEASE and state.requests[2].url == TREE, state.requests[1].url)

-- Without a token, no Authorization header is sent.
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == nil, "no token, no Authorization header")
end

-- GITHUB_TOKEN, or GH_TOKEN when it is unset, goes on both requests, as for GraalPy.
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = "token-a", GH_TOKEN = "token-b" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == "Bearer token-a", tostring(request.headers["Authorization"]))
end
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GH_TOKEN = "token-b" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == "Bearer token-b", tostring(request.headers["Authorization"]))
end
env = { VFOX_PYTHON_USE_UV_BUILD = "0" }

-- The source build clones pyenv at the tag the list was read from. The clone is made
-- to fail here, so the test sees the command and nothing is built.
local commands = {}
os.execute = function(command)
    table.insert(commands, command)
    return 1
end
local ok, err = pcall(linuxCompile, {
    rootPath = "/home/test/.vfox",
    sdkInfo = { python = { path = "/home/test/.vfox/cache/python/v-3.4.0/python-3.4.0", version = "3.4.0" } },
})
assert(not ok and tostring(err):find("git clone failed", 1, true), tostring(err))
assert(string.find(commands[1], "--branch v2.9.0 https://github.com/pyenv/pyenv.git", 1, true), commands[1])

-- The tag goes into a URL and a shell command, so a tag that is not a plain name is
-- not taken: the release is read again, and the list then fails.
state.tag = "v2.9.0 && echo"
ok, err = pcall(available)
assert(not ok and tostring(err):find("parsing release info failed after 3 attempts", 1, true), tostring(err))
for _, request in ipairs(state.requests) do
    assert(request.url == RELEASE, "the tree is not read for a tag that is not a plain name")
end
state.tag = "v2.9.0"

print("PASS: the pyenv list comes whole from the GitHub tree at the latest pyenv tag")

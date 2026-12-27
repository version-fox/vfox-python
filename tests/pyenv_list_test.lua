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
-- GH_TOKEN is sent on both requests when set, and a token GitHub rejects with 401 is
-- dropped so the public list is read without it. The source build clones pyenv at the tag.
local test = require("vfox.test")
local json = require("json")

local RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.9.0:plugins/python-build/share/python-build"
local GRAALPY_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"

-- More than 1000 entries, as the directory has today. The names after the first
-- thousand, such as pypy3.11, were the ones missing from the old list.
local tree = { { path = "patches", type = "tree" } }
for i = 0, 1099 do
    table.insert(tree, { path = "3.4." .. i, type = "blob" })
end
table.insert(tree, { path = "pypy3.12-7.3.20", type = "blob" })
table.insert(tree, { path = "pypy3.11-7.3.20", type = "blob" })
table.insert(tree, { path = "pypy3.10-7.3.19", type = "blob" })
table.insert(tree, { path = "pypy3.5-5.10.1", type = "blob" })
table.insert(tree, { path = "graalpy3.13-25.5.5", type = "blob" })
table.insert(tree, { path = "graalpy-24.2.0", type = "blob" })
table.insert(tree, { path = "stackless-3.7.5", type = "blob" })

-- `reject` makes api.github.com answer 401: "token" only when Authorization is sent, as
-- for an expired token, "tree" only for the definitions request, and "always" to every request.
local state = { tag = "v2.9.0", requests = {}, reject = nil }
local env = { VFOX_PYTHON_USE_UV_BUILD = "0" }

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { VFOX_PYTHON_USE_UV_BUILD = "0" },
    http = function(request)
        -- The GraalPy names are checked against Oracle's releases, which is not a request
        -- for the pyenv list; graalpy_installable_names_test.lua covers it.
        if request.url == GRAALPY_URL then
            local assets = {}
            for _, name in ipairs({ "graalpy3.13-25.5.5", "graalpy-24.2.0" }) do
                local file = name .. "-linux-amd64.tar.gz"
                table.insert(assets, { name = file, browser_download_url = "https://github.com/" .. file })
            end
            return { status_code = 200, body = json.encode({ { assets = assets } }) }
        end
        table.insert(state.requests, request)
        local sent = request.headers ~= nil and request.headers["Authorization"] ~= nil
        if
            state.reject == "always"
            or (state.reject == "token" and sent)
            or (state.reject == "tree" and sent and request.url == TREE)
        then
            return { status_code = 401, body = '{"message":"Bad credentials"}' }
        end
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

local oldPrint = print
local messages = {}
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    messages[#messages + 1] = table.concat(parts, " ")
end

local function available()
    state.requests = {}
    local names = {}
    local listed = plugin:Available({})
    for _, item in ipairs(listed) do
        names[item.version] = true
    end
    return names, listed
end

-- Every definition is listed, the ones after the first thousand too.
local names, listed = available()
local count = 0
for _ in pairs(names) do
    count = count + 1
end
assert(count == #tree - 1, "listed " .. count .. ", want " .. (#tree - 1))
assert(names["pypy3.12-7.3.20"], "pypy3.12-7.3.20 must be listed")
assert(names["pypy3.11-7.3.20"], "pypy3.11-7.3.20 comes after entry 1000 and must be listed")
assert(names["pypy3.10-7.3.19"], "pypy3.10-7.3.19 must be listed")
assert(names["pypy3.5-5.10.1"], "pypy3.5-5.10.1 must be listed")
assert(names["graalpy3.13-25.5.5"], "graalpy3.13-25.5.5 must be listed")
assert(names["graalpy-24.2.0"], "graalpy-24.2.0 must be listed")
assert(names["stackless-3.7.5"], "stackless-3.7.5 must be listed")

local pypyPositions = {}
for index, item in ipairs(listed) do
    if item.version:match("^pypy") then
        pypyPositions[item.version] = index
    end
end
assert(pypyPositions["pypy3.12-7.3.20"] < pypyPositions["pypy3.11-7.3.20"], "PyPy 3.12 must precede 3.11")
assert(pypyPositions["pypy3.11-7.3.20"] < pypyPositions["pypy3.10-7.3.19"], "PyPy 3.11 must precede 3.10")
assert(pypyPositions["pypy3.10-7.3.19"] < pypyPositions["pypy3.5-5.10.1"], "PyPy 3.10 must precede 3.5")

local graal25Index, graal24Index
for index, item in ipairs(listed) do
    if item.version == "graalpy3.13-25.5.5" then
        graal25Index = index
    elseif item.version == "graalpy-24.2.0" then
        graal24Index = index
    end
end
assert(graal25Index and graal24Index and graal25Index < graal24Index, "GraalPy 25.5.5 must precede 24.2.0")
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
-- An empty GITHUB_TOKEN must not hide a valid GH_TOKEN.
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = "", GH_TOKEN = "token-c" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == "Bearer token-c", tostring(request.headers["Authorization"]))
end
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = " \r", GH_TOKEN = "token-d" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == "Bearer token-d", tostring(request.headers["Authorization"]))
end

-- A token read from an env file saved with CRLF is sent without the carriage return,
-- and a token of only spaces is not sent at all.
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = "token-a\r" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == "Bearer token-a", tostring(request.headers["Authorization"]))
end
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = " \r" }
available()
for _, request in ipairs(state.requests) do
    assert(request.headers["Authorization"] == nil, tostring(request.headers["Authorization"]))
end

-- A token GitHub rejects with 401 does not take the list away: the release is asked
-- again without it, once, the tree goes without it too, and a warning says so.
local REJECTED = "Warning: GitHub rejected GITHUB_TOKEN or GH_TOKEN. Reading the pyenv list without it."
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = "expired" }
state.reject = "token"
messages = {}
names = available()
count = 0
for _ in pairs(names) do
    count = count + 1
end
assert(count == #tree - 1, "with a rejected token, listed " .. count .. ", want " .. (#tree - 1))
assert(names["pypy3.11-7.3.20"], "pypy3.11-7.3.20 must be listed with a rejected token")
assert(#state.requests == 3, "the release with the token, then the release and the tree without it")
assert(state.requests[1].url == RELEASE and state.requests[1].headers["Authorization"] == "Bearer expired")
assert(state.requests[2].url == RELEASE and state.requests[2].headers["Authorization"] == nil)
assert(state.requests[3].url == TREE and state.requests[3].headers["Authorization"] == nil)
local warned = 0
for _, message in ipairs(messages) do
    if message == REJECTED then
        warned = warned + 1
    end
end
assert(warned == 1, "the rejected token is reported once: " .. table.concat(messages, " | "))

-- The release endpoint may accept the token while only the definitions tree rejects it.
-- The same public fallback must drop Authorization for the tree and try once more.
env = { VFOX_PYTHON_USE_UV_BUILD = "0", GITHUB_TOKEN = "expired" }
state.reject = "tree"
messages = {}
names = available()
assert(names["pypy3.11-7.3.20"], "a tree-only 401 must not hide the pyenv list")
assert(#state.requests == 3, "release accepted, definitions with token rejected, definitions retried without it")
assert(state.requests[1].url == RELEASE and state.requests[1].headers["Authorization"] == "Bearer expired")
assert(state.requests[2].url == TREE and state.requests[2].headers["Authorization"] == "Bearer expired")
assert(state.requests[3].url == TREE and state.requests[3].headers["Authorization"] == nil)
warned = 0
for _, message in ipairs(messages) do
    if message == REJECTED then
        warned = warned + 1
    end
end
assert(warned == 1, "a tree-only 401 is reported once: " .. table.concat(messages, " | "))

-- Without a token there is nothing to drop: a 401 is not sent again and the list fails.
env = { VFOX_PYTHON_USE_UV_BUILD = "0" }
state.reject = "always"
messages = {}
local ok, err = pcall(available)
assert(not ok and tostring(err):find("parsing release info failed. Status: 401", 1, true), tostring(err))
assert(#state.requests == 1, "no token, no second request: " .. #state.requests)
for _, message in ipairs(messages) do
    assert(message ~= REJECTED, "no token, no warning about one")
end
state.reject = nil

-- The source build clones pyenv at the tag the list was read from. The clone is made
-- to fail here, so the test sees the command and nothing is built.
local commands = {}
os.execute = function(command)
    table.insert(commands, command)
    return 1
end
ok, err = pcall(linuxCompile, {
    rootPath = "/home/test/vfox python & test/.vfox",
    sdkInfo = {
        python = { path = "/home/test/vfox python & test/.vfox/cache/python/v-3.4.0/python-3.4.0", version = "3.4.0" },
    },
})
assert(not ok and tostring(err):find("git clone failed", 1, true), tostring(err))
assert(
    string.find(
        commands[1],
        "--branch 'v2.9.0' 'https://github.com/pyenv/pyenv.git' '/home/test/vfox python & test/.vfox/pyenv'",
        1,
        true
    ),
    commands[1]
)

-- The tag goes into a URL and a shell command, so a tag that is not a plain name is
-- not taken: the release is read again, and the list then fails.
state.tag = "v2.9.0 && echo"
ok, err = pcall(available)
assert(not ok and tostring(err):find("parsing release info failed after 3 attempts", 1, true), tostring(err))
for _, request in ipairs(state.requests) do
    assert(request.url == RELEASE, "the tree is not read for a tag that is not a plain name")
end
state.tag = "v2.9.0"

-- The source build passes the definition inside the clone by path, so
-- python-build cannot run a file in the working directory named like the version.
local buildCommands = {}
local oldPopen = io.popen
os.execute = function(command)
    table.insert(buildCommands, command)
    if command:find("git ", 1, true) then
        return 0
    end
    return 1
end
io.popen = function(command)
    if command:find("--definitions", 1, true) then
        local lines = { "3.11.8" }
        local index = 0
        return {
            read = function()
                index = index + 1
                return lines[index]
            end,
            close = function()
                return 0
            end,
        }
    end
    return oldPopen(command)
end
-- With a relative root, the definition still gets an absolute path. Without one,
-- python-build does not find the patches pyenv keeps for the version.
for root, prefix in pairs({ ["/home/test/vfox"] = "", ["vfox home"] = '"$PWD"/' }) do
    local before = #buildCommands
    local path = root .. "/cache/python/v-3.11.8/python-3.11.8"
    ok, err = pcall(linuxCompile, {
        rootPath = root,
        sdkInfo = { python = { path = path, version = "3.11.8" } },
    })
    assert(not ok and tostring(err):find("python build failed", 1, true), tostring(err))
    assert(#buildCommands == before + 2, table.concat(buildCommands, "\n"))
    local definition = root .. "/pyenv/plugins/python-build/share/python-build/3.11.8"
    local expected = "python-build' " .. prefix .. "'" .. definition .. "' '" .. path .. "'"
    local command = buildCommands[before + 2]
    assert(command:find(expected, 1, true), command)
end
io.popen = oldPopen

print = oldPrint
print("PASS: the pyenv list comes whole from the GitHub tree at the latest pyenv tag")

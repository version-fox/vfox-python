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

-- An index request that fails transiently is sent again, up to three attempts in all.
-- The wait is the Retry-After the server sent when it is usable (ten seconds at most),
-- and otherwise one second and then two. A 200 whose body is not the expected index is
-- sent again too, since a proxy or a captive portal can answer that way. Client errors
-- such as 404 are not retried. os.execute is disabled in plugin tests, so the pause is
-- replaced here and the test records the seconds instead.
local test = require("vfox.test")
local json = require("json")

local PYENV_RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local PYENV_TREE = "https://api.github.com/repos/pyenv/pyenv/git/trees/v2.6.0:plugins/python-build/share/python-build"
local SHA = string.rep("a", 64)
local PREFIX = "https://github.com/astral-sh/python-build-standalone/releases/download/20260101"
local SHA256SUMS = PREFIX .. "/SHA256SUMS"

-- The uv-build release, and its SHA256SUMS with one CPython build for linux/x86_64/gnu.
local UV_BODY = json.encode({ version = 1, tag = "20260101", asset_url_prefix = PREFIX })
local SUMS_BODY = SHA .. "  cpython-3.12.16+20260101-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz\n"

-- The pyenv release, and the tree of its python-build definitions.
local PYENV_BODY = json.encode({ tag_name = "v2.6.0" })
local TREE_BODY = json.encode({ truncated = false, tree = { { path = "3.12.16", type = "blob" } } })

-- Each request takes the next step, and the last step repeats. A step is { error = ... }
-- for a transport error, or { status = N, body = ..., headers = ... } for a response.
-- The steps are for the index: the uv-build or the pyenv release. SHA256SUMS and the pyenv
-- tree take their own steps, sumsSteps and treeSteps, and answer with their list when
-- they have none.
local state = { steps = {}, urls = {}, sumsSteps = nil, sumsUrls = {}, treeSteps = nil, treeUrls = {} }
local pauses = {}
local env = {}

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {},
    http = function(request)
        local step
        if request.url == SHA256SUMS then
            table.insert(state.sumsUrls, request.url)
            if state.sumsSteps == nil then
                return { status_code = 200, body = SUMS_BODY }
            end
            step = state.sumsSteps[math.min(#state.sumsUrls, #state.sumsSteps)]
        elseif request.url == PYENV_TREE then
            table.insert(state.treeUrls, request.url)
            if state.treeSteps == nil then
                return { status_code = 200, body = TREE_BODY }
            end
            step = state.treeSteps[math.min(#state.treeUrls, #state.treeSteps)]
        else
            table.insert(state.urls, request.url)
            step = state.steps[math.min(#state.urls, #state.steps)]
        end
        if step.error ~= nil then
            return nil, step.error
        end
        return { status_code = step.status, body = step.body, headers = step.headers }
    end,
})

-- The plugin reads its variables at call time, so each case sets the ones it needs.
os.getenv = function(name)
    return env[name]
end

-- The real pause, kept for the check of its commands below, and replaced for the cases.
local realPause = pauseBeforeIndexRetry
pauseBeforeIndexRetry = function(seconds)
    table.insert(pauses, tostring(seconds))
end

--- Runs fn against the given steps. It returns whether fn succeeded, its result or its
--- error, the number of requests sent, and the pauses taken, as "1,2".
local function run(steps, fn)
    state.urls = {}
    state.sumsUrls = {}
    state.treeUrls = {}
    state.steps = steps
    pauses = {}
    local ok, result = pcall(fn)
    return ok, result, #state.urls, tostring(table.concat(pauses, ","))
end

local function available()
    return plugin:Available({})
end

local function fails(ok, err, expected)
    assert(not ok and tostring(err):find(expected, 1, true), tostring(err))
end

local OK = { status = 200, body = UV_BODY }
local TRANSPORT = { error = "connection reset by peer" }
local UV_ENV = { VFOX_PYTHON_USE_UV_BUILD = "1", VFOX_PYTHON_UV_LIBC = "gnu" }
local PYENV_ENV = { VFOX_PYTHON_USE_UV_BUILD = "0", VFOX_PYTHON_UV_LIBC = "gnu" }

-- A 503, then a success: one pause of one second, two requests.
env = UV_ENV
local ok, result, sent, paused = run({ { status = 503 }, OK }, available)
assert(ok, tostring(result))
assert(result[1].version == "3.12.16", tostring(result[1] and result[1].version))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

-- A transport error, then a success.
ok, result, sent, paused = run({ TRANSPORT, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

-- A 429, then a 500, then a success: two pauses, of one and then two seconds.
ok, result, sent, paused = run({ { status = 429 }, { status = 500 }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 3 and paused == "1,2", "sent " .. sent .. ", paused " .. paused)

-- A failure that persists: three attempts, then an error that says so.
ok, result, sent, paused = run({ { status = 503 } }, available)
fails(ok, result, "Status: 503")
fails(ok, result, "after 3 attempts")
assert(sent == 3 and paused == "1,2", "sent " .. sent .. ", paused " .. paused)

-- A transport error that persists is retried the same way.
ok, result, sent, paused = run({ TRANSPORT }, available)
fails(ok, result, "connection reset by peer")
assert(sent == 3 and paused == "1,2", "sent " .. sent .. ", paused " .. paused)

-- A 404 is an answer, not a server failure: no retry, no pause, and no attempt count.
ok, result, sent, paused = run({ { status = 404 } }, available)
fails(ok, result, "Status: 404")
assert(not tostring(result):find(" attempts", 1, true), tostring(result))
assert(sent == 1 and paused == "", "sent " .. sent .. ", paused " .. paused)

-- An install retries the same way: PreInstall reads the index for an exact version.
ok, result, sent, paused = run({ { status = 503 }, OK }, function()
    return plugin:PreInstall({ version = "3.12.16" })
end)
assert(ok and result.note == "uv-build: " .. result.version and result.sha256 == SHA, tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

-- A Retry-After in seconds replaces the fixed wait, whatever the case of its name.
ok, result, sent, paused = run({ { status = 429, headers = { ["Retry-After"] = "3" } }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "3", "sent " .. sent .. ", paused " .. paused)

ok, result, sent, paused = run({ { status = 503, headers = { ["retry-after"] = "4" } }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "4", "sent " .. sent .. ", paused " .. paused)

-- A Retry-After longer than ten seconds is not waited for: one request, and the failure
-- names the wait the server asked for.
ok, result, sent, paused = run({ { status = 503, headers = { ["Retry-After"] = "60" } }, OK }, available)
fails(ok, result, "asked to wait 60 seconds")
fails(ok, result, "Status: 503")
assert(sent == 1 and paused == "", "sent " .. sent .. ", paused " .. paused)

-- An HTTP date is not read, so the fixed wait applies.
ok, result, sent, paused =
    run({ { status = 503, headers = { ["Retry-After"] = "Wed, 21 Oct 2026 07:28:00 GMT" } }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

-- A 200 with a body that is not JSON is sent again, as is one whose JSON lacks the list.
ok, result, sent, paused = run({ { status = 200, body = "<html>captive portal</html>" }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

ok, result, sent, paused = run({ { status = 200, body = '{"message":"rate limited"}' }, OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)

-- A body that never becomes an index fails after three attempts, and says what it was.
ok, result, sent, paused = run({ { status = 200, body = "not json" } }, available)
fails(ok, result, "the body is not the expected index")
fails(ok, result, "after 3 attempts")
assert(sent == 3 and paused == "1,2", "sent " .. sent .. ", paused " .. paused)

-- SHA256SUMS is retried in the same way once the release is read.
local SUMS_OK = { status = 200, body = SUMS_BODY }
state.sumsSteps = { { status = 503 }, SUMS_OK }
ok, result, sent, paused = run({ OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 1 and #state.sumsUrls == 2 and paused == "1", "sums " .. #state.sumsUrls .. ", paused " .. paused)

-- A page that is not a list of checksums is sent again too.
state.sumsSteps = { { status = 200, body = "<html>captive portal</html>" }, SUMS_OK }
ok, result, sent, paused = run({ OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(#state.sumsUrls == 2 and paused == "1", "sums " .. #state.sumsUrls .. ", paused " .. paused)

-- When SHA256SUMS cannot be read, the install fails after three attempts. It does not
-- fall back to a source build, and does not install without a checksum.
state.sumsSteps = { { status = 503 } }
ok, result, sent, paused = run({ OK }, function()
    return plugin:PreInstall({ version = "3.12.16" })
end)
fails(ok, result, "SHA256SUMS failed after 3 attempts")
assert(#state.sumsUrls == 3 and paused == "1,2", "sums " .. #state.sumsUrls .. ", paused " .. paused)
state.sumsSteps = nil

-- The pyenv index is retried in the same way, in the source-build mode.
env = PYENV_ENV
ok, result, sent, paused = run({ { status = 200, body = "<html>" }, { status = 200, body = PYENV_BODY } }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 2 and paused == "1", "sent " .. sent .. ", paused " .. paused)
assert(state.urls[1] == PYENV_RELEASE, state.urls[1])
assert(#state.treeUrls == 1, "one tree request once the release is read")

-- The tree of definitions is retried in the same way once the release is read.
local PYENV_OK = { status = 200, body = PYENV_BODY }
local TREE_OK = { status = 200, body = TREE_BODY }
state.treeSteps = { { status = 502 }, TREE_OK }
ok, result, sent, paused = run({ PYENV_OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(sent == 1 and #state.treeUrls == 2 and paused == "1", "tree " .. #state.treeUrls .. ", paused " .. paused)

-- A truncated tree would hide definitions, so it is not taken as the list.
state.treeSteps = { { status = 200, body = json.encode({ truncated = true, tree = {} }) }, TREE_OK }
ok, result, sent, paused = run({ PYENV_OK }, available)
assert(ok and result[1].version == "3.12.16", tostring(result))
assert(#state.treeUrls == 2 and paused == "1", "tree " .. #state.treeUrls .. ", paused " .. paused)

-- A tree that cannot be read fails after three attempts, as the release does.
state.treeSteps = { { status = 503 } }
ok, result, sent, paused = run({ PYENV_OK }, available)
fails(ok, result, "reading the pyenv definitions failed after 3 attempts")
assert(#state.treeUrls == 3 and paused == "1,2", "tree " .. #state.treeUrls .. ", paused " .. paused)
state.treeSteps = nil

-- The GitHub API answers its rate limit with 403. That is not retried, and the error
-- points at the token.
ok, result, sent, paused = run({ { status = 403 } }, available)
fails(ok, result, "parsing release info failed. Status: 403")
fails(ok, result, "Set GITHUB_TOKEN or GH_TOKEN")
assert(sent == 1 and paused == "", "sent " .. sent .. ", paused " .. paused)

-- The real wait is a shell command: `sleep` on Linux and macOS, PowerShell on Windows.
-- The shell is stubbed here to capture the command instead of running it.
local commands = {}
os.execute = function(command)
    table.insert(commands, command)
    return 0
end
realPause(1)
RUNTIME.osType = "windows"
realPause(2)
RUNTIME.osType = "linux"
assert(commands[1] == "sleep 1", commands[1])
assert(string.find(commands[2], "powershell", 1, true), commands[2])
assert(string.find(commands[2], "Start-Sleep -Seconds 2", 1, true), commands[2])

print("PASS: index requests are retried on transient failures and not on client errors")

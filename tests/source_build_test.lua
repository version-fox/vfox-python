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

-- A source build checks python-build's definitions before it builds. A version
-- python-build does not define is reported as an unknown version, while a build
-- that fails for a defined version keeps the missing build dependency hint.
local test = require("vfox.test")
local json = require("json")

local RELEASE = "https://api.github.com/repos/pyenv/pyenv/releases/latest"

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { VFOX_PYTHON_USE_UV_BUILD = "0" },
    http = function(request)
        if request.url == RELEASE then
            return { status_code = 200, body = json.encode({ tag_name = "v2.9.1" }) }
        end
        error("unexpected request: " .. request.url)
    end,
})

os.getenv = function(name)
    return ({ VFOX_PYTHON_USE_UV_BUILD = "0" })[name]
end
pauseBeforeIndexRetry = function() end

local state = {
    commands = {},
    definitions = "",
    definitionsExit = 0,
    buildExit = 0,
}

os.execute = function(command)
    state.commands[#state.commands + 1] = command
    if command:find("git ", 1, true) then
        return 0
    end
    return state.buildExit
end

io.popen = function(command)
    assert(command:find("--definitions", 1, true), "unexpected popen command: " .. command)
    local lines = {}
    for line in (state.definitions .. "\n"):gmatch("([^\n]*)\n") do
        lines[#lines + 1] = line
    end
    local index = 0
    return {
        read = function(_, format)
            assert(format == "*l", format)
            index = index + 1
            return lines[index]
        end,
        close = function()
            return state.definitionsExit
        end,
    }
end

local function ctx(version)
    return {
        rootPath = "/nonexistent/vfox/cache/python/v-" .. version,
        sdkInfo = {
            python = {
                path = "/nonexistent/vfox/cache/python/v-" .. version .. "/python-" .. version,
                version = version,
            },
        },
    }
end

-- A version that python-build does not define stops before the build and names
-- the version and `vfox search python`, without the build dependency hint. A
-- longer name that starts with the version, such as 3.13.18 for 3.13.1, is not it.
local ok, err
for _, version in ipairs({ "3.13.99", "3.13.1", "3.16.0" }) do
    state.commands = {}
    state.definitions = "3.12.16\n3.13.18\n3.16.0a3\n"
    state.definitionsExit = 0
    ok, err = pcall(linuxCompile, ctx(version))
    assert(not ok, version .. ": an undefined version must stop the build")
    err = tostring(err)
    assert(err:find("Python " .. version .. " is not a version python-build can build", 1, true), err)
    assert(err:find("vfox search python", 1, true), err)
    assert(not err:find("build dependency", 1, true), err)
    assert(#state.commands == 1, table.concat(state.commands, "\n"))
    assert(state.commands[1]:find("git ", 1, true), state.commands[1])
end

-- A defined version whose build fails keeps the missing build dependency hint,
-- wherever the version is in the list.
state.commands = {}
state.definitions = "3.12.16\n3.13.18\n3.16.0a3\n"
state.definitionsExit = 0
state.buildExit = 1
ok, err = pcall(linuxCompile, ctx("3.13.18"))
assert(not ok, "a failed build must raise")
err = tostring(err)
assert(err:find("A missing build dependency", 1, true), err)
assert(err:find("zlib1g-dev", 1, true), err)
assert(#state.commands == 2, table.concat(state.commands, "\n"))
assert(state.commands[2]:find("python-build", 1, true), state.commands[2])

-- A failed definitions listing is not mistaken for an unknown version.
state.commands = {}
state.definitions = "3.13.18\n"
state.definitionsExit = 1
state.buildExit = 0
ok, err = pcall(linuxCompile, ctx("3.13.18"))
assert(not ok, "a failed definitions listing must stop the build")
err = tostring(err)
assert(err:find("could not read python-build's version list", 1, true), err)
assert(#state.commands == 1, table.concat(state.commands, "\n"))

print("PASS: source build checks python-build definitions before blaming dependencies")

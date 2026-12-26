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

-- Detect must read the vfox user root from a real plugin path
-- (<root>/plugin/<name>), from VFOX_HOME, and from the legacy ~/.version-fox
-- root, so a Python inside any of those roots is never offered for linking.
local test = require("vfox.test")

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = { HOME = "/home/test", PATH = "/usr/bin", VFOX_HOME = false },
})

local detect = require("detect_python")

local realGetenv = os.getenv
local realOpen, realPopen = io.open, io.popen
local realPluginDirPath = RUNTIME.pluginDirPath

local function hex(value)
    return (value:gsub(".", function(char)
        return string.format("%02x", string.byte(char))
    end))
end

local function queryOutput(prefix, executable)
    return {
        "VERSION=3.12.16",
        "IMPLEMENTATION=CPython",
        "ABIFLAGS=",
        "PREFIX_HEX=" .. hex(prefix),
        "BASE_PREFIX_HEX=" .. hex(prefix),
        "EXECUTABLE_HEX=" .. hex(executable),
    }
end

local function handle(lines)
    local index = 0
    return {
        read = function(_, format)
            assert(format == "*l", format)
            index = index + 1
            return lines[index]
        end,
        close = function()
            return 0
        end,
    }
end

--- Runs Detect with one candidate executable and the given root configuration.
local function detect(prefix, pluginDirectory, env, legacyRootExists)
    local executable = prefix .. "/bin/python3"
    RUNTIME.pluginDirPath = pluginDirectory
    os.getenv = function(name)
        if name == "HOME" then
            return "/home/test"
        elseif name == "PATH" then
            return prefix .. "/bin"
        elseif name == "XDG_DATA_HOME" then
            return nil
        else
            return env[name]
        end
    end

    local files = { [executable] = true }
    if legacyRootExists then
        files["/home/test/.version-fox"] = true
    end
    io.open = function(path, mode)
        if mode == "r" and files[path] then
            return {
                close = function()
                    return true
                end,
            }
        end
        return nil
    end

    local outputs = { [executable] = queryOutput(prefix, executable) }
    io.popen = function(command)
        local queried = command:match("^'([^']*)' %-E %-s %-c ")
        if queried then
            return handle(outputs[queried] or {})
        end
        return handle({})
    end

    local ok, found = pcall(function()
        return plugin:Detect({})
    end)
    os.getenv, io.open, io.popen, RUNTIME.pluginDirPath = realGetenv, realOpen, realPopen, realPluginDirPath
    if not ok then
        error(found)
    end
    return found
end

local function assertFiltered(prefix, pluginDirectory, env, legacyRootExists, label)
    local found = detect(prefix, pluginDirectory, env or {}, legacyRootExists)
    assert(#found == 0, label .. ": expected no detection, got " .. tostring(#found))
end

-- The plugin path vfox actually creates is <root>/plugin/<name>, singular.
assertFiltered(
    "/home/test/custom-root/cache/python/v-3.12.16",
    "/home/test/custom-root/plugin/python",
    {},
    false,
    "custom root from pluginDirPath"
)

-- An old installation keeps ~/.version-fox as its root when it exists.
assertFiltered("/home/test/.version-fox/cache/python/v-3.12.16", nil, {}, true, "legacy ~/.version-fox root")

-- Without ~/.version-fox, vfox uses ~/.vfox.
assertFiltered("/home/test/.vfox/cache/python/v-3.12.16", nil, {}, false, "default ~/.vfox root")

-- VFOX_HOME covers custom roots whose path does not reveal vfox.
assertFiltered(
    "/home/test/vox-home/cache/python/v-3.12.16",
    nil,
    { VFOX_HOME = "/home/test/vox-home" },
    false,
    "custom VFOX_HOME root"
)

-- A Python outside vfox still reaches Detect, proving the harness queries it.
local found = detect("/var/test-python", "/home/test/custom-root/plugin/python", {}, false)
assert(#found == 1, tostring(#found))
assert(found[1].version == "3.12.16-system", tostring(found[1].version))
assert(found[1].path == "/var/test-python", tostring(found[1].path))

print("PASS: Detect skips vfox-managed Python under plugin, VFOX_HOME and legacy roots")

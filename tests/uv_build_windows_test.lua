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

-- A Windows uv-build archive contains python.exe and pythonw.exe only. The
-- install must create the python3 and versioned aliases next to them, as the
-- python.org routes do, so python3 resolves to the selected version.
local test = require("vfox.test")

local plugin = test.load({
    os = "windows",
    arch = "amd64",
    env = {},
})
require("util")

local realExecute, realOpen = os.execute, io.open
local commands = {}
local present = {}

os.execute = function(command)
    commands[#commands + 1] = command
    return 0
end

io.open = function(path, mode)
    if mode == "r" and present[path] then
        return {
            close = function()
                return true
            end,
        }
    end
    return nil
end

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function decodeBase64(value)
    local chunks, result, accumulator, bits = {}, {}, 0, 0
    for char in value:gmatch(".") do
        if char == "=" then
            break
        end
        local index = assert(alphabet:find(char, 1, true), "invalid base64") - 1
        accumulator = accumulator * 64 + index
        bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            local scale = 2 ^ bits
            result[#result + 1] = string.char(math.floor(accumulator / scale))
            accumulator = accumulator % scale
            if #result >= 256 then
                chunks[#chunks + 1] = table.concat(result)
                result = {}
            end
        end
    end
    chunks[#chunks + 1] = table.concat(result)
    return table.concat(chunks)
end

local function decodeCommand(value)
    local payload = assert(
        value:match("^powershell %-NoProfile %-NonInteractive %-EncodedCommand ([A-Za-z0-9+/=]+)$"),
        "unexpected PowerShell command: " .. value
    )
    local utf16 = decodeBase64(payload)
    local bytes = {}
    for i = 1, #utf16, 2 do
        bytes[#bytes + 1] = utf16:sub(i, i)
    end
    return table.concat(bytes)
end

local function copyTargets()
    local targets = {}
    for _, command in ipairs(commands) do
        local script = decodeCommand(command)
        if script:find("Copy-Item", 1, true) then
            local values = {}
            for encoded in script:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
                values[#values + 1] = decodeBase64(encoded)
            end
            targets[#targets + 1] = values[2]
        end
    end
    return targets
end

local function runInstall(installPath, version, prefix)
    prefix = prefix or installPath
    commands = {}
    present = {
        [prefix .. "\\python.exe"] = true,
        [prefix .. "\\Scripts\\pip.exe"] = true,
    }
    local ok, err = pcall(uvBuildInstall, {
        rootPath = "C:\\vfox",
        sdkInfo = {
            python = { path = installPath, version = version },
        },
    })
    if not ok then
        error(err)
    end
    return commands, present
end

local function assertAliases(targets, prefix, version)
    local major, minor = version:match("^(%d+)%.(%d+)")
    local expected = {
        prefix .. "\\python3.exe",
        prefix .. "\\python" .. major .. minor .. ".exe",
        prefix .. "\\python" .. major .. "." .. minor .. ".exe",
        prefix .. "\\pythonw3.exe",
        prefix .. "\\pythonw" .. major .. minor .. ".exe",
        prefix .. "\\pythonw" .. major .. "." .. minor .. ".exe",
    }
    assert(#targets == #expected, "alias count: " .. tostring(#targets))
    for index, target in ipairs(expected) do
        assert(targets[index] == target, "alias " .. index .. ": " .. tostring(targets[index]) .. " ~= " .. target)
    end
end

-- A Python installed directly at the SDK path.
local prefix = "C:\\vfox\\cache\\python\\v-3.12.16\\python-3.12.16"
runInstall(prefix, "3.12.16")
assertAliases(copyTargets(), prefix, "3.12.16")

-- When the archive is unpacked below the SDK path, the aliases go next to its
-- python.exe, not into the SDK path. A free-threaded version gets python3.exe as well.
local version = "3.13.18t"
local root = "C:\\vfox\\cache\\python\\v-" .. version
local nestedPrefix = root .. "/python-" .. version
runInstall(root, version, nestedPrefix)
local targets = copyTargets()
assertAliases(targets, nestedPrefix, version)
assert(targets[1] == nestedPrefix .. "\\python3.exe", tostring(targets[1]))

-- `vfox install python@3.12 --as web` passes the name of the copy as the version. The
-- names of the aliases come from the version in the note, which PreInstall resolved.
prefix = "C:\\vfox\\cache\\python\\v-web\\python-web"
commands = {}
present = { [prefix .. "\\python.exe"] = true, [prefix .. "\\Scripts\\pip.exe"] = true }
plugin:PostInstall({
    rootPath = "C:\\vfox",
    sdkInfo = { python = { name = "python", path = prefix, version = "web", note = "uv-build: 3.12.16" } },
})
assertAliases(copyTargets(), prefix, "3.12.16")

-- Linux and macOS archives already have bin/python3, so nothing is copied there.
OS_TYPE = "linux"
local realFixShebangLines = fixShebangLines
fixShebangLines = function() end
commands = {}
present = { ["/home/test/vfox/python-3.12.16/bin/python"] = true }
uvBuildInstall({
    rootPath = "/home/test/vfox",
    sdkInfo = { python = { path = "/home/test/vfox/python-3.12.16", version = "3.12.16" } },
})
assert(#commands == 0, "no alias commands outside Windows: " .. tostring(commands[1]))
fixShebangLines = realFixShebangLines
OS_TYPE = "windows"

os.execute, io.open = realExecute, realOpen
print("PASS: Windows uv-build installs create python3 and versioned aliases")

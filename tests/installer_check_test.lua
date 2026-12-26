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

-- A python.org installer must be confirmed as the published file for the requested version
-- before the plugin unpacks or runs it, on the EXE and the MSI route (issue #85). The check
-- itself needs Windows: tests/windows_installer_check.lua runs it on real files in CI.
local test = require("vfox.test")

local base = "https://www.python.org/ftp/python/"
local routes = {
    { version = "3.12.10", arch = "amd64", url = base .. "3.12.10/python-3.12.10-amd64.exe" },
    { version = "3.12.10", arch = "arm64", url = base .. "3.12.10/python-3.12.10-arm64.exe" },
    { version = "3.12.10", arch = "386", url = base .. "3.12.10/python-3.12.10.exe" },
    { version = "3.4.4", arch = "amd64", url = base .. "3.4.4/python-3.4.4.amd64.msi" },
    { version = "3.4.4", arch = "386", url = base .. "3.4.4/python-3.4.4.msi" },
}
-- The releases python.org never signed are compared with a pinned SHA-256.
for _, version in ipairs({ "2.5", "2.5.1", "2.5.2" }) do
    for arch, suffix in pairs({ amd64 = ".amd64.msi", ["386"] = ".msi" }) do
        local url = base .. version .. "/python-" .. version .. suffix
        routes[#routes + 1] = { version = version, arch = arch, url = url, pinned = true }
    end
end
local published = {}
for _, route in ipairs(routes) do
    published[route.url] = true
end
test.load({
    os = "windows",
    arch = "amd64",
    env = { TEMP = "C:\\Temp" },
    http = function(request)
        return { status_code = published[request.url] and 200 or 404 }
    end,
})
require("util")
local http = require("http")
local windowsCommand = require("windows_command")

-- The script itself, decoded from -EncodedCommand (UTF-16LE in base64). PowerShell does not run
-- here. This pins the values it gets and the parts that no published file can put to the test.
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function decodeBase64(value)
    local chunks, result, accumulator, bits = {}, {}, 0, 0
    for char in value:gmatch("[^=]") do
        accumulator = accumulator * 64 + assert(alphabet:find(char, 1, true), "invalid base64") - 1
        bits = bits + 6
        if bits >= 8 then
            bits = bits - 8
            local scale = 2 ^ bits
            result[#result + 1] = string.char(math.floor(accumulator / scale))
            accumulator = accumulator % scale
        end
        -- GopherLua runs out of registry space when one table holds a whole long script.
        if #result >= 256 then
            chunks[#chunks + 1] = table.concat(result)
            result = {}
        end
    end
    chunks[#chunks + 1] = table.concat(result)
    return table.concat(chunks)
end
local function decodeScript(command)
    return (decodeBase64(command:match("%-EncodedCommand ([A-Za-z0-9+/=]+)$")):gsub("%z", ""))
end
local checkedPath = "C:\\Users\\O'Brien [x]\\python.exe"
for arch, bits in pairs({ amd64 = "64-bit", arm64 = "ARM64", ["386"] = "32-bit" }) do
    local script = decodeScript(windowsCommand.verifyInstaller(checkedPath, "3.12.10", arch))
    local values = {}
    for value in script:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
        values[#values + 1] = decodeBase64(value)
    end
    assert(table.concat(values, "|") == checkedPath .. "|Python 3.12.10|" .. bits .. "|", table.concat(values, "|"))
    for _, part in ipairs({
        "$ErrorActionPreference = 'Stop'; ",
        "$subject -cnotmatch '^CN=Python Software Foundation, (OU=[^\",=+]+, )?O=Python Software Foundation, '",
        "$found -cne $expected",
    }) do
        assert(script:find(part, 1, true), "missing: " .. part .. "\n" .. script)
    end
    assert(script:sub(-9) == "}; exit 0", "nothing may follow the final exit: " .. script:sub(-40))
end
assert(not pcall(windowsCommand.verifyInstaller, checkedPath, "3.12.10", "mips"), "an unknown architecture")

-- Each step only records its name, so the order of the steps is visible. The table is changed in
-- place: GopherLua can detach a reassigned upvalue when an error unwinds.
local installPath = "C:\\Users\\O'Brien [x] 用户\\python"
local state = {}
http.download_file = function(_, target)
    state.downloaded = target
    return nil
end
windowsCommand.verifyInstaller = function(path, version, arch, sha256)
    state.verified = path
    state.request = version .. " " .. arch
    state.sha256 = sha256
    return "verify"
end
windowsCommand.msi = function()
    return "msi"
end
extractBundlePackages = function()
    state.steps[#state.steps + 1] = "extract"
    error("stop after extraction")
end
local realExecute, realRemove = os.execute, os.remove
os.execute = function(command)
    state.steps[#state.steps + 1] = command
    if command ~= "verify" then
        return 1
    end
    if state.answer == "raise" then
        error("no shell")
    end
    return state.answer
end
os.remove = function(path)
    state.removed = path
    if state.locked then
        return nil, "file is in use"
    end
    return true
end

local function install(route, answer, locked)
    state.steps, state.answer, state.locked = {}, answer, locked
    state.downloaded, state.verified, state.removed = nil, nil, nil
    state.request, state.sha256 = nil, nil
    RUNTIME.archType = route.arch
    local ok, err = pcall(windowsInstall, {
        sdkInfo = { python = { path = installPath, version = route.version } },
    })
    assert(not ok, "every install in this test stops early")
    return tostring(err)
end

local hashes = {}
for _, route in ipairs(routes) do
    -- A rejected file, and a check that cannot run or gives an unknown answer.
    for _, answer in ipairs({ 1, -1, "raise", true, "0" }) do
        local label = route.url .. " answer " .. tostring(answer)
        local err = install(route, answer)
        assert(err:find("Installer rejected", 1, true), label .. ": " .. err)
        assert(table.concat(state.steps, ",") == "verify", label .. ": " .. table.concat(state.steps, ","))
        assert(state.verified == state.downloaded, label .. ": the downloaded file must be checked")
        assert(state.removed == state.downloaded, label .. ": the rejected file must be deleted")
    end
    local err = install(route, nil)
    assert(err:find("Installer rejected", 1, true), "no answer: " .. err)
    err = install(route, 1, true)
    assert(err:find("could not be deleted", 1, true) and err:find("file is in use", 1, true), err)

    -- An accepted file goes on to the next step.
    err = install(route, 0)
    assert(not err:find("Installer rejected", 1, true), err)
    assert(state.steps[1] == "verify" and #state.steps > 1, table.concat(state.steps, ","))
    assert(state.request == route.version .. " " .. route.arch, route.url .. ": " .. state.request)
    if route.pinned then
        assert(#state.sha256 == 64 and not state.sha256:find("[^0-9a-f]"), route.url)
        assert(state.sha256 == windowsCommand.unsignedInstallers[route.url:match("[^/]+$")], route.url)
        assert(not hashes[state.sha256], "two files share a SHA-256: " .. route.url)
        hashes[state.sha256] = true
    else
        assert(state.sha256 == nil, route.url .. " is signed and needs no pinned SHA-256")
    end
end

os.execute, os.remove = realExecute, realRemove
print("PASS: an installer that is not the published one is rejected before use")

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

-- A python.org installer must have a valid signature by the Python Software Foundation before
-- the plugin unpacks or runs it, on the EXE and the MSI route (issue #85).
local test = require("vfox.test")

local base = "https://www.python.org/ftp/python/"
local routes = {
    { version = "3.12.10", url = base .. "3.12.10/python-3.12.10-amd64.exe" },
    { version = "3.4.4", url = base .. "3.4.4/python-3.4.4.amd64.msi" },
}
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

-- Each step only records its name, so the order of the steps is visible. The table is changed in
-- place: GopherLua can detach a reassigned upvalue when an error unwinds.
local installPath = "C:\\Users\\O'Brien [x] 用户\\python"
local state = {}
http.download_file = function(_, target)
    state.downloaded = target
    return nil
end
windowsCommand.verifySignature = function(path)
    state.verified = path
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
    local ok, err = pcall(windowsInstall, {
        sdkInfo = { python = { path = installPath, version = route.version } },
    })
    assert(not ok, "every install in this test stops early")
    return tostring(err)
end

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
end

os.execute, os.remove = realExecute, realRemove
print("PASS: installers without a valid PSF signature are rejected before use")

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

-- Pipe close has different meanings in vfox and mise. The package list must
-- be complete before any installer runs, even when close returns true.
local test = require("vfox.test")

test.load({
    os = "windows",
    arch = "amd64",
    env = { TEMP = "C:\\Temp" },
})
require("util")
local windowsCommand = require("windows_command")
local http = require("http")
local marker = "__VFOX_PYTHON_MSI_LIST_COMPLETE__"
assert(windowsCommand.filesComplete == marker)

local installer = "C:\\Python"
local url = "https://example.invalid/python.exe"
local filename = "python-3.13.7-amd64.exe"
local version = "3.13.7"
local state = {}
local realExecute, realOpen, realPopen, realRemove = os.execute, io.open, io.popen, os.remove

local function reset()
    state.commands = {}
    state.closed = 0
    state.msi = {}
    state.lines = { "core.msi", "stdlib.msi", marker }
    state.close = { value = 0 }
    state.readError = nil
    state.raiseClose = false
    state.openError = false
end

http.download_file = function()
    return nil
end
windowsCommand.verifyInstaller = function()
    return "verify"
end
extractBundlePackages = function() end
windowsCommand.msi = function(file)
    state.msi[#state.msi + 1] = file:match("[^\\]+$")
    return "msi"
end
windowsCommand.removeTree = function()
    return "remove"
end
windowsCommand.copy = function()
    return "copy"
end
windowsCommand.files = function()
    return "list"
end
os.execute = function(command)
    state.commands[#state.commands + 1] = command
    return 0
end
io.open = function()
    -- No ensurepip and venv launcher in this mock; only the listing matters.
    return nil
end
os.remove = function()
    return true
end
io.popen = function(command)
    assert(command == "list", command)
    if state.openError then
        return nil, "cannot open pipe"
    end
    local line = 0
    return {
        read = function(_, format)
            assert(format == "*l")
            line = line + 1
            if line == state.readError then
                return nil, "read error", 9
            end
            return state.lines[line]
        end,
        close = function()
            state.closed = state.closed + 1
            if state.raiseClose then
                error("close error")
            end
            return state.close.value, state.close.message
        end,
    }
end

local function run()
    return pcall(windowsInstallExe, installer, url, version, filename)
end

for _, close in ipairs({ 0, true }) do
    reset()
    state.close = { value = close }
    local ok, err = run()
    assert(ok, tostring(err))
    assert(state.closed == 1, "pipe must close once")
    assert(table.concat(state.msi, ",") == "core.msi,stdlib.msi", "only real packages may run")
end

local function fails(message)
    local ok, err = run()
    assert(not ok and tostring(err):find(message, 1, true), tostring(err))
    assert(state.closed == (state.openError and 0 or 1), "pipe must close on failure")
    assert(#state.msi == 0, "incomplete, failed or untrusted listings must not start MSI installation")
    assert(table.concat(state.commands, ",") == "verify", "no post-listing commands may run")
end

for _, close in ipairs({
    { value = 1 },
    { value = -1 },
    { value = false },
    { value = "0" },
    { message = "close errno" },
}) do
    reset()
    state.close = close
    fails("Failed to list installer packages")
end

-- mise returns true even when a child dies after emitting part of its output.
reset()
state.close = { value = true }
state.lines = { "core.msi" }
fails("missing completion marker")

reset()
state.lines = { "core.msi" }
fails("missing completion marker")

for _, lines in ipairs({
    { "core.msi", marker, marker },
    { "core.msi", marker, "stdlib.msi" },
}) do
    reset()
    state.lines = lines
    fails("unexpected output after listing completion")
end

reset()
state.lines = { "core.msi", "diagnostic", marker }
fails("unexpected installer package listing output")

reset()
state.lines = { marker }
fails("No installer MSI packages")

for _, readError in ipairs({ 2, 4 }) do
    reset()
    state.readError = readError
    fails("read error")
end

reset()
state.raiseClose = true
fails("close error")

reset()
state.openError = true
fails("cannot open pipe")

os.execute, io.open, io.popen, os.remove = realExecute, realOpen, realPopen, realRemove
print("PASS: Windows package listing requires an exact completion marker and a valid close result (vfox/mise)")

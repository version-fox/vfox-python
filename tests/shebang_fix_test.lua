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

-- The shebang repair lists executable scripts with a find permission test both
-- GNU find and BSD find accept, and reports a failed or empty listing instead of
-- claiming that zero files were checked.
local test = require("vfox.test")

test.load({
    os = "linux",
    arch = "amd64",
    env = {},
})
require("util")

local realOpen, realPopen, realExecute, realRemove = io.open, io.popen, os.execute, os.remove
local oldPrint = print

-- One table for everything the stubs share: GopherLua can detach a reassigned upvalue
-- when an error unwinds, and some cases below raise inside the plugin.
local state = {}

local function resetFiles()
    state.files = {
        ["/install/bin"] = "",
        ["/install/bin/pip"] = "#!/opt/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip')\n",
        ["/install/bin/pip3"] = "#!/opt/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip3')\n",
        ["/install/bin/python"] = "#!/bin/sh\necho 'Python 3.12.0'\n",
    }
end

io.open = function(path, mode)
    if mode == "r" or mode == nil then
        local content = state.files[path]
        if content == nil then
            return nil
        end
        local readDone = false
        return {
            read = function(_, format)
                if readDone then
                    return nil
                end
                readDone = true
                if format == "*l" then
                    return content:match("^[^\n]*")
                elseif format == "*a" or format == "*all" then
                    return content
                end
                return nil
            end,
            close = function() end,
        }
    end
    return {
        write = function(_, data)
            state.files[path] = data
            return true
        end,
        close = function() end,
    }
end

io.popen = function(command)
    state.popenCommands[#state.popenCommands + 1] = command
    local result = state.popenResults[#state.popenCommands]
    if not result then
        error("unexpected popen command: " .. command)
    end
    if result.missing then
        return nil, "no shell"
    end
    local lines = result.lines or {}
    local lineIndex = 0
    return {
        read = function(_, format)
            assert(format == "*l", format)
            lineIndex = lineIndex + 1
            if lines[lineIndex] == nil and result.readError then
                return nil, result.readError
            end
            return lines[lineIndex]
        end,
        close = function()
            if result.closeError then
                error(result.closeError)
            end
            if result.exit == nil then
                return 0
            end
            return result.exit
        end,
    }
end

os.execute = function(command)
    state.executed[#state.executed + 1] = command
    return 0
end

os.remove = function(path)
    state.files[path] = nil
    return true
end

print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    state.printed[#state.printed + 1] = table.concat(parts, " ")
end

local function resetRun(results)
    state.popenResults = results
    state.popenCommands = {}
    state.executed = {}
    state.printed = {}
end

-- The executable scripts are found, the temp shebang is rewritten and the count
-- is reported.
resetFiles()
resetRun({
    {
        lines = { "/install/bin/pip", "/install/bin/pip3", "/install/bin/python" },
        exit = 0,
    },
})
local ok, fixed = fixShebangForVersion("/install", "3.12.0")
local output = table.concat(state.printed, "\n")
assert(ok == true and fixed == 2, tostring(ok) .. " " .. tostring(fixed))
assert(#state.popenCommands == 1, table.concat(state.popenCommands, "\n"))
assert(state.popenCommands[1] == "find '/install/bin' -type f -perm -100 2>&1", state.popenCommands[1])
assert(not state.popenCommands[1]:find("+111", 1, true), state.popenCommands[1])
assert(output:find("Checked 3 files, fixed 2 files.", 1, true), output)
assert(output:find("Fixing shebang in: pip", 1, true), output)
assert(
    state.files["/install/bin/pip"] == "#!/install/bin/python\nprint('pip')\n",
    tostring(state.files["/install/bin/pip"])
)
assert(
    state.files["/install/bin/pip3"] == "#!/install/bin/python\nprint('pip3')\n",
    tostring(state.files["/install/bin/pip3"])
)
assert(
    state.files["/install/bin/python"] == "#!/bin/sh\necho 'Python 3.12.0'\n",
    tostring(state.files["/install/bin/python"])
)
assert(#state.executed == 2, table.concat(state.executed, "\n"))
assert(state.executed[1]:find("chmod +x '/install/bin/pip'", 1, true), state.executed[1])

-- A failed find prints a warning instead of reporting zero checked files.
resetFiles()
resetRun({ { lines = {}, exit = 1 } })
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(state.printed, "\n")
assert(ok == false and fixed == 0, tostring(ok) .. " " .. tostring(fixed))
assert(output:find("Warning: could not scan bin directory /install/bin", 1, true), output)
assert(not output:find("Checked 0 files", 1, true), output)

-- An empty listing for a bin directory that has files also warns.
resetFiles()
state.files["/install/bin/notes.txt"] = "not executable\n"
resetRun({
    { lines = {}, exit = 0 },
    { lines = { "/install/bin/notes.txt" }, exit = 0 },
})
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(state.printed, "\n")
assert(ok == false and fixed == 0, tostring(ok) .. " " .. tostring(fixed))
assert(#state.popenCommands == 2, table.concat(state.popenCommands, "\n"))
assert(state.popenCommands[2] == "find '/install/bin' -type f 2>&1", state.popenCommands[2])
assert(output:find("Warning: no executable files found in /install/bin", 1, true), output)
assert(not output:find("Checked 0 files", 1, true), output)

-- A listing that cannot start, breaks off or cannot be closed is not a complete
-- one: nothing is changed, and the warning gives the reason. The same holds for the
-- second listing, which only runs to explain an empty first one.
for _, failure in ipairs({
    { result = { missing = true }, reason = "no shell" },
    { result = { lines = { "/install/bin/pip" }, readError = "read failed" }, reason = "read failed" },
    { result = { lines = { "/install/bin/pip" }, closeError = "close failed" }, reason = "close failed" },
    { result = { lines = { "/install/bin/pip" }, exit = 1 }, reason = "find exited with 1" },
    {
        result = {
            lines = { "/install/bin/pip", "", "find: '/install/bin/x': Permission denied", "find: second" },
            exit = 1,
        },
        reason = "find exited with 1: find: '/install/bin/x': Permission denied",
    },
}) do
    for _, results in ipairs({ { failure.result }, { { lines = {} }, failure.result } }) do
        local label = failure.reason .. " in listing " .. #results
        resetFiles()
        local before = state.files["/install/bin/pip"]
        resetRun(results)
        ok, fixed = fixShebangForVersion("/install", "3.12.0")
        output = table.concat(state.printed, "\n")
        assert(ok == false and fixed == 0, label .. ": " .. tostring(ok) .. " " .. tostring(fixed))
        assert(#state.popenCommands == #results, label .. ": " .. table.concat(state.popenCommands, "\n"))
        assert(output:find("Warning: could not scan bin directory /install/bin", 1, true), label .. ": " .. output)
        assert(output:find(failure.reason, 1, true), label .. ": " .. output)
        assert(state.files["/install/bin/pip"] == before, label .. ": no script may be changed")
    end
end

-- A close that reports success as true is accepted, and a blank line or a message
-- from find is not a file.
resetFiles()
resetRun({ { lines = { "find: a warning", "/install/bin/pip", "", "/install/bin/python" }, exit = true } })
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(state.printed, "\n")
assert(ok == true and fixed == 1, tostring(ok) .. " " .. tostring(fixed))
assert(output:find("Checked 2 files, fixed 1 files.", 1, true), output)

-- A bin directory without any files has nothing to repair, so there is no warning.
resetFiles()
resetRun({ { lines = {} }, { lines = {} } })
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(state.printed, "\n")
assert(fixed == 0 and #state.popenCommands == 2, output)
assert(output:find("Checked 0 files", 1, true) and not output:find("Warning", 1, true), output)

print = oldPrint
io.open, io.popen, os.execute, os.remove = realOpen, realPopen, realExecute, realRemove
print("PASS: shebang repair lists executable scripts and warns on failed or empty listings")

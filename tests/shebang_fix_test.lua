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

local files = {}
local popenResults = {}
local popenCommands = {}
local popenIndex = 0
local executed = {}
local printed = {}

local function resetFiles()
    files = {
        ["/install/bin"] = "",
        ["/install/bin/pip"] = "#!/opt/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip')\n",
        ["/install/bin/pip3"] = "#!/opt/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip3')\n",
        ["/install/bin/python"] = "#!/bin/sh\necho 'Python 3.12.0'\n",
    }
end

io.open = function(path, mode)
    if mode == "r" or mode == nil then
        local content = files[path]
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
            files[path] = data
            return true
        end,
        close = function() end,
    }
end

io.popen = function(command)
    popenCommands[#popenCommands + 1] = command
    popenIndex = popenIndex + 1
    local result = popenResults[popenIndex]
    if not result then
        error("unexpected popen command: " .. command)
    end
    local lines = result.lines or {}
    local lineIndex = 0
    return {
        read = function(_, format)
            assert(format == "*l", format)
            lineIndex = lineIndex + 1
            return lines[lineIndex]
        end,
        close = function()
            return result.exit or 0
        end,
    }
end

os.execute = function(command)
    executed[#executed + 1] = command
    return 0
end

os.remove = function(path)
    files[path] = nil
    return true
end

print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    printed[#printed + 1] = table.concat(parts, " ")
end

local function resetRun(results)
    popenResults = results
    popenCommands = {}
    popenIndex = 0
    executed = {}
    printed = {}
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
local output = table.concat(printed, "\n")
assert(ok == true and fixed == 2, tostring(ok) .. " " .. tostring(fixed))
assert(#popenCommands == 1, table.concat(popenCommands, "\n"))
assert(popenCommands[1] == "find '/install/bin' -type f -perm -100", popenCommands[1])
assert(not popenCommands[1]:find("+111", 1, true), popenCommands[1])
assert(not popenCommands[1]:find("2>/dev/null", 1, true), popenCommands[1])
assert(output:find("Checked 3 files, fixed 2 files.", 1, true), output)
assert(output:find("Fixing shebang in: pip", 1, true), output)
assert(files["/install/bin/pip"] == "#!/install/bin/python\nprint('pip')\n", tostring(files["/install/bin/pip"]))
assert(files["/install/bin/pip3"] == "#!/install/bin/python\nprint('pip3')\n", tostring(files["/install/bin/pip3"]))
assert(files["/install/bin/python"] == "#!/bin/sh\necho 'Python 3.12.0'\n", tostring(files["/install/bin/python"]))
assert(#executed == 2, table.concat(executed, "\n"))
assert(executed[1]:find("chmod +x '/install/bin/pip'", 1, true), executed[1])

-- A failed find prints a warning instead of reporting zero checked files.
resetFiles()
resetRun({ { lines = {}, exit = 1 } })
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(printed, "\n")
assert(ok == false and fixed == 0, tostring(ok) .. " " .. tostring(fixed))
assert(output:find("Warning: could not scan bin directory /install/bin", 1, true), output)
assert(not output:find("Checked 0 files", 1, true), output)

-- An empty listing for a bin directory that has files also warns.
resetFiles()
files["/install/bin/notes.txt"] = "not executable\n"
resetRun({
    { lines = {}, exit = 0 },
    { lines = { "/install/bin/notes.txt" }, exit = 0 },
})
ok, fixed = fixShebangForVersion("/install", "3.12.0")
output = table.concat(printed, "\n")
assert(ok == false and fixed == 0, tostring(ok) .. " " .. tostring(fixed))
assert(#popenCommands == 2, table.concat(popenCommands, "\n"))
assert(popenCommands[2] == "find '/install/bin' -type f", popenCommands[2])
assert(output:find("Warning: no executable files found in /install/bin", 1, true), output)
assert(not output:find("Checked 0 files", 1, true), output)

print = oldPrint
io.open, io.popen, os.execute, os.remove = realOpen, realPopen, realExecute, realRemove
print("PASS: shebang repair lists executable scripts and warns on failed or empty listings")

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

-- The shebang repair lists bin scripts with a find -perm predicate that GNU
-- find accepts, rewrites shebangs that point into .version-fox/temp/, and
-- warns instead of reporting "Checked 0 files" when the listing fails or
-- finds nothing in a directory that has files.
local test = require("vfox.test")

local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {},
})

require("util")

local function linesHandle(lines, closeCode)
    local index = 0
    return {
        lines = function()
            return function()
                index = index + 1
                return lines[index]
            end
        end,
        close = function()
            return closeCode
        end,
    }
end

local function readHandle(content)
    local firstRead = false
    return {
        read = function(_, fmt)
            if fmt == "*all" then
                return content
            end
            if firstRead then
                return nil
            end
            firstRead = true
            return content:match("^[^\n]*")
        end,
        close = function() end,
    }
end

local files = {
    ["/install/bin/pip"] = "#!/home/test/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip')\n",
    ["/install/bin/pip3"] = "#!/home/test/.version-fox/temp/1734000000/python-3.12.0/bin/python\nprint('pip3')\n",
    ["/install/bin/python"] = "#!/bin/sh\necho Python 3.12.0\n",
}
local written = {}
local realOpen, realPopen, realExecute, realRemove, realPrint =
    io.open, io.popen, os.execute, os.remove, print

io.open = function(path, mode)
    if path == "/install/bin" then
        return { close = function() end }
    end
    if mode == "w" then
        return {
            write = function(_, content)
                written[path] = content
            end,
            close = function() end,
        }
    end
    if files[path] then
        return readHandle(files[path])
    end
    return realOpen(path, mode)
end
os.execute = function()
    return 0
end
os.remove = function()
    return true
end

local printed = {}
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    printed[#printed + 1] = table.concat(parts, "\t")
end

local popenCalls = {}
local findLines = { "/install/bin/pip", "/install/bin/pip3", "/install/bin/python" }
local findCloseCode = 0
local allLines = {}
io.popen = function(command)
    popenCalls[#popenCalls + 1] = command
    if command:find("-perm -u+x", 1, true) then
        return linesHandle(findLines, findCloseCode)
    end
    if command:find("-type f", 1, true) then
        return linesHandle(allLines, 0)
    end
    return nil
end

-- Normal repair: three executable files listed, two temp shebangs rewritten.
local success, fixed = fixShebangForVersion("/install", "3.12.0")
assert(success == true, tostring(success))
assert(fixed == 2, tostring(fixed))
assert(#popenCalls == 1, tostring(#popenCalls))
assert(popenCalls[1]:find("-perm -u+x", 1, true), popenCalls[1])
assert(not popenCalls[1]:find("2>/dev/null", 1, true), popenCalls[1])
assert(
    printed[#printed]:find("Checked 3 files, fixed 2 files", 1, true),
    printed[#printed]
)
assert(
    written["/install/bin/pip"]:find("#!/install/bin/python", 1, true),
    written["/install/bin/pip"]
)
assert(
    written["/install/bin/pip3"]:find("#!/install/bin/python", 1, true),
    written["/install/bin/pip3"]
)

-- A failed find must warn instead of reporting that zero files were checked.
printed = {}
popenCalls = {}
findLines = {}
findCloseCode = 1
local failedOk, failedCount = fixShebangForVersion("/install", "3.12.0")
assert(failedOk == false, tostring(failedOk))
assert(failedCount == 0, tostring(failedCount))
local failedOutput = table.concat(printed, "\n")
assert(failedOutput:find("Warning", 1, true), failedOutput)
assert(not failedOutput:find("Checked 0 files", 1, true), failedOutput)

-- An empty listing for a bin directory that has files must also warn.
printed = {}
popenCalls = {}
findLines = {}
findCloseCode = 0
allLines = { "/install/bin/pip" }
local emptyOk, emptyCount = fixShebangForVersion("/install", "3.12.0")
assert(emptyOk == false, tostring(emptyOk))
assert(emptyCount == 0, tostring(emptyCount))
local emptyOutput = table.concat(printed, "\n")
assert(emptyOutput:find("Warning", 1, true), emptyOutput)
assert(not emptyOutput:find("Checked 0 files", 1, true), emptyOutput)

io.open, io.popen, os.execute, os.remove, print =
    realOpen, realPopen, realExecute, realRemove, realPrint
print("PASS: shebang repair lists scripts with portable find and warns on a bad listing")

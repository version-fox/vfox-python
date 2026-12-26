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

-- Runs the installer check on real files, so it needs Windows. INSTALLER_DIR holds
-- python-3.14.5-amd64.exe, python-3.4.4.amd64.msi and the unsigned installers of 2.5, 2.5.1 and
-- 2.5.2 from python.org, and microsoft.exe, a program with an embedded Microsoft signature.
package.path = "./lib/?.lua;" .. package.path
local windowsCommand = require("windows_command")
local directory = assert(os.getenv("INSTALLER_DIR"), "INSTALLER_DIR is not set")

local EXE, MSI = "python-3.14.5-amd64.exe", "python-3.4.4.amd64.msi"
local UNSIGNED = "python-2.5.2.msi"
local UNSIGNED_SHA256 = assert(windowsCommand.unsignedInstallers[UNSIGNED])

local function read(name)
    local file = assert(io.open(directory .. "\\" .. name, "rb"))
    local data = file:read("*a")
    file:close()
    return data
end

local function write(name, data)
    local file = assert(io.open(directory .. "\\" .. name, "wb"))
    file:write(data)
    file:close()
    return name
end

--- Changes one byte in the middle of a file, or adds one at its end.
local function flipped(name)
    local data = read(name)
    local middle = math.floor(#data / 2)
    local byte = string.char((data:byte(middle) + 1) % 256)
    return write("flipped-" .. name, data:sub(1, middle - 1) .. byte .. data:sub(middle + 1))
end
local function extended(name)
    return write("extended-" .. name, read(name) .. "\0")
end

local failures = 0
local function check(expected, name, version, arch, sha256)
    local output = directory .. "\\output.txt"
    local command = windowsCommand.verifyInstaller(directory .. "\\" .. name, version, arch, sha256)
    -- GopherLua escapes quotes in a way cmd.exe does not read, so INSTALLER_DIR has no spaces.
    local exitCode = os.execute(command .. " > " .. output)
    local text = read("output.txt"):gsub("%s+", " ")
    local good
    if expected == "accepted" then
        good = exitCode == 0
    else
        good = exitCode ~= 0 and text:find(expected, 1, true) ~= nil
    end
    print((good and "ok   " or "FAIL ") .. name .. " as " .. version .. " " .. arch .. ": " .. exitCode .. " " .. text)
    failures = failures + (good and 0 or 1)
end

check("accepted", EXE, "3.14.5", "amd64")
check("accepted", write("O'Brien [x] & co.exe", read(EXE)), "3.14.5", "amd64")
check("accepted", MSI, "3.4.4", "amd64")

-- The values the plugin pins must be the ones of the published files.
local pinned = 0
for name, sha256 in pairs(windowsCommand.unsignedInstallers) do
    local version = name:match("^python%-([%d.]*%d)%.")
    check("accepted", name, version, name:find(".amd64.", 1, true) and "amd64" or "386", sha256)
    pinned = pinned + 1
end
assert(pinned == 6, "expected 6 unsigned installers, found " .. pinned)
check("accepted", write("O'Brien [a-b] & co.msi", read(UNSIGNED)), "2.5.2", "386", UNSIGNED_SHA256)

-- A genuine, signed installer of another release or architecture.
check("the file is Python 3.14.5 (64-bit)", EXE, "3.14.4", "amd64")
check("the file is Python 3.14.5 (64-bit)", EXE, "3.14.5", "386")
check("the file is Python 3.14.5 (64-bit)", EXE, "3.14.5", "arm64")
check("the file is Python 3.4.4 (64-bit)", MSI, "3.4.3", "amd64")
check("the file is Python 3.4.4 (64-bit)", MSI, "3.4.4", "386")

-- A changed file, a file from another publisher, an unsigned file and something else.
check("signature status", flipped(EXE), "3.14.5", "amd64")
check("signature status", extended(EXE), "3.14.5", "amd64")
check("signature status", flipped(MSI), "3.4.4", "amd64")
check("unexpected signer: CN=Microsoft", "microsoft.exe", "3.14.5", "amd64")
check("signature status NotSigned", UNSIGNED, "2.5.2", "386")
check("SHA-256 is", flipped(UNSIGNED), "2.5.2", "386", UNSIGNED_SHA256)
check("signature status", write("text.exe", "not an installer"), "3.14.5", "amd64")
check("Installer check failed", "missing.exe", "3.14.5", "amd64")

if failures > 0 then
    error(failures .. " installer checks gave the wrong answer")
end
print("Installer check passed")

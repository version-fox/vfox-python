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

package.path = "./lib/?.lua;" .. package.path
RUNTIME = { osType = "windows", archType = "amd64", pluginDirPath = "C:\\Plugin's & %USERNAME% ! store" }
OS_TYPE = "windows"
local state = { commands = {}, closeCount = 0 }
local complete = "__VFOX_PYTHON_MSI_LIST_COMPLETE__"
-- Answers for the installer HEAD requests, keyed by URL; other URLs are 404.
local heads = {}
local function reset()
    for key in pairs(state) do
        state[key] = nil
    end
    state.commands = {}
    state.closeCount = 0
end
package.preload.http = function()
    return {
        download_file = function()
            return nil
        end,
        head = function(request)
            return { status_code = heads[request.url] or 404 }, nil
        end,
    }
end
package.preload.html = function()
    return {}
end
package.preload.json = function()
    return {}
end
local oldExecute, oldPopen, oldOpen, oldClose, oldRemove = os.execute, io.popen, io.open, io.close, os.remove
local oldGetenv = os.getenv
-- The layout goes under TEMP, so the tests give TEMP a plain Windows path.
os.getenv = function(name)
    if name == "TEMP" then
        return "C:\\Users\\Runner\\AppData\\Local\\Temp"
    elseif name == "SystemRoot" then
        return "C:\\Windows"
    end
    return oldGetenv(name)
end

-- Decode the command independently so the test inspects what PowerShell will
-- execute, rather than only checking a command string prefix.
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
            -- Flush in chunks: one table slot per byte overflows GopherLua's registry
            -- on the longer PowerShell scripts.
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
        "PowerShell command must contain only an unquoted base64 payload: " .. value
    )
    local utf16 = decodeBase64(payload)
    assert(#utf16 % 2 == 0, "incomplete UTF-16LE code unit")
    local chunks, bytes = {}, {}
    for i = 1, #utf16, 2 do
        assert(utf16:byte(i) < 128 and utf16:byte(i + 1) == 0, "script must use ASCII UTF-16LE")
        bytes[#bytes + 1] = utf16:sub(i, i)
        if #bytes >= 256 then
            chunks[#chunks + 1] = table.concat(bytes)
            bytes = {}
        end
    end
    chunks[#chunks + 1] = table.concat(bytes)
    local script = table.concat(chunks)
    assert(script:find("$ErrorActionPreference = 'Stop'; ", 1, true) == 1, "error preference must execute")
    assert(
        script:find("$ProgressPreference = 'SilentlyContinue'; ", 1, true),
        "PowerShell progress must not pollute installer output"
    )
    return script
end

-- Returns the destination of every Copy-Item command, in the order they ran.
local function copyTargets()
    local targets = {}
    for _, command in ipairs(state.commands) do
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
local function contains(list, value)
    for _, item in ipairs(list) do
        if item == value then
            return true
        end
    end
    return false
end
os.execute = function(command)
    state.commands[#state.commands + 1] = command
    -- Native paths must never be expanded as cmd variables or tokenized on spaces.
    assert(command:find("powershell ", 1, true), "unquoted Windows command: " .. command)
    assert(not command:find("%%") and not command:find("!"), "cmd expansion in command: " .. command)
    decodeCommand(command)
    return #state.commands == state.failOn and 1 or 0
end
io.popen = function(command)
    local exitCode = os.execute(command)
    local files, i = state.files or { "core.msi", "stdlib.msi", complete }, 0
    return {
        -- vfox 1.1.0's Windows handle exposes read, not lines.
        read = function(_, format)
            assert(format == "*l", format)
            i = i + 1
            if state.readFailure == "raise" and i == 2 then
                error("read failed")
            end
            if state.readFailure == "return" and i == 2 then
                return nil, "read returned an error", 9
            end
            if state.readFailure == "after-marker" and i == #files + 1 then
                return nil, "read failed after marker", 9
            end
            return files[i]
        end,
        close = function()
            state.closeCount = state.closeCount + 1
            if state.closeFailure then
                error("close failed")
            end
            -- vfox returns a numeric exit status; mise can return true on a
            -- failed process too. A table preserves explicitly nil/false.
            if state.listExit then
                return state.listExit.value, state.listExit.message
            end
            return exitCode
        end,
    }
end
io.open = function()
    return { close = function() end }
end
io.close = function(file)
    return file:close()
end
os.remove = function()
    return true
end
require("util")
local windowsCommand = require("windows_command")
local bundle = require("bundle")
-- The installer is not on disk here, so the packages step is stubbed. It issues the same
-- expand.exe command as the real step, and the bundle tests further down cover the parsing.
local stubbedScratch = ""
extractBundlePackages = function(installerPath, scratchPath)
    stubbedScratch = scratchPath
    if os.execute(windowsCommand.expand(scratchPath .. "\\packages.cab", scratchPath .. "\\packages")) ~= 0 then
        error("could not unpack the packages")
    end
end
local path = "C:\\Users\\Mechael Jackson's & %USERNAME% !\\python-3.14.5"
windowsInstallExe(path, "https://example.invalid/python.exe", "3.14.5", "python.exe")
assert(#state.commands >= 7, "installer, enumeration, MSI, pip and aliases must be exercised")
-- The packages are unpacked by expand.exe under TEMP, and removed when the install is done.
local function literalArguments(command)
    local values = {}
    for encoded in decodeCommand(command):gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
        values[#values + 1] = decodeBase64(encoded)
    end
    return values
end
local extractArguments = literalArguments(state.commands[2])
local listingScript = decodeCommand(state.commands[3])
assert(
    listingScript:find("try { Get-ChildItem", 1, true)
        and listingScript:find(
            " -ErrorAction Stop | ForEach-Object { $_.Name }; Write-Output '"
                .. complete
                .. "' } catch { exit 1 }; exit 0",
            1,
            true
        ),
    "the marker may only follow successful enumeration"
)
local scratchDir = stubbedScratch
assert(
    scratchDir:find("C:\\Users\\Runner\\AppData\\Local\\Temp\\vfox-python-", 1, true) == 1
        and not scratchDir:find("%", 1, true),
    "the packages must be extracted under TEMP, where the installer path has no percent signs"
)
assert(
    extractArguments[1] == "C:\\Windows\\System32\\expand.exe" and extractArguments[2] == "-F:*",
    "expand.exe must be the System32 binary and unpack the installer's cabinets, with its wildcard passed as a value"
)
local scratchRemoved = false
for _, command in ipairs(state.commands) do
    if decodeCommand(command):find("Remove-Item", 1, true) then
        scratchRemoved = literalArguments(command)[1] == scratchDir
    end
end
assert(scratchRemoved, "the extracted packages must be removed after installation")

-- bundle.lua reads a synthetic installer laid out like a python.org EXE: an MZ/PE header, a
-- .wixburn section, and a Burn header that places the UX container after the stub and the
-- attached containers after the engine.
local function u16(value)
    return string.char(value % 256, math.floor(value / 256) % 256)
end
local function u32(value)
    return string.char(
        value % 256,
        math.floor(value / 256) % 256,
        math.floor(value / 65536) % 256,
        math.floor(value / 16777216) % 256
    )
end
local function zeros(count)
    return string.rep("\0", count)
end
-- Built from a few large pieces: GopherLua's table.concat overflows on one piece per byte.
local synthetic = table.concat({
    "MZ",
    zeros(0x3C - 2),
    u32(0x80),
    zeros(0x80 - 0x40),
    "PE\0\0",
    zeros(2),
    u16(1),
    zeros(12),
    u16(0xE0),
    zeros(2),
    zeros(0xE0),
    ".wixburn",
    zeros(12),
    u32(0x400),
    zeros(0x400 - 0x190),
    u32(0x00F14300),
    u32(2),
    zeros(16),
    u32(0x1000),
    u32(0),
    u32(0),
    u32(0),
    u32(1),
    u32(2),
    u32(0x100),
    u32(0x200),
    zeros(0x1000 - 0x438),
    zeros(0x100 + 0x200),
})
assert(#synthetic == 0x1300, "the synthetic installer has the layout the tests expect")
local function fakeFile(content)
    local position = 0
    return {
        seek = function(_, _, offset)
            position = offset
        end,
        read = function(_, count)
            local data = content:sub(position + 1, position + count)
            position = position + #data
            if #data == 0 then
                return nil
            end
            return data
        end,
    }
end
local ranges = bundle.containers(fakeFile(synthetic))
assert(ranges[0].offset == 0x1000 and ranges[0].size == 0x100, "the UX container follows the stub")
assert(ranges[1].offset == 0x1100 and ranges[1].size == 0x200, "attached containers follow the engine")
assert(not pcall(bundle.containers, fakeFile("XX" .. string.rep("\0", 0x200))), "a file without MZ is rejected")

local manifest = bundle.parseManifest(
    '<BurnManifest xmlns="http://schemas.microsoft.com/wix/2008/Burn">'
        .. '<Container Id="UXContainer" FilePath="u.exe" Attached="yes" AttachedIndex="0" />'
        .. '<Container Id="WixAttachedContainer" FilePath="python.exe" AttachedIndex="1" Attached="yes" Primary="yes" />'
        .. '<Payload Id="core_AllUsers" FilePath="core.msi" Packaging="embedded" SourcePath="a0" Container="WixAttachedContainer" />'
        .. '<Payload Id="core_AllUsers_pdb" FilePath="core_pdb.msi" Packaging="external" DownloadUrl="https://example.invalid/core_pdb.msi" SourcePath="core_pdb.msi" />'
        .. '<Payload Id="core_JustForMe" FilePath="core.msi" Packaging="embedded" SourcePath="a1" Container="WixAttachedContainer" />'
        .. "</BurnManifest>"
)
assert(manifest.attachedIndex == 1, "the primary attached container is container 1")
assert(
    #manifest.payloads == 2 and manifest.payloads[1].file == "core.msi" and manifest.payloads[1].source == "a0",
    "embedded payloads map their MSI name to their cabinet member, and external ones are skipped"
)
local expandArguments = literalArguments(windowsCommand.expand("C:\\a\\x.cab", "C:\\a\\out"))
assert(
    expandArguments[1] == "C:\\Windows\\System32\\expand.exe"
        and expandArguments[2] == "-F:*"
        and expandArguments[3] == "C:\\a\\x.cab"
        and expandArguments[4] == "C:\\a\\out",
    "expand.exe takes the full System32 path, -F:*, the cabinet and the folder"
)
assert(
    decodeCommand(windowsCommand.makeDirectory("C:\\a")):find("New-Item", 1, true),
    "folders are created with New-Item"
)
reset()
windowsInstallMsi(path, "https://example.invalid/python.msi", "3.4.4", "python.msi")
-- The signature check, the MSI, ensurepip, six python aliases and six venv launcher aliases.
assert(#state.commands == 15, "MSI, pip and every alias must run: " .. #state.commands)
-- pip runs through the logging wrapper, with the interpreter and its arguments intact.
local pip = decodeCommand(state.commands[3])
local pipValues = {}
for encoded in pip:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
    pipValues[#pipValues + 1] = decodeBase64(encoded)
end
assert(pipValues[1] == path .. "\\python.exe", tostring(pipValues[1]))
assert(
    table.concat(pipValues, " ", 2) == "-E -s -m ensurepip -U --default-pip",
    "pip arguments changed: " .. table.concat(pipValues, " ", 2)
)
assert(pip:find("-RedirectStandardError", 1, true), "pip output must go to a file")
local msiTargets = copyTargets()
for _, name in ipairs({
    "python3.exe",
    "python34.exe",
    "python3.4.exe",
    "pythonw3.exe",
    "pythonw34.exe",
    "pythonw3.4.exe",
}) do
    assert(contains(msiTargets, path .. "\\" .. name), "MSI install must create " .. name)
end
reset()
state.failOn = 4
local msiOk, msiErr = pcall(windowsInstallMsi, path, "https://example.invalid/python.msi", "3.4.4", "python.msi")
assert(not msiOk and tostring(msiErr):find("Failed to create Python executable alias", 1, true), tostring(msiErr))
for _, failure in ipairs({
    { 1, "Installer rejected" },
    { 2, "Extracting installer packages failed" },
    { 4, "Install msi failed" },
    { 8, "executable alias" },
}) do
    reset()
    state.failOn = failure[1]
    local ok, err = pcall(function()
        windowsInstallExe(path, "https://example.invalid/python.exe", "3.14.5", "python.exe")
    end)
    assert(not ok and tostring(err):find(failure[2], 1, true), tostring(err))
end
-- The successful list is identical under the numeric and boolean APIs.
reset()
state.listExit = { value = true }
windowsInstallExe(path, "https://example.invalid/python.exe", "3.14.5", "python.exe")
assert(state.closeCount == 1 and #state.commands >= 7, "mise's complete listing must install")
for _, failure in ipairs({
    {
        name = "partial listing exits nonzero",
        files = { "core.msi" },
        exit = { value = 1 },
        message = "Failed to list installer packages",
    },
    {
        name = "mise reap does not prove completion",
        files = { "core.msi" },
        exit = { value = true },
        message = "missing completion marker",
    },
    { name = "listing raised read failure", readFailure = "raise", message = "read failed" },
    { name = "listing returned read failure", readFailure = "return", message = "read returned an error" },
    { name = "read failure after marker", readFailure = "after-marker", message = "read failed after marker" },
    { name = "listing close failure", closeFailure = true, message = "close failed" },
    { name = "false close result", exit = { value = false }, message = "Failed to list installer packages" },
    { name = "nil close result", exit = { message = "close errno" }, message = "close errno" },
    { name = "string zero close", exit = { value = "0" }, message = "Failed to list installer packages" },
    { name = "numeric failure with marker", exit = { value = 1 }, message = "Failed to list installer packages" },
    { name = "numeric success missing marker", files = { "core.msi" }, message = "missing completion marker" },
    { name = "duplicate marker", files = { "core.msi", complete, complete }, message = "unexpected output after" },
    { name = "trailing output", files = { "core.msi", complete, "stdlib.msi" }, message = "unexpected output after" },
    {
        name = "non-MSI output",
        files = { "readme.txt", complete },
        message = "unexpected installer package listing output",
    },
    { name = "no MSI packages", files = { complete }, message = "No installer MSI packages" },
}) do
    reset()
    state.files = failure.files
    state.listExit = failure.exit
    state.readFailure = failure.readFailure
    state.closeFailure = failure.closeFailure
    local ok, err = pcall(windowsInstallExe, path, "https://example.invalid/python.exe", "3.14.5", "python.exe")
    assert(not ok and tostring(err):find(failure.message, 1, true), failure.name .. ": " .. tostring(err))
    assert(state.closeCount == 1, failure.name .. ": listing handle must be closed")
    assert(#state.commands == 3, failure.name .. ": no MSI or pip may run before enumeration succeeds")
end
-- Installer selection: python.org's EXE wins when it publishes one for the
-- architecture, the MSI is the fallback, and a release with neither fails.
local base = "https://www.python.org/ftp/python/"
-- Replaces the URLs that answer 200. The table is mutated rather than
-- reassigned: the preload's closure keeps the table it first captured.
local function setHeads(urls)
    for url in pairs(heads) do
        heads[url] = nil
    end
    for _, url in ipairs(urls) do
        heads[url] = 200
    end
end

local function selectInstaller(version, arch, published)
    setHeads(published)
    RUNTIME.archType = arch
    local ok, result = pcall(getReleaseForWindows, version)
    RUNTIME.archType = "amd64"
    if ok then
        return result
    end
    return nil, tostring(result)
end
assert(
    selectInstaller(
        "3.12.2",
        "amd64",
        { base .. "3.12.2/python-3.12.2-amd64.exe", base .. "3.12.2/python-3.12.2.amd64.msi" }
    ) == base .. "3.12.2/python-3.12.2-amd64.exe",
    "EXE must win over MSI"
)
assert(
    selectInstaller("3.4.4", "amd64", { base .. "3.4.4/python-3.4.4.amd64.msi" })
        == base .. "3.4.4/python-3.4.4.amd64.msi",
    "MSI must be the fallback"
)
assert(
    selectInstaller("3.12.2", "arm64", { base .. "3.12.2/python-3.12.2-arm64.exe" })
        == base .. "3.12.2/python-3.12.2-arm64.exe"
)
assert(
    selectInstaller("3.12.2", "arm64", { base .. "3.12.2/python-3.12.2.arm64.msi" })
        == base .. "3.12.2/python-3.12.2.arm64.msi"
)
assert(selectInstaller("3.12.2", "386", { base .. "3.12.2/python-3.12.2.exe" }) == base .. "3.12.2/python-3.12.2.exe")
assert(selectInstaller("3.12.2", "386", { base .. "3.12.2/python-3.12.2.msi" }) == base .. "3.12.2/python-3.12.2.msi")
local missing, missingErr = selectInstaller("3.12.2", "amd64", {})
assert(missing == nil and tostring(missingErr):find("No available installer found", 1, true), tostring(missingErr))

-- The dispatcher takes the same route: an MSI-only release runs the MSI path.
reset()
setHeads({ base .. "3.4.4/python-3.4.4.amd64.msi" })
windowsInstall({ sdkInfo = { python = { path = path, version = "3.4.4" } } })
assert(#state.commands == 15, "the MSI route must run the MSI, pip and every alias: " .. #state.commands)
setHeads({})

local windows = require("windows_command")
for _, value in ipairs({
    "",
    "f",
    "fo",
    "foo",
    "foob",
    "fooba",
    "foobar",
    "C:\\用户\\Mechael's & %USERNAME% !\\",
    'quotes"stay data',
}) do
    local script = decodeCommand(windows.native("program.exe", { value }))
    local arguments = {}
    for encoded in script:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
        arguments[#arguments + 1] = decodeBase64(encoded)
    end
    assert(
        #arguments == 2 and arguments[1] == "program.exe" and arguments[2] == value,
        "native argument changed after payload decoding"
    )
    assert(script:find("; exit $LASTEXITCODE", 1, true), "native exit status must propagate")
end
do
    local logged = decodeCommand(windows.pythonLogged("C:\\MSI files & %TEMP% !\\python.exe", { "-m", "ensurepip" }))
    local values = {}
    for encoded in logged:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
        values[#values + 1] = decodeBase64(encoded)
    end
    assert(values[1] == "C:\\MSI files & %TEMP% !\\python.exe", "the interpreter path must reach PowerShell unchanged")
    assert(table.concat(values, " ", 2) == "-m ensurepip", "the interpreter arguments must reach PowerShell unchanged")
    assert(logged:find("; exit $exitCode", 1, true), "the interpreter exit code must propagate")
end
for _, case in ipairs({
    {
        file = "C:\\MSI files\\core.msi",
        path = "C:\\User files\\Python",
        expected = '/quiet /a "C:\\MSI files\\core.msi" TargetDir="C:\\User files\\Python"',
    },
    {
        file = "C:\\MSI files & %TEMP% !\\stdlib.msi",
        path = "C:\\User's & !\\Python files\\",
        expected = '/quiet /a "C:\\MSI files & %TEMP% !\\stdlib.msi" TargetDir="C:\\User\'s & !\\Python files\\\\"',
    },
}) do
    local msi = decodeCommand(windows.msi(case.file, case.path))
    assert(msi:find("Start-Process -FilePath msiexec.exe -Wait -PassThru", 1, true))
    assert(msi:find("; exit $process.ExitCode", 1, true))
    local encoded = assert(msi:match("FromBase64String%('([A-Za-z0-9+/=]*)'%)"))
    local arguments = decodeBase64(encoded)
    assert(arguments == case.expected, "MSI arguments changed: " .. arguments)
    assert(not msi:find("Junction", 1, true), "ordinary paths must not need a junction")
end
local junction = decodeCommand(windows.msi("C:\\MSI %SOURCE% files\\core.msi", path))
local values = {}
for encoded in junction:gmatch("FromBase64String%('([A-Za-z0-9+/=]*)'%)") do
    values[#values + 1] = decodeBase64(encoded)
end
assert(values[1] == path, "junction target must retain the literal percent path")
assert(values[2] == '/quiet /a "C:\\MSI %SOURCE% files\\core.msi" TargetDir=', "MSI source must remain unchanged")
assert(junction:find("New-Item -ItemType Junction", 1, true), "percent paths need a temporary junction")
assert(junction:find("[IO.Path]::GetTempPath()", 1, true), "junction must be outside the SDK directory")
assert(junction:find("$temp.Contains('%')", 1, true), "a percent-containing TEMP must fail safely")
assert(junction:find("[Guid]::NewGuid()", 1, true), "junction name must be unique")
assert(junction:find("[IO.Directory]::Exists($target)", 1, true), "junction target must already exist")
assert(junction:find("+ [char]34 + $alias + [char]34", 1, true), "MSI TargetDir must use the quoted alias")
assert(
    junction:find("finally", 1, true) and junction:find("[IO.Directory]::Delete($alias)", 1, true),
    "junction must be cleaned without deleting the SDK"
)
assert(
    not junction:find("-Recurse", 1, true) and not junction:find("Remove-Item", 1, true),
    "cleanup must not recurse into the junction target"
)
assert(
    junction:find("-Wait -PassThru", 1, true) and junction:find("$exitCode = $process.ExitCode", 1, true),
    "MSI exit code must be preserved"
)
assert(junction:find("; exit $exitCode", 1, true), "cleanup must precede the MSI exit")
assert(not pcall(windows.msi, 'C:\\bad"path\\python.msi', path), "invalid Windows quote must fail")
assert(not pcall(windows.native, "bad\nprogram", {}), "control characters must fail")
os.execute, io.popen, io.open, io.close, os.remove = oldExecute, oldPopen, oldOpen, oldClose, oldRemove
os.getenv = oldGetenv
print("Windows installer command paths and shell expansion regression passed")

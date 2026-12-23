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

-- Unpacking a python.org EXE must close the installer on every path out, so a
-- failed unpack does not leave the download open and block its removal.
local test = require("vfox.test")

test.load({
    os = "windows",
    arch = "amd64",
    env = {},
})
require("util")
local bundle = require("bundle")

local realExecute, realOpen, realRename = os.execute, io.open, os.rename
local realContainers, realReadRange, realParseManifest = bundle.containers, bundle.readRange, bundle.parseManifest

local installerPath = "C:\\cache\\python-3.12.10-amd64.exe"
local scratchPath = "C:\\Temp\\vfox-python-test"
local state = {}

local function reset()
    state.commands = 0
    state.failOn = nil
    state.installerClosed = 0
    state.manifestClosed = 0
    state.renamed = nil
    state.renameError = nil
    state.closeError = nil
    state.noManifest = false
    state.closedBefore = {}
    bundle.containers = function()
        return {
            [0] = { offset = 0, size = 1 },
            [1] = { offset = 1, size = 1 },
        }
    end
    bundle.readRange = function()
        return "cab"
    end
    bundle.parseManifest = function()
        return {
            attachedIndex = 1,
            payloads = {
                { file = "core.msi", source = "a0" },
            },
        }
    end
    os.execute = function()
        state.commands = state.commands + 1
        state.closedBefore[state.commands] = state.installerClosed
        if state.failOn == state.commands then
            return 1
        end
        return 0
    end
    os.rename = function(from, to)
        if state.renameError then
            return nil, state.renameError
        end
        state.renamed = { from, to }
        return true
    end
    io.open = function(path, mode)
        if mode == "rb" and path == installerPath then
            return {
                close = function()
                    state.installerClosed = state.installerClosed + 1
                    if state.closeError then
                        error(state.closeError)
                    end
                end,
            }
        elseif mode == "rb" and path == scratchPath .. "\\ux\\0" and not state.noManifest then
            return {
                read = function()
                    return "manifest"
                end,
                close = function()
                    state.manifestClosed = state.manifestClosed + 1
                end,
            }
        elseif mode == "wb" then
            return {
                write = function() end,
                close = function() end,
            }
        end
        return nil
    end
end

-- When the UX cabinet unpack fails, the installer is still closed.
reset()
state.failOn = 3
local ok, err = pcall(extractBundlePackages, installerPath, scratchPath)
assert(not ok and tostring(err):find("could not unpack the UX cabinet", 1, true), tostring(err))
assert(state.installerClosed == 1, "failed unpack must close the installer")

-- A manifest read/parse failure closes both the manifest and the installer.
reset()
bundle.parseManifest = function()
    error("bad manifest")
end
ok, err = pcall(extractBundlePackages, installerPath, scratchPath)
assert(not ok and tostring(err):find("bad manifest", 1, true), tostring(err))
assert(state.installerClosed == 1, "manifest failure must close the installer")
assert(state.manifestClosed == 1, "manifest failure must close the manifest")

-- Successful extraction closes the installer once and names the MSI packages.
reset()
ok, err = pcall(extractBundlePackages, installerPath, scratchPath)
assert(ok, tostring(err))
assert(state.commands == 4, tostring(state.commands))
assert(state.installerClosed == 1, "successful unpack must close the installer once")
assert(state.manifestClosed == 1, "manifest must be closed")
assert(state.renamed[1] == scratchPath .. "\\packages\\a0", tostring(state.renamed[1]))
assert(state.renamed[2] == scratchPath .. "\\packages\\core.msi", tostring(state.renamed[2]))
assert(state.closedBefore[4] == 1, "the installer must be closed before the packages are unpacked")

-- Every other way out reports its own error and closes the installer exactly once,
-- whether it fails while the installer is still open or after it was closed.
for _, failure in ipairs({
    {
        message = "the UX cabinet has no bundle manifest",
        prepare = function()
            state.noManifest = true
        end,
    },
    {
        message = "names a container the installer does not have",
        prepare = function()
            bundle.parseManifest = function()
                return { attachedIndex = 7, payloads = {} }
            end
        end,
    },
    {
        message = "could not unpack the packages",
        prepare = function()
            state.failOn = 4
        end,
    },
    {
        message = "cannot name core.msi: access denied",
        prepare = function()
            state.renameError = "access denied"
        end,
    },
    {
        message = "the bundle manifest lists no MSI packages",
        prepare = function()
            bundle.parseManifest = function()
                return { attachedIndex = 1, payloads = { { file = "readme.txt", source = "a0" } } }
            end
        end,
    },
}) do
    reset()
    failure.prepare()
    ok, err = pcall(extractBundlePackages, installerPath, scratchPath)
    assert(not ok and tostring(err):find(failure.message, 1, true), failure.message .. ": " .. tostring(err))
    assert(state.installerClosed == 1, failure.message .. ": closed " .. state.installerClosed .. " times")
end

-- A close that fails does not hide the error that stopped the unpack.
reset()
state.failOn = 3
state.closeError = "close failed"
ok, err = pcall(extractBundlePackages, installerPath, scratchPath)
assert(not ok and tostring(err):find("could not unpack the UX cabinet", 1, true), tostring(err))

-- expand.exe comes from the Windows folder of this machine, or from the usual one
-- when SystemRoot is not set, so a different expand on PATH is never used.
local windowsCommand = require("windows_command")
local realNative, realGetenv = windowsCommand.native, os.getenv
windowsCommand.native = function(program)
    return program
end
for _, case in ipairs({
    { root = "D:\\WINNT", expected = "D:\\WINNT\\System32\\expand.exe" },
    { root = "D:\\WINNT\\", expected = "D:\\WINNT\\System32\\expand.exe" },
    { root = "", expected = "C:\\Windows\\System32\\expand.exe" },
    { root = nil, expected = "C:\\Windows\\System32\\expand.exe" },
}) do
    os.getenv = function(name)
        assert(name == "SystemRoot", name)
        return case.root
    end
    local program = windowsCommand.expand("x.cab", "out")
    assert(program == case.expected, tostring(case.root) .. ": " .. tostring(program))
end
windowsCommand.native, os.getenv = realNative, realGetenv

os.execute, io.open, os.rename = realExecute, realOpen, realRename
bundle.containers, bundle.readRange, bundle.parseManifest = realContainers, realReadRange, realParseManifest
print("PASS: extracting installer packages closes the installer on success and failure")

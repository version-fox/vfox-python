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

-- Detect on macOS: a python.org framework linked from /usr/local/bin must
-- produce one -pythonorg result, and Intel Homebrew Pythons are -brew rather
-- than -local. A plain /usr/local install stays -local.
local test = require("vfox.test")

local plugin = test.load({
    os = "darwin",
    arch = "amd64",
    env = {
        HOME = "/Users/test",
        PATH = "/usr/local/bin:/usr/bin",
        XDG_DATA_HOME = false,
    },
})

local detect = require("detect_python")

local function hex(value)
    return (value:gsub(".", function(char)
        return string.format("%02x", string.byte(char))
    end))
end

local function output(version, prefix, executable)
    return {
        "VERSION=" .. version,
        "IMPLEMENTATION=CPython",
        "ABIFLAGS=",
        "PREFIX_HEX=" .. hex(prefix),
        "BASE_PREFIX_HEX=" .. hex(prefix),
        "EXECUTABLE_HEX=" .. hex(executable),
    }
end

local files, outputs, listings = {}, {}, {}

local function install(executable, version, prefix)
    files[executable] = true
    outputs[executable] = output(version, prefix, prefix .. "/bin/python3")
    return executable
end

io.open = function(path, mode)
    if mode == "r" and files[path] then
        return {
            close = function()
                return true
            end,
        }
    end
    return nil
end

local function handle(lines)
    local index = 0
    return {
        read = function(_, format)
            assert(format == "*l", format)
            index = index + 1
            return lines[index]
        end,
        close = function()
            return 0
        end,
    }
end

io.popen = function(command, mode)
    local directory = command:match("^ls %-1 '(.*)' 2>/dev/null$")
    if directory then
        return handle(listings[directory] or {})
    end
    if command == "uv python dir 2>/dev/null" then
        return handle({})
    end
    local executable = command:match("^'([^']*)' %-E %-s %-c ")
    if executable then
        return handle(outputs[executable] or {})
    end
    return handle({})
end

local function reset()
    files, outputs, listings = {}, {}, {}
end

-- The python.org framework is found through /usr/local/bin/python3 and in
-- /Library/Frameworks, but both see the same framework prefix.
reset()
local framework = "/Library/Frameworks/Python.framework/Versions/3.13"
install("/usr/local/bin/python3", "3.13.1", framework)
install(framework .. "/bin/python3", "3.13.1", framework)
listings["/Library/Frameworks/Python.framework/Versions"] = { "3.13" }

local found = detect.find_all()
assert(#found == 1, tostring(#found))
assert(found[1].version == "3.13.1-pythonorg", found[1].version)
assert(found[1].path == framework, found[1].path)
assert(found[1].note == "python.org installer", found[1].note)

-- Intel Homebrew installs under /usr/local/opt or /usr/local/Cellar, not /opt/homebrew.
local optPrefix = "/usr/local/opt/python@3.13/Frameworks/Python.framework/Versions/3.13"
local cellar = "/usr/local/Cellar/python@3.13/3.13.1"
for prefix, expected in pairs({
    [optPrefix] = optPrefix,
    [cellar .. "/Frameworks/Python.framework/Versions/3.13"] = cellar,
}) do
    reset()
    install("/usr/local/bin/python3", "3.13.1", prefix)
    found = detect.find_all()
    assert(#found == 1, tostring(#found))
    assert(found[1].version == "3.13.1-brew", found[1].version)
    assert(found[1].path == expected, found[1].path)
    assert(found[1].note == "Homebrew", found[1].note)
end

-- A plain interpreter installed under /usr/local keeps its existing source.
reset()
install("/usr/local/bin/python3", "3.13.1", "/usr/local")
found = detect.find_all()
assert(#found == 1, tostring(#found))
assert(found[1].version == "3.13.1-local", found[1].version)
assert(found[1].path == "/usr/local", found[1].path)
assert(found[1].note == "installed under /usr/local", found[1].note)

-- Only Homebrew's own directories under /usr/local count: another tool in
-- /usr/local/opt is -local, and a copy of a Homebrew tree elsewhere is not -brew.
for prefix, version in pairs({
    ["/usr/local/opt/mytool"] = "3.13.1-local",
    ["/opt/backup/usr/local/Cellar/python@3.13/3.13.1"] = "3.13.1-opt",
    ["/opt/backup/usr/local/opt/python@3.13"] = "3.13.1-opt",
}) do
    reset()
    install("/usr/local/bin/python3", "3.13.1", prefix)
    found = detect.find_all()
    assert(#found == 1, prefix .. ": " .. tostring(#found))
    assert(found[1].version == version, prefix .. ": " .. found[1].version)
end

-- MacPorts installs its Python as a framework too, but under /opt/local. It is -opt,
-- and stays listed next to a python.org install of the same version.
reset()
local macports = "/opt/local/Library/Frameworks/Python.framework/Versions/3.13"
install("/usr/local/bin/python3", "3.13.1", macports)
install(framework .. "/bin/python3", "3.13.1", framework)
listings["/Library/Frameworks/Python.framework/Versions"] = { "3.13" }
found = detect.find_all()
assert(#found == 2, tostring(#found))
local paths = {}
for _, item in ipairs(found) do
    paths[item.version] = item.path
end
assert(paths["3.13.1-pythonorg"] == framework, tostring(paths["3.13.1-pythonorg"]))
assert(paths["3.13.1-opt"] == macports, tostring(paths["3.13.1-opt"]))

-- Versioned formulae can be off PATH on both Intel and Apple Silicon.
for _, root in ipairs({ "/usr/local", "/opt/homebrew" }) do
    reset()
    listings[root .. "/opt"] = { "python@3.13" }
    local keg = root .. "/Cellar/python@3.13/3.13.18_1"
    local prefix = keg .. "/Frameworks/Python.framework/Versions/3.13"
    local opt = root .. "/opt/python@3.13"
    local exe = install(opt .. "/libexec/bin/python3", "3.13.18", opt .. "/Frameworks/Python.framework/Versions/3.13")
    table.insert(outputs[exe], "REAL_PREFIX_HEX=" .. hex(prefix))
    -- Versioned formulae can have only python3.13 in the framework's bin.
    files[prefix .. "/bin/python3.13"] = true
    files[keg .. "/libexec/bin/python3"] = true
    found = detect.find_all()
    assert(#found == 1 and found[1].version == "3.13.18-brew", root)
    assert(found[1].path == keg, found[1].path)
    local keys = plugin:EnvKeys({ path = found[1].path, main = found[1] })
    assert(#keys == 2, "python3 must be reachable outside the framework")
    assert(keys[1].value == keg .. "/bin")
    assert(keys[2].value == keg .. "/libexec/bin")
end

-- On Linux the Intel Homebrew directories are ordinary /usr/local paths.
RUNTIME.osType, OS_TYPE = "linux", "linux"
for _, prefix in ipairs({ "/usr/local/opt/python3.12", "/usr/local/Cellar/python3.12/3.12.4" }) do
    reset()
    install("/usr/local/bin/python3", "3.12.4", prefix)
    found = detect.find_all()
    assert(#found == 1, prefix .. ": " .. tostring(#found))
    assert(found[1].version == "3.12.4-local", prefix .. ": " .. found[1].version)
    assert(found[1].note == "installed under /usr/local", found[1].note)
end

print("PASS: macOS Detect dedupes the python.org framework and names Intel Homebrew as brew")

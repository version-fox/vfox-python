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

-- Detect on Linux: interpreters on PATH and in the directories uv, pyenv and
-- Conda use. A virtual environment, a Python vfox manages and a request it
-- cannot read must all stay out of the result.
local test = require("vfox.test")

local legacyHome = "/home/test/.version-fox"
local managed = legacyHome .. "/cache/python/v-3.15.3/python-3.15.3"
local uv = "/home/test/.local/share/uv/python"
local plugin = test.load({
    os = "linux",
    arch = "amd64",
    env = {
        HOME = "/home/test",
        PATH = "/usr/local/bin:/usr/bin:/opt/graalpy-24.2.0/bin:/opt/graalpy-community-24.2.0/bin:/opt/graalpy3.13-25.5.5/bin:/home/test/.vfox/sdks/python/v-3.12.9/bin:/home/test/project/.venv/bin:"
            .. managed
            .. "/bin",
        VFOX_HOME = false,
        XDG_DATA_HOME = false,
        -- GitHub Actions passes empty strings for unset values; the default
        -- roots under HOME must still be used.
        PYENV_ROOT = "",
        ASDF_DATA_DIR = "",
        MISE_DATA_DIR = "",
    },
})

local python_version = require("python_version")

local function hex(value)
    return (value:gsub(".", function(char)
        return string.format("%02x", string.byte(char))
    end))
end

local function output(version, prefix, base, executable, flags)
    return {
        "VERSION=" .. version,
        "IMPLEMENTATION=CPython",
        "ABIFLAGS=" .. (flags or ""),
        "PREFIX_HEX=" .. hex(prefix),
        "BASE_PREFIX_HEX=" .. hex(base or prefix),
        "EXECUTABLE_HEX=" .. hex(executable),
    }
end

local files = {}
local listings = {}

local function install(executable, version, prefix, base, resolved, flags)
    files[executable] = true
    return output(version, prefix, base, resolved or executable, flags)
end

local executable = managed .. "/bin/python3"
local outputs = {
    [executable] = install(executable, "3.15.3", managed),
    ["/usr/bin/python3"] = install("/usr/bin/python3", "3.12.3", "/usr", "/usr", "/usr/bin/python3.12"),
    ["/usr/bin/python"] = install("/usr/bin/python", "3.12.3", "/usr", "/usr", "/usr/bin/python3.12"),
    ["/usr/local/bin/python3"] = install(
        "/usr/local/bin/python3",
        "3.12.3",
        "/usr/local",
        "/usr/local",
        "/usr/local/bin/python3.12"
    ),
    [uv .. "/cpython-3.13.1-linux-x86_64-gnu/bin/python3"] = install(
        uv .. "/cpython-3.13.1-linux-x86_64-gnu/bin/python3",
        "3.13.1",
        uv .. "/cpython-3.13.1-linux-x86_64-gnu"
    ),
    [uv .. "/cpython-3.14.0a4-linux-x86_64-gnu/bin/python3"] = install(
        uv .. "/cpython-3.14.0a4-linux-x86_64-gnu/bin/python3",
        "3.14.0a4",
        uv .. "/cpython-3.14.0a4-linux-x86_64-gnu",
        nil,
        nil,
        "t"
    ),
    ["/home/test/.pyenv/versions/3.11.9/bin/python3"] = install(
        "/home/test/.pyenv/versions/3.11.9/bin/python3",
        "3.11.9",
        "/home/test/.pyenv/versions/3.11.9"
    ),
    ["/opt/conda/bin/python3"] = install("/opt/conda/bin/python3", "3.10.14", "/opt/conda"),
    ["/opt/graalpy-24.2.0/bin/python3"] = {
        "VERSION=3.11.7",
        "IMPLEMENTATION=GraalVM",
        "GRAALPY_VERSION=24.2.0",
        "GRAALPY_EDITION=oracle",
        "ABIFLAGS=",
        "PREFIX_HEX=" .. hex("/opt/graalpy-24.2.0"),
        "BASE_PREFIX_HEX=" .. hex("/opt/graalpy-24.2.0"),
        "EXECUTABLE_HEX=" .. hex("/opt/graalpy-24.2.0/bin/python3"),
    },
    ["/opt/graalpy-community-24.2.0/bin/python3"] = {
        "VERSION=3.11.7",
        "IMPLEMENTATION=GraalVM",
        "GRAALPY_VERSION=24.2.0",
        "GRAALPY_EDITION=community",
        "ABIFLAGS=",
        "PREFIX_HEX=" .. hex("/opt/graalpy-community-24.2.0"),
        "BASE_PREFIX_HEX=" .. hex("/opt/graalpy-community-24.2.0"),
        "EXECUTABLE_HEX=" .. hex("/opt/graalpy-community-24.2.0/bin/python3"),
    },
    ["/opt/graalpy3.13-25.5.5/bin/python3"] = {
        "VERSION=3.13.7",
        "IMPLEMENTATION=GraalVM",
        "GRAALPY_VERSION=25.5.5",
        "GRAALPY_EDITION=oracle",
        "ABIFLAGS=",
        "PREFIX_HEX=" .. hex("/opt/graalpy3.13-25.5.5"),
        "BASE_PREFIX_HEX=" .. hex("/opt/graalpy3.13-25.5.5"),
        "EXECUTABLE_HEX=" .. hex("/opt/graalpy3.13-25.5.5/bin/python3"),
    },
    ["/home/test/.vfox/sdks/python/v-3.12.9/bin/python3"] = install(
        "/home/test/.vfox/sdks/python/v-3.12.9/bin/python3",
        "3.12.9",
        "/home/test/.vfox/sdks/python/v-3.12.9"
    ),
    ["/home/test/project/.venv/bin/python3"] = install(
        "/home/test/project/.venv/bin/python3",
        "3.12.3",
        "/home/test/project/.venv",
        "/usr",
        "/usr/bin/python3.12"
    ),
}

files["/opt/graalpy-24.2.0/bin/python3"] = true
files["/opt/graalpy-community-24.2.0/bin/python3"] = true
files["/opt/graalpy3.13-25.5.5/bin/python3"] = true

-- The minor link sorts before the patch. Both executables report the same
-- version, but only the patch directory survives a later uv upgrade unchanged.
local minor = uv .. "/cpython-3.13-linux-x86_64-gnu"
local patch = uv .. "/cpython-3.13.1-linux-x86_64-gnu"
local alias = minor .. "/bin/python3"
outputs[alias] = install(alias, "3.13.1", minor, minor, patch .. "/bin/python3.13")
table.insert(outputs[alias], "REAL_PREFIX_HEX=" .. hex(patch))
listings[uv] = {
    "cpython-3.13-linux-x86_64-gnu",
    "cpython-3.13.1-linux-x86_64-gnu",
    "cpython-3.14.0a4-linux-x86_64-gnu",
    "pypy3.10-7.3.15-linux-x86_64-gnu",
}
-- Resolving a link must not make a vfox installation eligible again.
local loop = uv .. "/cpython-3.15-linux-x86_64-gnu"
local bridge = loop .. "/bin/python3"
outputs[bridge] = install(bridge, "3.15.3", loop, loop, managed .. "/bin/python3")
table.insert(outputs[bridge], "REAL_PREFIX_HEX=" .. hex(managed))
table.insert(listings[uv], "cpython-3.15-linux-x86_64-gnu")
local pypy = uv .. "/pypy3.10-7.3.15-linux-x86_64-gnu/bin/python3"
files[pypy] = true
outputs[pypy] = output("3.10.14", uv .. "/pypy3.10-7.3.15-linux-x86_64-gnu", nil, pypy)
outputs[pypy][2] = "IMPLEMENTATION=PyPy"
listings["/home/test/.pyenv/versions"] = { "3.11.9" }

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

local uvProbe
io.popen = function(command, mode)
    local directory = command:match("^ls %-1 '(.*)' 2>/dev/null$")
    if directory then
        return handle(listings[directory] or {})
    end
    if command == "uv python dir 2>/dev/null" then
        return handle({ uv })
    end
    local executable = command:match("^'([^']*)' %-E %-s %-c ")
    if executable then
        if executable == alias then
            uvProbe = command:gsub("'\\''", "'")
        end
        return handle(outputs[executable] or {})
    end
    return handle({})
end

local pluginDirectory = RUNTIME.pluginDirPath
RUNTIME.pluginDirPath = legacyHome .. "/plugin/python"
for _, item in ipairs(plugin:Detect({})) do
    assert(item.path ~= managed, "Detect offered a managed interpreter from the plugin layout")
end
-- Exercise fallback independently of the location in which the suite is cloned.
RUNTIME.pluginDirPath = "/tmp/vfox-detect-fixture"
files[legacyHome .. "/."] = true
for _, item in ipairs(plugin:Detect({})) do
    assert(item.path ~= managed, "Detect offered a managed interpreter from the legacy home fallback")
end

local found = plugin:Detect({})
RUNTIME.pluginDirPath = pluginDirectory
assert(#found == 9, tostring(#found))
local by_version = {}
for _, item in ipairs(found) do
    by_version[item.version] = item
end

assert(by_version["3.12.3-system"].path == "/usr", by_version["3.12.3-system"].path)
assert(by_version["3.12.3-system"].note == "system package manager")
assert(by_version["3.12.3-local"].path == "/usr/local", by_version["3.12.3-local"].path)
-- Check the probe as well as the mocked response. The emit must be at
-- top level, not inside the former Homebrew-only condition.
assert(uvProbe and uvProbe:find([[\nemit('REAL_PREFIX', os.path.realpath(sys.prefix))]], 1, true), "uv probe")
assert(by_version["3.13.1-uv"].path == patch, by_version["3.13.1-uv"].path)
assert(by_version["3.14.0a4t-uv"].path == uv .. "/cpython-3.14.0a4-linux-x86_64-gnu")
assert(by_version["3.11.9-pyenv"].path == "/home/test/.pyenv/versions/3.11.9")
assert(by_version["3.10.14-conda"].path == "/opt/conda")
assert(by_version["graalpy-24.2.0-opt"].path == "/opt/graalpy-24.2.0")
assert(by_version["graalpy-community-24.2.0-opt"].path == "/opt/graalpy-community-24.2.0")
assert(by_version["graalpy3.13-25.5.5-opt"].path == "/opt/graalpy3.13-25.5.5")
local graal25Index, graal24Index
for index, item in ipairs(found) do
    if item.version == "graalpy3.13-25.5.5-opt" then
        graal25Index = index
    elseif item.version == "graalpy-24.2.0-opt" then
        graal24Index = index
    end
end
local foundNames = {}
for _, item in ipairs(found) do
    foundNames[#foundNames + 1] = item.version
end
assert(
    graal25Index and graal24Index and graal25Index < graal24Index,
    "GraalPy 25.5.5 must sort before 24.2.0, indexes 25="
        .. tostring(graal25Index)
        .. " 24="
        .. tostring(graal24Index)
        .. " order="
        .. table.concat(foundNames, " ")
)

-- The vfox-managed interpreter on PATH and the project virtual environment
-- must not be adopted. The vfox path would have been named 3.12.9-system and
-- the venv 3.12.3-system; the system Python's path proves neither replaced it.
assert(by_version["3.12.9-system"] == nil)
assert(by_version["3.12.3-system"].path == "/usr")

assert(python_version.parse_request("cpython-3.12.8+freethreaded-linux-x86_64-gnu") == "3.12.8t")
assert(python_version.parse_request("3.12.3/envs/example") == nil)
assert(python_version.parse_request("pypy3.10-7.3.15") == nil)
assert(python_version.parse_request("system") == "system")
assert(python_version.find_installed({ ["3.12.8"] = true, ["3.12.8-system"] = true }, "3.12") == "3.12.8")
assert(python_version.find_installed({ ["3.12.8-system"] = true }, "3.12.8") == "3.12.8-system")
assert(
    python_version.find_installed({ ["3.11.9-system"] = true, ["3.12.3-system"] = true }, "system") == "3.12.3-system"
)

-- Keep all root-selection guards sensitive to regressions, including the
-- default root's cache (not only its sdks directory).
local originalGetenv = os.getenv
local overrides = {}
os.getenv = function(name)
    if overrides[name] ~= nil then
        return overrides[name]
    end
    return originalGetenv(name)
end
RUNTIME.pluginDirPath = "/tmp/vfox-detect-fixture"
local modernHome = "/home/test/.vfox"
local modernManaged = modernHome .. "/cache/python/v-3.15.4/python-3.15.4"
local customHome = "/opt/custom-vfox"
local customManaged = customHome .. "/cache/python/v-3.15.5/python-3.15.5"
local relativeManaged = ".version-fox/cache/python/v-3.15.6/python-3.15.6"
for _, pair in ipairs({
    { modernManaged, "3.15.4" },
    { customManaged, "3.15.5" },
    { relativeManaged, "3.15.6" },
}) do
    local candidate = pair[1] .. "/bin/python3"
    outputs[candidate] = install(candidate, pair[2], pair[1])
end
local testPath = table.concat({
    "/usr/bin",
    managed .. "/bin",
    modernManaged .. "/bin",
    customManaged .. "/bin",
    relativeManaged .. "/bin",
}, ":")
overrides.PATH = testPath
local function offered()
    local result = {}
    for _, item in ipairs(plugin:Detect({})) do
        result[item.path] = true
    end
    assert(result["/usr"], "A real system Python must remain detectable")
    return result
end
files[legacyHome .. "/."] = true
files[modernHome .. "/."] = true
local both = offered()
assert(not both[loop], "A uv alias to the vfox cache must be filtered")
assert(not both[managed], "The legacy root takes precedence when both homes exist")
assert(not both[modernManaged], "The modern root cache must always be filtered")
assert(both[customManaged], "An unconfigured custom directory is not vfox-managed")
overrides.VFOX_HOME = customHome
local configured = offered()
assert(not configured[customManaged], "VFOX_HOME must select the configured managed root")
overrides.VFOX_HOME = false
files[legacyHome .. "/."] = nil
local modern = offered()
assert(not modern[modernManaged], "The modern home fallback must filter its cache")
-- A custom uv root under /opt gets the opt suffix, but the minor link moves just the same.
local custom = "/opt/pythons"
local floating = custom .. "/cpython-3.10-linux-x86_64-gnu"
local fixed = custom .. "/cpython-3.10.16-linux-x86_64-gnu"
local python = floating .. "/bin/python3"
overrides.UV_PYTHON_INSTALL_DIR = custom
listings[custom] = { "cpython-3.10-linux-x86_64-gnu" }
outputs[python] = install(python, "3.10.16", floating, floating, fixed .. "/bin/python3.10")
table.insert(outputs[python], "REAL_PREFIX_HEX=" .. hex(fixed))
local underOpt = offered()
assert(underOpt[fixed] and not underOpt[floating], "pin the patch under UV_PYTHON_INSTALL_DIR")

-- With uv python install --default the commands on PATH are outside uv's install root.
-- Only the reported prefix identifies their source, even without a directory listing.
local team = "/home/test/team-pythons"
local bin = "/home/test/.local/bin"
local minorPrefix = team .. "/cpython-3.12-linux-x86_64-gnu"
local patchPrefix = team .. "/cpython-3.12.9-linux-x86_64-gnu"
local default = bin .. "/python3"
outputs[default] = install(default, "3.12.9", minorPrefix, minorPrefix, patchPrefix .. "/bin/python3.12")
table.insert(outputs[default], "REAL_PREFIX_HEX=" .. hex(patchPrefix))
local neighbor = team .. "-old"
outputs[bin .. "/python"] = install(bin .. "/python", "3.11.4", neighbor)
overrides.UV_PYTHON_INSTALL_DIR = team
overrides.PATH = bin
local fromPath = {}
for _, item in ipairs(plugin:Detect({})) do
    fromPath[item.version] = item.path
end
assert(fromPath["3.12.9-uv"] == patchPrefix, "pin a uv Python found on PATH")
assert(not fromPath["3.12.9-system"], "do not offer the minor link again as a system Python")
assert(fromPath["3.11.4-system"] == neighbor, "a sibling is outside the uv root")
overrides.PATH = testPath
overrides.UV_PYTHON_INSTALL_DIR = nil

overrides.HOME = ""
overrides.USERPROFILE = ""
files[".version-fox/."] = true
local noHome = offered()
assert(noHome[relativeManaged], "An empty HOME must not select a relative legacy root")
os.getenv = originalGetenv
RUNTIME.pluginDirPath = pluginDirectory

-- A versioned Homebrew formula has no unversioned commands in its bin.
local brew = "/home/linuxbrew/.linuxbrew"
local keg = brew .. "/Cellar/python@3.13/3.13.18_1"
local shim = brew .. "/opt/python@3.13/libexec/bin/python3"
listings[brew .. "/opt"] = { "python@3.13", "python@3.13-tools", "python@3.9", "python" }
outputs[shim] = install(shim, "3.13.18", keg, keg, keg .. "/bin/python3.13")
local other = brew .. "/opt/python@3.13-tools/libexec/bin/python3"
outputs[other] = install(other, "3.8.1", brew .. "/Cellar/unrelated")
-- A pyenv link to the same keg must keep its own prefix and source.
local pyenv = "/home/test/.pyenv/versions/3.13.18"
local pyenvPython = pyenv .. "/bin/python3"
table.insert(listings["/home/test/.pyenv/versions"], "3.13.18")
outputs[pyenvPython] = install(pyenvPython, "3.13.18", pyenv, pyenv, keg .. "/bin/python3.13")
table.insert(outputs[pyenvPython], "REAL_PREFIX_HEX=" .. hex(keg))
local linked = {}
for _, item in ipairs(plugin:Detect({})) do
    linked[item.version] = item.path
end
assert(linked["3.13.18-pyenv"] == pyenv, "keep a pyenv prefix that resolves to a keg")
assert(linked["3.13.18-brew"] == keg, "link the installed keg, not the floating opt symlink")
assert(not linked["3.8.1-brew"], "an unrelated formula must not be probed")

files[keg .. "/bin"] = true
files[keg .. "/libexec/bin/python3"] = true
local keys = plugin:EnvKeys({ path = keg, main = { version = "3.13.18-brew", path = keg } })
assert(#keys == 2, "expose both python3.13 and python3")
assert(keys[1].value == keg .. "/bin")
assert(keys[2].value == keg .. "/libexec/bin")
local global = plugin:EnvKeys({ path = "/next", main = { version = "3.13.18", path = keg } })
assert(global[2].value == "/next/libexec/bin")
local ordinary = plugin:EnvKeys({ path = "/usr", main = { version = "3.12.3-system" } })
assert(#ordinary == 1 and ordinary[1].value == "/usr/bin")

print("PASS: Linux Detect sources, names, vfox and venv filtering")

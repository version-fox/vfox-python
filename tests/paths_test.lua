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

local test = require("vfox.test")
local plugin = test.load({ os = "linux", arch = "amd64" })

local root = "/opt/python"
local function call(os_type, version, existing)
    RUNTIME.osType = os_type
    local real_open = io.open
    io.open = function(path, mode)
        if existing[path] then
            return { close = function() end }
        end
        return real_open(path, mode)
    end
    local ok, result = pcall(function()
        return plugin:Paths({ path = root, version = version })
    end)
    io.open = real_open
    if not ok then
        error(result)
    end
    return result
end

local linux = call("linux", "3.13.7", {
    [root .. "/bin"] = true,
    [root .. "/include/python3.13/Python.h"] = true,
    [root .. "/lib/libpython3.13.so.1.0"] = true,
})
assert(linux ~= nil and linux.paths.include == root .. "/include/python3.13" and linux.paths.lib == root .. "/lib")

local mac = call("darwin", "3.13.7", {
    [root .. "/bin"] = true,
    [root .. "/include/python3.13/Python.h"] = true,
    [root .. "/lib/libpython3.13.dylib"] = true,
})
assert(mac ~= nil and mac.paths.lib == root .. "/lib")

local include_only = call("linux", "3.13.7", {
    [root .. "/bin"] = true,
    [root .. "/include/python3.13/Python.h"] = true,
})
assert(include_only ~= nil and include_only.paths.include ~= nil and include_only.paths.lib == nil)

local windows = call("windows", "3.13.7", {
    [root .. "\\python.exe"] = true,
    [root .. "/include/Python.h"] = true,
    [root .. "/libs/python313.lib"] = true,
})
assert(windows ~= nil and windows.paths.include == root .. "/include" and windows.paths.lib == root .. "/libs")

assert(call("linux", "3.13.7", { [root .. "/bin"] = true }) == nil)
assert(call("windows", "3.13.7", { [root .. "\\python.exe"] = true }) == nil)

print("PASS: Paths reports existing Python include and library directories")

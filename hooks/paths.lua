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

require("util")

local function exists(path)
    local file = io.open(path, "r")
    if not file then
        return false
    end
    file:close()
    return true
end

--- Report the Python header and link-library directories for `vfox include-path python`
--- and `vfox lib-path python`. Only directories that exist are returned.
--- @param ctx { path: string, version: string }
function PLUGIN:Paths(ctx)
    local version = ctx.version or ""
    local major, minor = version:match("^(%d+)%.(%d+)")
    local prefix = resolvePythonInstallPath(ctx.path, version)
    local paths = {}

    if RUNTIME.osType == "windows" then
        local include = prefix .. "/include"
        if exists(include .. "/Python.h") then
            paths.include = include
        end
        if major and minor then
            local lib = prefix .. "/libs"
            local base = "python" .. major .. minor
            if exists(lib .. "/" .. base .. ".lib") or exists(lib .. "/" .. base .. "t.lib") then
                paths.lib = lib
            end
        end
    else
        if major and minor then
            local include = prefix .. "/include/python" .. major .. "." .. minor
            if exists(include .. "/Python.h") then
                paths.include = include
            end
            local lib = prefix .. "/lib"
            local base = lib .. "/libpython" .. major .. "." .. minor
            if
                exists(base .. ".so")
                or exists(base .. ".so.1.0")
                or exists(base .. ".dylib")
                or exists(base .. ".a")
            then
                paths.lib = lib
            end
        end
    end

    if next(paths) == nil then
        return nil
    end
    return { paths = paths }
end

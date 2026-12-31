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

local python_version = require("python_version")

-- Windows PowerShell writes UTF-16 by default when redirecting output.
-- Only ASCII characters can form version names. Keep non-ASCII code units
-- distinct from ASCII so their low bytes cannot turn into digits or newlines.
local function decode_version_file(content)
    local bom = content:sub(1, 2)
    if bom ~= "\255\254" and bom ~= "\254\255" then
        return (content:gsub("^\239\187\191", ""))
    end
    if #content % 2 ~= 0 then
        return ""
    end
    local little_endian = bom == "\255\254"
    local decoded = content:sub(3):gsub("(.)(.)", function(first, second)
        local low = little_endian and first or second
        local high = little_endian and second or first
        return high == "\000" and low:byte() < 128 and low or "?"
    end)
    return decoded
end

--- Reads the first request in a .python-version file. pyenv, uv and asdf all
--- write one version per line; blank lines and comments are skipped.
local function read_request(filepath)
    local file = io.open(filepath, "rb")
    if not file then
        return nil
    end
    local content = file:read("*a") or ""
    file:close()
    for line in decode_version_file(content):gmatch("[^\n]+") do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            return line
        end
    end
    return nil
end

--- Selects the installed Python a .python-version file names, so a project
--- managed with pyenv or uv opens on the same version in vfox:
---
---   3.12            -> the newest installed 3.12.x
---   cpython-3.12.8  -> 3.12.8, or its linked 3.12.8-system
---   system          -> the newest regular linked system Python
---
--- A version that is not installed selects nothing; vfox leaves the current
--- version in place rather than installing one behind the user's back.
function PLUGIN:ParseLegacyFile(ctx)
    local request = python_version.parse_request(read_request(ctx.filepath))
    if request == nil and ctx.strategy ~= "latest_installed" then
        return {}
    end

    local installed = {}
    local names = {}
    for _, name in ipairs(ctx.getInstalledVersions()) do
        installed[name] = true
        names[#names + 1] = name
    end

    local name = python_version.find_installed(installed, request)
    if name == nil and ctx.strategy == "latest_installed" then
        name = python_version.newest_installed(names)
    end
    if name == nil then
        return {}
    end
    return { version = name }
end

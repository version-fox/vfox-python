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
function PLUGIN:EnvKeys(ctx)
    local mainPath = ctx.path
    local version = (ctx.main and ctx.main.version)
        or (ctx.sdkInfo and ctx.sdkInfo["python"] and ctx.sdkInfo["python"].version)
        or ""

    if RUNTIME.osType == "windows" then
        local prefix = resolvePythonInstallPath(mainPath, version)
        -- CPython keeps python.exe in the prefix, GraalPy keeps it under bin. A copy made
        -- with `vfox install --as` can have any name, and for `vfox use -g` the path is a
        -- link that vfox creates only after this hook, so neither the name nor the files
        -- tell which one this is. Both directories are returned.
        return {
            {
                key = "PATH",
                value = prefix,
            },
            {
                key = "PATH",
                value = prefix .. "\\bin",
            },
            {
                key = "PATH",
                value = prefix .. "\\Scripts",
            },
        }
    else
        local prefix = resolvePythonInstallPath(mainPath, version)
        return {
            {
                key = "PATH",
                value = prefix .. "/bin",
            },
        }
    end
end

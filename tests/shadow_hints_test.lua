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

-- After `vfox use`, vfox names the executable that shadows vfox's python and
-- adds every PLUGIN.shadowHints entry whose match is part of its path (any
-- case). pyenv shims and a Conda base environment are the two managers that
-- usually put another python first; the hints must say how to hand it back.
local test = require("vfox.test")

test.load({
    os = "linux",
    arch = "amd64",
})

assert(type(PLUGIN.shadowHints) == "table", "metadata must declare shadowHints")

local hints = {}
for _, hint in ipairs(PLUGIN.shadowHints) do
    assert(type(hint.match) == "string" and hint.match ~= "", "shadow hint without a match")
    assert(type(hint.message) == "string" and hint.message ~= "", "shadow hint without a message")
    assert(hints[hint.match] == nil, "duplicate shadow hint for " .. hint.match)
    hints[hint.match] = hint.message
end

for _, match in ipairs({ ".pyenv", "conda", "miniforge", "mambaforge" }) do
    assert(hints[match], "missing shadow hint for " .. match)
end

-- The message has to name the command that actually hands python back. A
-- pyenv shim still shadows vfox after `pyenv shell system`; ordering pyenv
-- before `vfox activate` (or removing it) is what works. Conda returns python
-- with `conda deactivate` or by turning off base auto-activation.
local pyenv = hints[".pyenv"]
assert(pyenv:find("`pyenv init`", 1, true), "pyenv hint must name pyenv init")
assert(pyenv:find("`vfox activate`", 1, true), "pyenv hint must place vfox activate after pyenv")
assert(not pyenv:find("pyenv shell system", 1, true), "pyenv shell system still shadows vfox")
for _, match in ipairs({ "conda", "miniforge", "mambaforge" }) do
    local message = hints[match]
    assert(message:find("`conda deactivate`", 1, true), match .. " hint must name conda deactivate")
    assert(
        message:find("`conda config --set auto_activate_base false`", 1, true),
        match .. " hint must name auto_activate_base"
    )
end

-- Matching mirrors vfox: every entry whose match is a case-insensitive substring
-- of the shadowing executable's path is shown, so each path must get the hints
-- for its own manager and nothing else.
local function matched(path)
    local lower = path:lower()
    local found = {}
    for _, hint in ipairs(PLUGIN.shadowHints) do
        if lower:find(hint.match:lower(), 1, true) then
            found[#found + 1] = hint.match
        end
    end
    return table.concat(found, ",")
end

local cases = {
    { "/home/u/.pyenv/shims/python", ".pyenv" },
    { "/Users/u/.pyenv/shims/python3", ".pyenv" },
    { "C:\\Users\\u\\.pyenv\\pyenv-win\\shims\\python.bat", ".pyenv" },
    { "/home/u/miniconda3/bin/python", "conda" },
    { "/opt/anaconda3/bin/python3", "conda" },
    { "C:\\Users\\u\\anaconda3\\python.exe", "conda" },
    { "/home/u/miniforge3/bin/python", "miniforge" },
    { "C:\\Users\\u\\mambaforge\\python.exe", "mambaforge" },
    { "/usr/bin/python3", "" },
    { "/usr/local/bin/python3", "" },
}
for _, case in ipairs(cases) do
    local got = matched(case[1])
    assert(got == case[2], case[1] .. ": matched " .. got .. ", want " .. case[2])
end

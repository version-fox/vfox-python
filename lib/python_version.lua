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

--- Version parsing and matching shared by the Detect and ParseLegacyFile
--- hooks. vfox installs Python under bare version names such as 3.12.8 and
--- 3.14.0a4t; versions adopted from the machine carry a source suffix, such as
--- 3.12.8-system or 3.13.1-uv.
local python_version = {}

local function trim(value)
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Splits a version or name into its numbers, so 3.12.8, 3.12.8-system and
--- 3.12.8+freethreaded all compare as the release 3.12.8.
local function numbers(value)
    local result = {}
    for part in value:gmatch("%d+") do
        result[#result + 1] = tonumber(part)
    end
    return result
end

--- Compares two versions by their numbers, missing ones as 0. Like vfox, the
--- newest wins; a source suffix does not change the comparison.
function python_version.compare(left, right)
    local x, y = numbers(left), numbers(right)
    for i = 1, math.max(#x, #y) do
        local a, b = x[i] or 0, y[i] or 0
        if a ~= b then
            return a > b and 1 or -1
        end
    end
    return 0
end

--- Returns the newest name in a list, or nil for an empty list. Names of the
--- same version are ordered by name, so a bare version comes before a suffixed
--- one, and the result does not depend on the order of the list.
function python_version.newest(names)
    local best
    for _, name in ipairs(names) do
        local order = best and python_version.compare(name, best) or 1
        if not best or order > 0 or order == 0 and name < best then
            best = name
        end
    end
    return best
end

--- Turns what pyenv or uv writes into a .python-version file into a version
--- the plugin can select, or nil for an entry it does not handle:
---
---   3.12.8                                  -> 3.12.8
---   3.12                                    -> 3.12
---   cpython-3.12.8                          -> 3.12.8
---   cpython-3.12.8+freethreaded-linux-x86_64 -> 3.12.8t
---   system                                  -> system
---   pypy3.10-7.3.15                         -> nil
---   3.12.3/envs/example                     -> nil
---
--- A path is not a request: `vfox use` takes names, not directories.
function python_version.parse_request(text)
    if type(text) ~= "string" then
        return nil
    end
    local value = trim(text)
    if value == "" then
        return nil
    end
    if value == "system" then
        return "system"
    end
    if value:sub(1, 1) == "/" or value:sub(1, 1) == "~" or value:match("^%a:[/\\]") or value:find("[/\\]") then
        return nil
    end

    -- GraalPy version names already carry their implementation and release,
    -- such as graalpy-24.2.0 or graalpy3.13-community-25.5.5.
    if value:match("^graalpy[%w%.]*%-") or value:match("^graalpython%-") then
        return value
    end

    local implementation = value:match("^([A-Za-z][A-Za-z0-9]*)%-")
    if implementation then
        implementation = implementation:lower()
        if implementation == "python" or implementation == "cpython" then
            value = value:gsub("^[A-Za-z][A-Za-z0-9]*-", "", 1)
        else
            return nil
        end
    end

    if value:find("freethreaded", 1, true) then
        local release = value:match("^(%d+%.%d+[%w%.]*)")
        if not release then
            return nil
        end
        if release:sub(-1) ~= "t" then
            release = release .. "t"
        end
        return release
    end

    value = value:gsub("%-linux%-.*$", "")
    value = value:gsub("%-darwin%-.*$", "")
    value = value:gsub("%-macos%-.*$", "")
    value = value:gsub("%-windows%-.*$", "")

    if not value:match("^%d") then
        return nil
    end
    return value
end

--- Finds the installed name a request selects. A release line such as "3.13" is
--- resolved as find_release resolves it for vfox use, so it never selects a
--- free-threaded or pre-release name, and an installed "2.7" loses to "2.7.18".
--- For any other request the exact name wins, and otherwise it is matched as a prefix, so an exact version such as "3.12.8" still selects a
--- linked "3.12.8-system". A request of "system" takes the newest regular
--- CPython install with a -system suffix. When two names share a version, a bare install comes before a
--- source-suffixed one. Otherwise the name that sorts first wins, so the result
--- does not depend on the order the names are listed.
function python_version.find_installed(installed, request)
    if type(request) ~= "string" or request == "" then
        return nil
    end

    if request == "system" then
        local systems = {}
        for name in pairs(installed) do
            if name:sub(-7) == "-system" and python_version.is_plain(name) then
                systems[#systems + 1] = name
            end
        end
        return python_version.newest(systems)
    end

    if python_version.is_partial(request) then
        return python_version.find_release(installed, request)
    end

    if installed[request] then
        return request
    end

    local best, best_rank
    for name in pairs(installed) do
        if name:sub(1, #request) == request then
            local boundary = name:sub(#request + 1, #request + 1)
            local rank
            if boundary == "" then
                rank = 4
            elseif boundary == "." or boundary == "+" then
                rank = 3
            elseif boundary == "-" then
                rank = 2
            end
            if rank then
                local order = best and python_version.compare(name, best) or 1
                local ahead = order > 0 or order == 0 and rank > best_rank
                local tied = order == 0 and rank == best_rank and name < best
                if not best or ahead or tied then
                    best, best_rank = name, rank
                end
            end
        end
    end
    return best
end

--- Builds the name Detect links a Python under: the version, then the source,
--- as in 3.12.8-system or 3.13.1-uv.
function python_version.name(version, source)
    if source and source ~= "" then
        return version .. "-" .. source
    end
    return version
end

--- Mirrors vfox's version-name check, so Detect never reports a name `vfox
--- link` would refuse.
function python_version.is_valid_name(name)
    return type(name) == "string" and name ~= "latest" and name:match("^[A-Za-z0-9][A-Za-z0-9._+%-]*$") ~= nil
end

--- Whether a request names a release line rather than one release: "3", "3.12"
--- or "3.13t". Such a request is resolved against the versions that exist. An
--- exact request, such as "3.12.2" or "3.14.0a4t", is used as it is.
function python_version.is_partial(request)
    if type(request) ~= "string" then
        return false
    end
    return request:match("^%d+$") ~= nil or request:match("^%d+%.%d+t?$") ~= nil
end

--- Splits a name into its release, whether the release is free-threaded, and
--- whether it is a pre-release. The source suffix (-system, -opt, -uv, ...) is
--- not part of the release, so it is removed first: "3.12.8-opt" is not
--- free-threaded, and "3.13.1t-uv" is. "3.13.18t" is free-threaded; "3.16.0a2"
--- is a pre-release, recognised by a letter right after a digit, and a pyenv
--- development snapshot ending in -dev (such as "3.16-dev" or "3.16t-dev",
--- with or without a source suffix) counts as a pre-release too.
local function releaseOf(name)
    local base = name:match("^[^-]+") or name
    local suffix = name:sub(#base + 1)
    local free = base:sub(-1) == "t"
    local release = free and base:sub(1, -2) or base
    local dev = suffix == "-dev" or suffix:sub(1, 5) == "-dev-"
    return release, free, dev or release:find("%d%a") ~= nil
end

--- Whether a name is a regular CPython install: it starts with its release
--- number, and it is neither free-threaded nor a pre-release. GraalPy has its
--- own release numbers, which cannot be compared with CPython's.
function python_version.is_plain(name)
    if type(name) ~= "string" or not name:match("^%d") then
        return false
    end
    local _, free, pre = releaseOf(name)
    return not free and not pre
end

--- Picks the install the latest_installed strategy falls back to: the newest
--- regular CPython install, or else the newest installed name of any kind, so a
--- machine that has only GraalPy still gets one.
function python_version.newest_installed(names)
    local plain = {}
    for _, name in ipairs(names) do
        if python_version.is_plain(name) then
            plain[#plain + 1] = name
        end
    end
    return python_version.newest(plain) or python_version.newest(names)
end

--- Whether a name is a bare version rather than one with a source suffix.
local function isBare(name)
    return not name:find("-", 1, true)
end

--- Whether `name` should replace `best` as the answer to a partial request: the
--- newer release wins, and for the same release a bare name beats a suffixed
--- one, so 3.12.16 is chosen over 3.12.16-system.
local function beats(name, best)
    if best == nil then
        return true
    end
    local order = python_version.compare(name, best)
    if order ~= 0 then
        return order > 0
    end
    if isBare(name) ~= isBare(best) then
        return isBare(name)
    end
    return name < best
end

--- Picks the name a request selects from a set of names (name -> true):
---
---   3.12 selects the newest stable 3.12.x, such as 3.12.16 over 3.12.9
---   3    selects the newest stable 3.x, never a free-threaded or pre-release name
---   3.13 never selects 3.13.18t; 3.13t selects only free-threaded names
---   3.16 selects nothing when only the pre-release 3.16.0a2 exists
---   3.1 selects nothing: the request must end at a dot, so 3.10 does not match
---
--- A listed bare release line, such as python.org's python-2.7.msi, is a
--- candidate for a partial request but loses to any X.Y.Z of the same line.
---
--- A non-partial exact name returns itself. A partial request that matches
--- nothing returns nil, and the caller keeps the request so the error names
--- what was asked for.
function python_version.find_release(names, request)
    if type(request) ~= "string" or request == "" then
        return nil
    end
    if not python_version.is_partial(request) then
        if names[request] then
            return request
        end
        return nil
    end

    local wantRelease, wantFree = releaseOf(request)
    local best
    for name in pairs(names) do
        local release, free, pre = releaseOf(name)
        local prefix = release:sub(1, #wantRelease) == wantRelease
        local boundary = release:sub(#wantRelease + 1, #wantRelease + 1)
        local sameLine = prefix and (boundary == "." or release == wantRelease)
        if sameLine and free == wantFree and not pre and beats(name, best) then
            best = name
        end
    end
    return best
end

--- Whether a name is a development snapshot from pyenv, such as 3.16-dev. A snapshot
--- has a dash; a release name never does.
local function isSnapshot(name)
    return string.find(name, "-", 1, true) ~= nil
end

--- The release numbers of a name, without its suffix: 3.16.0a2 gives 3.16.0 and
--- 3.13.18t gives 3.13.18, so a pre-release or a free-threaded build sorts with its
--- release.
local function numberPart(name)
    local release = releaseOf(name)
    return release:match("^[%d.]+") or release
end

--- Ranks names that have the same release numbers: a final build outranks its
--- free-threaded build, which outranks a pre-release, which outranks a
--- free-threaded pre-release.
local function sameNumberRank(name)
    local _, free, pre = releaseOf(name)
    if pre then
        return free and 0 or 1
    end
    return free and 2 or 3
end

--- Whether a name is a free-threaded build, such as 3.13.18t. A free-threaded build is
--- installed only when a request names it, so `latest` skips it.
function python_version.is_free_threaded(name)
    if type(name) ~= "string" then
        return false
    end
    local _, free = releaseOf(name)
    return free
end

--- Whether `a` is listed before `b` in a newest-first list of CPython names. The
--- release numbers decide, then sameNumberRank. A snapshot such as 3.16-dev comes
--- after every release. Names that still tie sort by name, so the order does not
--- depend on the order of the input.
function python_version.newer_first(a, b)
    local snapshotA, snapshotB = isSnapshot(a), isSnapshot(b)
    if snapshotA ~= snapshotB then
        return snapshotB
    end
    local order = python_version.compare(numberPart(a), numberPart(b))
    if order ~= 0 then
        return order > 0
    end
    local rankA, rankB = sameNumberRank(a), sameNumberRank(b)
    if rankA ~= rankB then
        return rankA > rankB
    end
    return a > b
end

--- Orders CPython entries ({ version = ... }) for Available. The order is
--- newer_first, except that a pre-release or free-threaded build whose final
--- release is not listed goes after every final release. A free-threaded build
--- or pre-release with a listed final release stays next to it, below the final
--- release. vfox takes the first entry of Available as `latest`, before
--- PreInstall runs, so the first entry must be a standard release whenever the
--- list has one. Snapshots stay after every release.
function python_version.order_available(entries)
    local finals = {}
    for _, entry in ipairs(entries) do
        local name = entry.version
        if python_version.is_plain(name) and not isSnapshot(name) then
            finals[numberPart(name)] = true
        end
    end
    local function deferred(name)
        if isSnapshot(name) then
            return true
        end
        if python_version.is_plain(name) then
            return false
        end
        return not finals[numberPart(name)]
    end
    table.sort(entries, function(left, right)
        local leftDeferred, rightDeferred = deferred(left.version), deferred(right.version)
        if leftDeferred ~= rightDeferred then
            return rightDeferred
        end
        return python_version.newer_first(left.version, right.version)
    end)
    return entries
end

return python_version

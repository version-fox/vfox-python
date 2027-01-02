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

local http = require("http")
local html = require("html")
local json = require("json")
local windowsCommand = require("windows_command")
local python_version = require("python_version")
local bundle = require("bundle")

-- get mirror
local PYTHON_URL = "https://www.python.org/ftp/python/"
local VFOX_PYTHON_MIRROR = os.getenv("VFOX_PYTHON_MIRROR")
if VFOX_PYTHON_MIRROR and VFOX_PYTHON_MIRROR ~= "" then
    if not VFOX_PYTHON_MIRROR:match("/$") then
        VFOX_PYTHON_MIRROR = VFOX_PYTHON_MIRROR .. "/"
    end
    PYTHON_URL = VFOX_PYTHON_MIRROR
    ---@diagnostic disable-next-line: undefined-field
    os.setenv("PYTHON_BUILD_MIRROR_URL_SKIP_CHECKSUM", 1)
    ---@diagnostic disable-next-line: undefined-field
    os.setenv("PYTHON_BUILD_MIRROR_URL", PYTHON_URL)
end

--- The pyenv release the version list and the source build use, and the python-build
--- definitions at its tag. The tree lists every file of the directory, so the list is
--- not cut short. Both are GitHub API requests and take GITHUB_TOKEN or GH_TOKEN.
local PYENV_LATEST_RELEASE_URL = "https://api.github.com/repos/pyenv/pyenv/releases/latest"
local PYENV_DEFINITIONS_URL =
    "https://api.github.com/repos/pyenv/pyenv/git/trees/%s:plugins/python-build/share/python-build"
--- The python-build-standalone release the uv-build listing reads. The file is on the
--- repository's latest-release branch and names the newest release and the URL its
--- assets are under. Neither it nor SHA256SUMS goes through the GitHub API.
local UV_BUILD_LATEST_RELEASE_URL =
    "https://raw.githubusercontent.com/astral-sh/python-build-standalone/latest-release/latest-release.json"
local UV_BUILD_GITHUB_RELEASE_PATTERN = "/releases/download/([^/]+)/([^/]+)$"
local URL_ENCODED_DOT = "%%2[eE]"

-- request headers
local REQUEST_HEADERS = {
    ["User-Agent"] = "vfox",
}

local UV_BUILD_ENV = "VFOX_PYTHON_USE_UV_BUILD"
local UV_BUILD_MIRROR_ENV = "VFOX_PYTHON_UV_BUILD_MIRROR"

local GRAALPY_RELEASES_URL = "https://api.github.com/repos/oracle/graalpython/releases?per_page=100"
local GRAALPY_MAX_PAGES = 20
local GRAALPY_WINDOWS_SUFFIX = "-windows-amd64.zip"

-- download source
local DOWNLOAD_SOURCE = {
    MSI = PYTHON_URL .. "%s/python-%s%s.msi",
    EXE = PYTHON_URL .. "%s/python-%s%s.exe",
    SOURCE = PYTHON_URL .. "%s/Python-%s.tar",
}

--- Splits a GraalPy version name into the release and the distribution:
---
---   graalpy-24.2.0                    -> release 24.2.0, Oracle GraalVM
---   graalpy-community-24.2.0          -> release 24.2.0, Community
---   graalpy3.13-25.5.5                -> release 25.5.5, Oracle GraalVM
---   graalpy3.13-community-25.5.5      -> release 25.5.5, Community
---
--- GraalPy 25.1 and later put the Python language version in the distribution
--- name (graalpy3.13-25.5.5); earlier releases omit it.
function parseGraalPyVersion(version)
    if type(version) ~= "string" then
        return nil
    end

    local pythonMinor, release = version:match("^graalpy(%d+%.%d+)%-community%-(.+)$")
    local community = pythonMinor ~= nil
    if not release then
        pythonMinor, release = version:match("^graalpy(%d+%.%d+)%-(.+)$")
    end
    if not release then
        release = version:match("^graalpy%-community%-(.+)$")
        community = release ~= nil
    end
    if not release then
        release = version:match("^graalpy%-(.+)$")
    end
    if not release then
        return nil
    end

    return {
        release = release,
        community = community,
        pythonMinor = pythonMinor,
    }
end

function isGraalPyVersion(version)
    return parseGraalPyVersion(version) ~= nil or (type(version) == "string" and version:match("^graalpython%-") ~= nil)
end

--- The note PreInstall returns. vfox passes it on to PostInstall unchanged, while
--- `vfox install --as` replaces the version there with the name of the copy.
function installNote(source, version)
    return source .. ": " .. version
end

--- The version PreInstall resolved, read from its note. An install whose note names
--- none has the version as its name.
function resolvedVersion(sdkInfo)
    return string.match(sdkInfo.note or "", ": (%S+)$") or sdkInfo.version
end

local function graalPyNote(version)
    local parsed = parseGraalPyVersion(version)
    if parsed and parsed.community then
        return "GraalPy Community"
    end
    return "GraalPy"
end

local function graalPyAssetPrefix(version, parsed)
    return version:sub(1, #version - #parsed.release - 1)
end

--- The official GraalPy archive for the running platform, or nil when Oracle
--- does not publish one. Each entry has the release-asset suffix and the
--- directory name inside the archive.
local function graalPyPlatform()
    local osType = string.lower((RUNTIME and RUNTIME.osType) or OS_TYPE or "")
    if osType == "macos" then
        osType = "darwin"
    end

    local arch = string.lower((RUNTIME and RUNTIME.archType) or "")
    if arch == "amd64" or arch == "x64" or arch == "x86_64" then
        arch = "x86_64"
    elseif arch == "arm64" or arch == "aarch64" then
        arch = "aarch64"
    elseif arch == "386" or arch == "i386" or arch == "x86" then
        arch = "x86"
    end

    if osType == "windows" and arch == "x86_64" then
        return { suffix = "-windows-amd64.zip", archiveSuffix = "-windows-amd64" }
    elseif osType == "linux" and arch == "x86_64" then
        return { suffix = "-linux-amd64.tar.gz", archiveSuffix = "-linux-amd64" }
    elseif osType == "linux" and arch == "aarch64" then
        return { suffix = "-linux-aarch64.tar.gz", archiveSuffix = "-linux-aarch64" }
    elseif osType == "darwin" and arch == "x86_64" then
        return { suffix = "-macos-amd64.tar.gz", archiveSuffix = "-macos-amd64" }
    elseif osType == "darwin" and arch == "aarch64" then
        return { suffix = "-macos-aarch64.tar.gz", archiveSuffix = "-macos-aarch64" }
    end
    return nil
end

local function graalPyArchiveName(version, parsed, platform)
    return graalPyAssetPrefix(version, parsed) .. "-" .. parsed.release .. platform.archiveSuffix
end

function checkIsReleaseVersion(version)
    local resp, err = http.head({
        url = DOWNLOAD_SOURCE.SOURCE:format(version, version) .. ".xz",
        headers = REQUEST_HEADERS,
    })
    if err == nil and resp.status_code == 200 then
        return true
    end

    local resp, err = http.head({
        url = DOWNLOAD_SOURCE.SOURCE:format(version, version) .. ".bz2",
        headers = REQUEST_HEADERS,
    })
    if err == nil and resp.status_code == 200 then
        return true
    end

    return false
end

function windowsInstall(ctx)
    local sdkInfo = ctx.sdkInfo["python"]
    local path = sdkInfo.path
    local version = sdkInfo.version
    local url = getReleaseForWindows(version)
    local filename = url:match("[^/\\]+$")
    if string.sub(filename, -3) == "msi" then
        windowsInstallMsi(path, url, version, filename)
    elseif string.sub(filename, -3) == "exe" then
        windowsInstallExe(path, url, version, filename)
    end
end

--- Creates python3.exe, python3.12.exe and their pythonw counterparts next to
--- python.exe, plus the venv launcher aliases when the install has them. The
--- python.org installers keep these aliases in a shared directory, so every
--- vfox install makes its own copies for `python3` to resolve after `vfox use`.
local function createPythonAliases(qInstallPath, version)
    -- Define paths for executables based on installation path
    local pythonExePath = qInstallPath .. "\\python.exe"
    local pythonwExePath = qInstallPath .. "\\pythonw.exe"
    local venvlauncherExePath = qInstallPath .. "\\Lib\\venv\\scripts\\nt\\python.exe"

    local pattern = "(%d+)%.(%d+)"
    local major, minor = string.match(version, pattern)
    local majorMinor = major .. minor
    local majorDotMinor = major .. "." .. minor

    -- Copy Python executables with versioned names
    -- python.exe
    local files = {
        qInstallPath .. "\\python" .. major .. ".exe",
        qInstallPath .. "\\python" .. majorMinor .. ".exe",
        qInstallPath .. "\\python" .. majorDotMinor .. ".exe",
    }
    for _, file in ipairs(files) do
        local command = windowsCommand.copy(pythonExePath, file)
        if os.execute(command) ~= 0 then
            error("Failed to create Python executable alias: " .. file)
        end
    end

    -- pythonw.exe
    local files = {
        qInstallPath .. "\\pythonw" .. major .. ".exe",
        qInstallPath .. "\\pythonw" .. majorMinor .. ".exe",
        qInstallPath .. "\\pythonw" .. majorDotMinor .. ".exe",
    }
    for _, file in ipairs(files) do
        local command = windowsCommand.copy(pythonwExePath, file)
        if os.execute(command) ~= 0 then
            error("Failed to create Python executable alias: " .. file)
        end
    end

    -- Check if venvlauncher exists
    local file = io.open(venvlauncherExePath, "r")
    if file then
        io.close(file)
        -- python.exe
        local files = {
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\python" .. major .. ".exe",
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\python" .. majorMinor .. ".exe",
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\python" .. majorDotMinor .. ".exe",
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\pythonw" .. major .. ".exe",
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\pythonw" .. majorMinor .. ".exe",
            qInstallPath .. "\\Lib\\venv\\scripts\\nt\\pythonw" .. majorDotMinor .. ".exe",
        }
        for _, file in ipairs(files) do
            local command = windowsCommand.copy(venvlauncherExePath, file)
            if os.execute(command) ~= 0 then
                error("Failed to create Python venv executable alias: " .. file)
            end
        end
    end
end

-- Stops the install, and deletes the download, unless the file is the installer python.org
-- publishes for this version. The file may come from a mirror, and vfox has no checksum for it.
local function verifyInstaller(installerPath, version, filename)
    print("Verifying installer...")
    local arch = filename:match("[.-](amd64)%.%a+$") or filename:match("[.-](arm64)%.%a+$") or "386"
    local command =
        windowsCommand.verifyInstaller(installerPath, version, arch, windowsCommand.unsignedInstallers[filename])
    local ok, exitCode = pcall(os.execute, command)
    if ok and exitCode == 0 then
        return
    end
    local message = "Installer rejected: "
        .. installerPath
        .. " could not be confirmed as the installer python.org publishes for Python "
        .. version
    local removed, removeErr = os.remove(installerPath)
    if not removed then
        message = message .. ". The file could not be deleted, do not run it: " .. tostring(removeErr)
    end
    error(message)
end

function windowsInstallMsi(path, url, version, filename)
    -- WARNNING:
    -- The msi installer for python 2.x must be downloaded to another directory
    -- it cannot be installed in the current directory.
    local qInstallFile = RUNTIME.pluginDirPath .. "\\" .. filename
    local qInstallPath = path

    -- download
    print("Downloading installer...")
    print("from:\t" .. url)
    print("to:\t" .. qInstallFile)
    local err = http.download_file({
        url = url,
        headers = REQUEST_HEADERS,
    }, qInstallFile)

    if err ~= nil then
        error("Downloading installer failed")
    end
    verifyInstaller(qInstallFile, version, filename)

    -- Install msi
    print("Installing python...")
    print("Installing MSI package: " .. filename)
    local command = windowsCommand.msi(qInstallFile, qInstallPath)
    local exitCode = os.execute(command)
    os.remove(qInstallFile)
    if exitCode ~= 0 then
        error("Install msi failed: " .. qInstallFile)
    end

    -- Install pip
    local ensurepipPath = qInstallPath .. "\\Lib\\ensurepip\\__init__.py"
    local file = io.open(ensurepipPath, "r")
    if file then
        io.close(file)
        print("Installing pip...")
        -- The output goes to files, so a failure prints pip's own error text.
        local command = windowsCommand.pythonLogged(
            qInstallPath .. "\\python.exe",
            { "-E", "-s", "-m", "ensurepip", "-U", "--default-pip" }
        )
        local exitCode = os.execute(command)
        if exitCode ~= 0 then
            error("Install pip failed. exit " .. exitCode)
        end
    end

    createPythonAliases(qInstallPath, version)
end

-- Runs a command that must succeed, or raises an error that names the step.
local function runWindowsCommand(command, step)
    if os.execute(command) ~= 0 then
        error("could not " .. step)
    end
end

-- Writes one attached container of the installer to a file, so expand.exe can unpack it.
local function writeCabinet(file, range, target)
    local data = bundle.readRange(file, range)
    local out = io.open(target, "wb")
    if out == nil then
        error("cannot write " .. target)
    end
    out:write(data)
    out:close()
end

-- Writes the MSI packages of a python.org EXE into <scratch>\packages, under the names the
-- bundle manifest gives them. Burn keeps the packages in an attached cabinet, and its manifest,
-- in the UX cabinet, names each one. expand.exe, which ships with Windows, unpacks both.
function extractBundlePackages(installerPath, scratchPath)
    local file = io.open(installerPath, "rb")
    if file == nil then
        error("cannot read the installer")
    end
    local ok, err = pcall(function()
        local ranges = bundle.containers(file)
        local uxPath = scratchPath .. "\\ux"
        local packagesPath = scratchPath .. "\\packages"
        runWindowsCommand(windowsCommand.makeDirectory(uxPath), "create " .. uxPath)
        runWindowsCommand(windowsCommand.makeDirectory(packagesPath), "create " .. packagesPath)

        writeCabinet(file, ranges[0], scratchPath .. "\\ux.cab")
        runWindowsCommand(windowsCommand.expand(scratchPath .. "\\ux.cab", uxPath), "unpack the UX cabinet")
        local manifestFile = io.open(uxPath .. "\\0", "rb")
        if manifestFile == nil then
            error("the UX cabinet has no bundle manifest")
        end
        local manifest
        local manifestOk, manifestErr = pcall(function()
            manifest = bundle.parseManifest(manifestFile:read("*a"))
        end)
        manifestFile:close()
        if not manifestOk then
            error(manifestErr, 0)
        end

        local packageRange = ranges[manifest.attachedIndex]
        if packageRange == nil then
            error("the bundle manifest names a container the installer does not have")
        end
        writeCabinet(file, packageRange, scratchPath .. "\\packages.cab")
        file:close()
        file = nil
        runWindowsCommand(windowsCommand.expand(scratchPath .. "\\packages.cab", packagesPath), "unpack the packages")

        local named = {}
        for _, payload in ipairs(manifest.payloads) do
            if payload.file ~= nil and payload.file:lower():match("%.msi$") and not named[payload.file] then
                named[payload.file] = true
                local renamed, renameErr =
                    os.rename(packagesPath .. "\\" .. payload.source, packagesPath .. "\\" .. payload.file)
                if not renamed then
                    error("cannot name " .. payload.file .. ": " .. tostring(renameErr))
                end
            end
        end
        if next(named) == nil then
            error("the bundle manifest lists no MSI packages")
        end
    end)
    if file ~= nil then
        -- Close the installer on every failure path so the failed install can
        -- remove the downloaded file. Keep the original error if closing fails too.
        pcall(function()
            file:close()
        end)
    end
    if not ok then
        error(err, 0)
    end
end

function windowsInstallExe(path, url, version, filename)
    --- Attention system difference
    local qInstallFile = path .. "\\" .. filename
    local qInstallPath = path

    -- download
    print("Downloading installer...")
    print("from:\t" .. url)
    print("to:\t" .. qInstallFile)
    local err = http.download_file({
        url = url,
        headers = REQUEST_HEADERS,
    }, qInstallFile)

    if err ~= nil then
        error("Downloading installer failed")
    end
    verifyInstaller(qInstallFile, version, filename)

    -- Packages: the bundle keeps its MSI packages in a cabinet inside the installer. expand.exe,
    -- which ships with Windows, unpacks it, so the plugin bundles no extraction tool. The
    -- scratch folder lives under TEMP, which has no percent signs for the installer to expand.
    local tempRoot = os.getenv("TEMP")
    if tempRoot == nil or tempRoot == "" or tempRoot:find("%", 1, true) then
        error("Installer packages need a TEMP directory without percent signs")
    end
    local scratchPath = tempRoot .. "\\vfox-python-" .. os.time() .. "-" .. math.random(100000, 999999)
    local msiPath = scratchPath .. "\\packages"
    print("Extracting installer packages...")
    local ok, extractErr = pcall(extractBundlePackages, qInstallFile, scratchPath)
    if not ok then
        os.execute(windowsCommand.removeTree(scratchPath))
        os.remove(qInstallFile)
        error("Extracting installer packages failed for " .. qInstallFile .. ": " .. tostring(extractErr))
    end

    -- Cleaning up ...
    print("Cleaning installer...")
    os.remove(qInstallFile)
    local files = { "appendpath.msi", "launcher.msi", "path.msi", "pip.msi" }
    for _, file in ipairs(files) do
        os.remove(msiPath .. "\\" .. file)
    end

    -- Install msi
    print("Installing python...")
    local listing, listErr = io.popen(windowsCommand.files(msiPath))
    if not listing then
        error("Failed to list installer packages: " .. tostring(listErr))
    end
    local files = {}
    local complete = false
    local readOk, readErr = pcall(function()
        -- vfox 1.1.0's Windows io.popen handle has read/close but no lines
        -- method; read("*l") is the portable way to consume it.
        while true do
            local file, readLineErr = listing:read("*l")
            if readLineErr ~= nil then
                error(readLineErr)
            end
            if file == nil then
                break
            end
            if complete then
                error("unexpected output after listing completion")
            end
            if file == windowsCommand.filesComplete then
                complete = true
            elseif file:match("%.msi$") then
                files[#files + 1] = file
            else
                error("unexpected installer package listing output")
            end
        end
    end)
    -- vfox returns a numeric exit status. mise's Lua 5.1-compatible pipe
    -- returns true once the child is reaped, even if it failed. Both need the
    -- final completion marker; close success alone cannot prove a full list.
    local closeOk, listExitCode, listCloseErr = pcall(function()
        return listing:close()
    end)
    if not readOk then
        error("Failed to list installer packages: " .. tostring(readErr))
    end
    if not closeOk or (listExitCode ~= 0 and listExitCode ~= true) then
        error("Failed to list installer packages: " .. tostring(listCloseErr or listExitCode))
    end
    if not complete then
        error("Failed to list installer packages: missing completion marker")
    end
    if #files == 0 then
        error("No installer MSI packages found in: " .. msiPath)
    end
    for _, file in ipairs(files) do
        print("Installing MSI package: " .. file)
        local command = windowsCommand.msi(msiPath .. "\\" .. file, qInstallPath)
        local exitCode = os.execute(command)
        if exitCode ~= 0 then
            error("Install msi failed: " .. file)
        end
        os.remove(qInstallPath .. "\\" .. file)
    end

    -- The MSI packages are installed, so their scratch folder is no longer needed.
    print("Removing installer packages...")
    if os.execute(windowsCommand.removeTree(scratchPath)) ~= 0 then
        print("Warning: could not remove " .. scratchPath)
    end

    -- Install pip
    print("Installing pip...")
    local ensurepipPath = qInstallPath .. "\\Lib\\ensurepip\\__init__.py"
    local file = io.open(ensurepipPath, "r")
    if file then
        io.close(file)
        local command = windowsCommand.native(
            qInstallPath .. "\\python.exe",
            { "-E", "-s", "-m", "ensurepip", "-U", "--default-pip" }
        )
        local exitCode = os.execute(command)
        if exitCode ~= 0 then
            error("Install pip failed. exit " .. exitCode)
        end
    end

    createPythonAliases(qInstallPath, version)
end

local pyenvBranch = ""

-- VFOX_PYTHON_USE_UV_BUILD: 1, true, yes or on asks for uv-build only; 0, false,
-- no or off asks for the source build (or the installer on Windows). Unset, or a
-- value that is neither, leaves the default in place. nil means unset.
local function uvBuildSetting()
    local value = os.getenv(UV_BUILD_ENV)
    if value == nil then
        return nil
    end
    value = string.lower((value:gsub("^%s+", ""):gsub("%s+$", "")))
    if value == "1" or value == "true" or value == "yes" or value == "on" then
        return true
    end
    if value == "0" or value == "false" or value == "no" or value == "off" then
        return false
    end
    return nil
end

--- Whether VFOX_PYTHON_USE_UV_BUILD asks for uv-build only.
function useUvBuild()
    return uvBuildSetting() == true
end

local function containsTraversalSegment(value)
    local normalizedValue = string.gsub(value, "\\", "/")
    if string.find(normalizedValue, URL_ENCODED_DOT) then
        return true
    end
    for segment in string.gmatch(normalizedValue, "[^/]+") do
        if segment == ".." then
            return true
        end
    end
    return false
end

local function findUnsupportedControlCharacter(value)
    local firstControlCharPos = nil
    for _, char in ipairs({ "\r", "\n", string.char(0) }) do
        local position = string.find(value, char, 1, true)
        if position and (firstControlCharPos == nil or position < firstControlCharPos) then
            firstControlCharPos = position
        end
    end
    return firstControlCharPos
end

local function shellQuote(value)
    local controlCharStart = findUnsupportedControlCharacter(value)
    if controlCharStart then
        error("Path contains unsupported control character at position " .. controlCharStart)
    end
    if containsTraversalSegment(value) then
        error("Path contains unsupported traversal segment: " .. value)
    end

    if RUNTIME.osType == "windows" or OS_TYPE == "windows" then
        if string.find(value, '"', 1, true) then
            error("Path contains unsupported quote character: " .. value)
        end
        return '"' .. value .. '"'
    end

    return "'" .. string.gsub(value, "'", "'\\''") .. "'"
end

local function powerShellQuote(value)
    local controlCharStart = findUnsupportedControlCharacter(value)
    if controlCharStart then
        error("PowerShell argument contains unsupported control character at position " .. controlCharStart)
    end
    if containsTraversalSegment(value) then
        error("PowerShell argument contains unsupported traversal segment: " .. value)
    end
    -- The generated script is passed to powershell through cmd as a double-quoted -Command argument.
    if string.find(value, '"', 1, true) then
        error("PowerShell argument contains double quote which conflicts with -Command wrapper: " .. value)
    end
    -- PowerShell single-quoted strings escape embedded single quotes by doubling them.
    return "'" .. string.gsub(value, "'", "''") .. "'"
end

local function powerShellCommand(script)
    -- Windows PowerShell is available by default on supported Windows targets.
    return "powershell -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -Command " .. shellQuote(script)
end

local function powerShellPythonCommand(pythonExe, pythonArgs)
    local scriptParts = { "&", powerShellQuote(pythonExe) }
    for _, arg in ipairs(pythonArgs) do
        table.insert(scriptParts, powerShellQuote(arg))
    end
    return powerShellCommand(table.concat(scriptParts, " "))
end

local function startsWith(value, prefix)
    return string.sub(value, 1, string.len(prefix)) == prefix
end

local function trimTrailingSlash(value)
    return string.gsub(value, "/+$", "")
end

local function isNilOrEmpty(value)
    return value == nil or value == ""
end

local function isHttpsUrl(value)
    return type(value) == "string" and startsWith(value, "https://") and not string.find(value, "[\r\n%z]")
end

local function commandSucceeded(status)
    return status == 0 or status == true
end

local function startsWithPath(value, prefix)
    if value == prefix then
        return true
    end
    local nextChar = string.sub(value, string.len(prefix) + 1, string.len(prefix) + 1)
    return startsWith(value, prefix) and (nextChar == "/" or nextChar == "\\")
end

local function runtimeOs()
    local osType = RUNTIME.osType or OS_TYPE
    osType = string.lower(osType or "")
    if osType == "darwin" or osType == "macos" then
        return "darwin"
    elseif osType == "windows" then
        return "windows"
    elseif osType == "linux" then
        return "linux"
    end
    return osType
end

local function normalizeWindowsArchType()
    local archType = string.lower(RUNTIME.archType or "")
    if archType == "amd64" or archType == "x64" or archType == "x86_64" then
        return "amd64"
    elseif archType == "386" or archType == "i386" or archType == "x86" or archType == "i686" then
        return "386"
    elseif archType == "arm64" or archType == "aarch64" then
        return "arm64"
    end
    return archType
end

local function normalizeArmArchType()
    local handle = io.popen("uname -m 2>/dev/null")
    if handle then
        local machine = string.lower(handle:read("*a") or "")
        handle:close()
        if string.find(machine, "armv7", 1, true) or string.find(machine, "armv7l", 1, true) then
            return "armv7"
        elseif string.find(machine, "armv6", 1, true) then
            return "armv6"
        elseif string.find(machine, "armv5", 1, true) then
            return "armv5"
        elseif string.find(machine, "armv8l", 1, true) or string.find(machine, "armv8", 1, true) then
            return "armv7"
        elseif string.find(machine, "aarch64", 1, true) then
            -- A 32-bit userland on a 64-bit ARM kernel reports aarch64 from uname -m.
            local longBitHandle = io.popen("getconf LONG_BIT 2>/dev/null")
            if longBitHandle then
                local longBit = (longBitHandle:read("*a") or ""):match("^%s*(.-)%s*$")
                longBitHandle:close()
                if longBit == "32" then
                    return "armv7"
                end
            end
        end
    end
    -- Do not guess that an unknown 32-bit ARM host is armv7-compatible.
    return "arm"
end

local function runtimeArch()
    local archType = string.lower(RUNTIME.archType or "")
    if archType == "amd64" or archType == "x64" or archType == "x86_64" then
        return "x86_64"
    elseif archType == "arm64" or archType == "aarch64" then
        return "aarch64"
    elseif archType == "arm" then
        return normalizeArmArchType()
    elseif archType == "armv7" or archType == "armv7l" then
        return "armv7"
    elseif archType == "386" or archType == "i386" or archType == "x86" then
        if runtimeOs() == "windows" then
            return "i686"
        end
        return "x86"
    end
    return archType
end

--- The libc uv-build archives are matched against: the VFOX_PYTHON_UV_LIBC
--- override, "none" off Linux, the detected libc, or nil on Linux when detection
--- fails.
local function detectLibc(osType)
    local configuredLibc = os.getenv("VFOX_PYTHON_UV_LIBC")
    if configuredLibc and configuredLibc ~= "" then
        return configuredLibc
    end

    if osType ~= "linux" then
        return "none"
    end

    local handle = io.popen("ldd --version 2>&1")
    if handle then
        local output = handle:read("*a") or ""
        handle:close()
        if string.find(string.lower(output), "musl", 1, true) then
            return "musl"
        end
    else
        print("Warning: Could not run ldd while detecting libc")
    end

    local muslLibs = {
        "/lib/ld-musl-x86_64.so.1",
        "/lib/ld-musl-aarch64.so.1",
        "/lib/ld-musl-armhf.so.1",
        "/usr/lib/libc.musl-x86_64.so.1",
        "/usr/lib/libc.musl-aarch64.so.1",
        "/usr/lib/libc.musl-armhf.so.1",
    }
    for _, muslLib in ipairs(muslLibs) do
        local file = io.open(muslLib, "r")
        if file then
            file:close()
            return "musl"
        end
    end

    local gnuCheck = io.popen("getconf GNU_LIBC_VERSION 2>/dev/null")
    if gnuCheck then
        local output = gnuCheck:read("*a") or ""
        gnuCheck:close()
        if output ~= "" then
            return "gnu"
        end
    end

    return nil
end

--- Detect the Linux ARM float ABI where the host exposes it. python-build-standalone
--- names armv7 builds for both gnueabi (soft float) and gnueabihf (hard float); a
--- plain glibc detection otherwise says only gnu.
local function detectArmFloatAbi()
    local handle = io.popen("gcc -dumpmachine 2>/dev/null")
    if handle then
        local output = string.lower(handle:read("*a") or "")
        handle:close()
        if string.find(output, "gnueabihf", 1, true) then
            return "gnueabihf"
        elseif string.find(output, "gnueabi", 1, true) then
            return "gnueabi"
        end
    end

    handle = io.popen("readelf -A /bin/sh 2>/dev/null")
    if handle then
        local output = string.lower(handle:read("*a") or "")
        handle:close()
        if string.find(output, "tag_abi_vfp_args", 1, true) then
            return "gnueabihf"
        elseif string.find(output, "soft-float", 1, true) then
            return "gnueabi"
        end
    end

    local hardFloatLoaders = {
        "/lib/ld-linux-armhf.so.3",
        "/usr/arm-linux-gnueabihf/lib/ld-linux-armhf.so.3",
    }
    for _, path in ipairs(hardFloatLoaders) do
        local file = io.open(path, "r")
        if file then
            file:close()
            return "gnueabihf"
        end
    end

    local softFloatLoaders = {
        "/lib/ld-linux.so.3",
        "/usr/arm-linux-gnueabi/lib/ld-linux.so.3",
    }
    for _, path in ipairs(softFloatLoaders) do
        local file = io.open(path, "r")
        if file then
            file:close()
            return "gnueabi"
        end
    end

    -- Modern 32-bit ARM Linux distributions normally use the hard-float ABI.
    return nil
end

local function normalizeUvBuildLibc(osType, archType, libc)
    if osType == "linux" and archType == "armv7" and libc == "gnu" then
        return detectArmFloatAbi() or "gnueabihf"
    end
    return libc
end

local function runtimeLibc(osType)
    local libc = detectLibc(osType)
    if libc ~= nil then
        return normalizeUvBuildLibc(osType, runtimeArch(), libc)
    end
    print("Warning: Could not detect libc, using gnu as default. Set VFOX_PYTHON_UV_LIBC to override.")
    return normalizeUvBuildLibc(osType, runtimeArch(), "gnu")
end

local function isSetEnv(name)
    local value = os.getenv(name)
    return value ~= nil and value ~= ""
end

--- Whether CPython installs try uv-build first when the index lists the version:
--- with no VFOX_PYTHON_USE_UV_BUILD setting, on Linux and macOS. Windows keeps the
--- python.org installers unless uv-build is asked for. A python.org mirror keeps
--- CPython on the source path, because uv-build downloads come from GitHub unless
--- VFOX_PYTHON_UV_BUILD_MIRROR is set too.
function uvBuildAutoEnabled()
    if uvBuildSetting() ~= nil or runtimeOs() == "windows" then
        return false
    end
    if isSetEnv("VFOX_PYTHON_MIRROR") and not isSetEnv(UV_BUILD_MIRROR_ENV) then
        return false
    end
    return true
end

local function getUvBuildPlatform()
    local osType = runtimeOs()
    return osType, runtimeArch(), runtimeLibc(osType)
end

--- Whether a word of an archive name starts its build part, which follows the
--- platform: install_only, debug, pgo+lto, freethreaded+debug and the like. A name
--- without one, such as a static debug archive, is not listed.
local UV_BUILD_MARKERS = {
    install_only = true,
    install_only_stripped = true,
    debug = true,
    pgo = true,
    ["pgo+lto"] = true,
    lto = true,
    noopt = true,
}

local function isUvBuildMarker(segment)
    if UV_BUILD_MARKERS[segment] == true or string.sub(segment, 1, 12) == "freethreaded" then
        return true
    end
    -- PBS uses variant suffixes such as pgo-full, lto-full, noopt-full,
    -- debug-full and freethreaded+pgo-full rather than only bare marker words.
    return segment:match("^pgo%-") ~= nil
        or segment:match("^pgo%+") ~= nil
        or segment:match("^lto%-") ~= nil
        or segment:match("^noopt%-") ~= nil
        or segment:match("^debug%-") ~= nil
end

--- Reads a python-build-standalone archive name, such as
--- cpython-3.13.18+20261208-x86_64-unknown-linux-gnu-install_only_stripped.tar.gz,
--- into its implementation, version, variant and platform. The platform is the
--- part before the build words: the first word is the arch, and on Linux the word
--- after "linux" is the libc (gnu, musl, gnueabihf). Returns nil for a name of
--- another shape.
local function parseUvBuildName(filename)
    local stem = string.match(filename, "^(.+)%.tar%.gz$") or string.match(filename, "^(.+)%.tar%.zst$")
    if stem == nil then
        return nil
    end
    local implementation, version, rest = string.match(stem, "^([%w_]+)%-(%d+%.%d+%.%d+%w*)%+%d%d%d%d%d%d%d%d%-(.+)$")
    if implementation == nil then
        return nil
    end

    local segments = {}
    for segment in string.gmatch(rest, "[^-]+") do
        table.insert(segments, segment)
    end
    local marker = nil
    for index, segment in ipairs(segments) do
        if isUvBuildMarker(segment) then
            marker = index
            break
        end
    end
    if marker == nil or marker == 1 then
        return nil
    end

    local platform = { arch = segments[1] }
    for index = 2, marker - 1 do
        if segments[index] == "linux" then
            if index + 1 > marker - 1 then
                return nil
            end
            platform.os = "linux"
            platform.libc = segments[index + 1]
            break
        elseif segments[index] == "darwin" then
            platform.os = "darwin"
        elseif segments[index] == "windows" then
            platform.os = "windows"
        end
    end
    if platform.os == nil then
        return nil
    end

    local variant = "default"
    for index = marker, #segments do
        if string.sub(segments[index], 1, 12) == "freethreaded" then
            variant = "freethreaded"
        end
    end

    return {
        implementation = implementation,
        version = version,
        variant = variant,
        display_version = variant == "freethreaded" and version .. "t" or version,
        platform = platform,
    }
end

--- Whether a build is for the platform asked for. The arch must match exactly:
--- x86_64_v2, v3 and v4 builds need CPU instructions an x86_64 machine may lack. The
--- libc is compared on Linux only: macOS and Windows names carry none, so a
--- VFOX_PYTHON_UV_LIBC set there is ignored.
local function isUvBuildForPlatform(build, osType, archType, libc)
    local platform = build.platform
    if platform.os ~= osType or platform.arch ~= archType then
        return false
    end
    if osType == "linux" and libc ~= nil and libc ~= "" and libc ~= "none" and platform.libc ~= libc then
        return false
    end
    return true
end

local function uvBuildVersion(build)
    if build.display_version ~= nil then
        return build.display_version
    end
    if build.version == nil then
        return nil
    end
    if build.variant == "freethreaded" then
        return build.version .. "t"
    end
    return build.version
end

local function isSupportedUvBuild(build)
    local implementation = build.implementation or build.name
    if implementation ~= "cpython" then
        return false
    end
    if build.version == nil then
        return false
    end
    if build.arch and build.arch.variant ~= nil then
        return false
    end
    if build.variant ~= nil and build.variant ~= "default" and build.variant ~= "freethreaded" then
        return false
    end
    if not isHttpsUrl(build.url) then
        return false
    end
    return true
end

local function uvBuildSha256(build)
    if type(build.asset) ~= "table" or type(build.asset.sha256) ~= "string" then
        return nil
    end

    local sha256 = string.lower(build.asset.sha256)
    if string.match(sha256, "^[0-9a-f]+$") and string.len(sha256) == 64 then
        return sha256
    end

    error("Invalid uv-build sha256 for " .. build.url)
end

local function uvBuildAssetName(build)
    if type(build.filename) == "string" then
        return string.lower(build.filename)
    end
    if type(build.url) == "string" then
        return string.lower(build.url)
    end
    return ""
end

local function isSupportedArchiveName(name)
    return string.sub(name, -7) == ".tar.gz"
        or string.sub(name, -4) == ".tgz"
        or string.sub(name, -7) == ".tar.xz"
        or string.sub(name, -8) == ".tar.bz2"
        or string.sub(name, -4) == ".zip"
        or string.sub(name, -3) == ".7z"
end

local function uvBuildAssetPriority(build)
    local name = uvBuildAssetName(build)
    if not isSupportedArchiveName(name) then
        return 90
    end
    if string.find(name, "install_only_stripped", 1, true) then
        return 10
    end
    if string.find(name, "install_only", 1, true) then
        return 20
    end
    if string.find(name, "pgo+lto-full", 1, true) or string.find(name, "pgo%2blto-full", 1, true) then
        return 30
    end
    if not string.find(name, "debug", 1, true) then
        return 40
    end
    return 90
end

local function uvBuildDownloadUrl(build)
    if not isHttpsUrl(build.url) then
        error("Invalid uv-build download URL")
    end

    local mirror = os.getenv(UV_BUILD_MIRROR_ENV)
    if mirror == nil or mirror == "" then
        return build.url
    end
    if not isHttpsUrl(mirror) then
        error(UV_BUILD_MIRROR_ENV .. " must be an https URL")
    end

    local release, filename = string.match(build.url, UV_BUILD_GITHUB_RELEASE_PATTERN)
    if release == nil or filename == nil then
        error(
            "Unable to rewrite uv-build download URL for mirror; expected a GitHub release download URL: " .. build.url
        )
    end

    return trimTrailingSlash(mirror) .. "/" .. release .. "/" .. filename
end

--- An index request is sent up to INDEX_ATTEMPTS times in all. Before each further
--- attempt the plugin waits as long as the server's Retry-After asks, up to
--- INDEX_MAX_WAIT_SECONDS. Without a usable Retry-After it waits INDEX_BACKOFF_SECONDS.
--- A longer Retry-After is not waited for: the install fails and says how long it asked.
local INDEX_ATTEMPTS = 3
local INDEX_MAX_WAIT_SECONDS = 10
local INDEX_BACKOFF_SECONDS = { 1, 2 }

--- The number of seconds a Retry-After header asks for, or nil when there is no such
--- header or it is an HTTP date, which is not read. The header name is matched without
--- regard to case, because the response keeps the spelling the server used.
local function retryAfterSeconds(resp)
    if type(resp) ~= "table" or type(resp.headers) ~= "table" then
        return nil
    end
    for name, value in pairs(resp.headers) do
        if type(name) == "string" and string.lower(name) == "retry-after" and type(value) == "string" then
            local seconds = string.match(value, "^%s*(%d+)%s*$")
            return seconds and tonumber(seconds) or nil
        end
    end
    return nil
end

--- Whether a decoded latest-release.json names the release and where its assets are.
local function isUvBuildRelease(value)
    return type(value.tag) == "string" and type(value.asset_url_prefix) == "string"
end

--- Reads a SHA256SUMS file: one "<sha256>  <file name>" line for each asset of the
--- release. Any line of another shape makes the whole body unreadable, so an HTML page
--- or an error message is treated as a failed request, not as a release with no builds.
local function parseSha256Sums(body)
    local entries = {}
    for line in string.gmatch(body, "[^\n]+") do
        line = string.gsub(line, "\r$", "")
        if string.match(line, "%S") then
            local sha256, filename = string.match(line, "^(%x+)%s+%*?(%S+)%s*$")
            if sha256 == nil or string.len(sha256) ~= 64 then
                return nil
            end
            table.insert(entries, { sha256 = string.lower(sha256), filename = filename })
        end
    end
    if #entries == 0 then
        return nil
    end
    return { entries = entries }
end

local function isSha256Sums(value)
    return type(value.entries) == "table"
end

--- Whether a decoded pyenv release names its tag. The tag goes into a URL and into the
--- git clone of the source build, so it must be a plain name such as v2.9.0.
local function isPyenvRelease(value)
    return type(value.tag_name) == "string" and string.match(value.tag_name, "^[%w][%w%._%-]*$") ~= nil
end

--- Whether a decoded tree of the python-build definitions has the list the plugin reads.
--- A truncated tree would hide definitions, so it is not accepted.
local function isPyenvDefinitions(value)
    return type(value.tree) == "table" and value.truncated ~= true
end

--- The part of an error message that says how often the request was sent: nothing for
--- one attempt, otherwise " after 3 attempts".
local function attemptsNote(attempts)
    if attempts == 1 then
        return ""
    end
    return " after " .. tostring(attempts) .. " attempts"
end

--- Waits `seconds` before the next attempt at an index request. The wait is a shell
--- command: `sleep` on Linux and macOS, PowerShell on Windows. Tests replace it.
function pauseBeforeIndexRetry(seconds)
    if runtimeOs() == "windows" then
        os.execute(powerShellCommand("Start-Sleep -Seconds " .. tostring(seconds)))
    else
        os.execute("sleep " .. tostring(seconds))
    end
end

local function decodeJson(body)
    local ok, value = pcall(json.decode, body)
    if ok and type(value) == "table" then
        return value
    end
    return nil
end

--- Reads an index and decodes it, as JSON unless the caller gives another decoder. A
--- transient failure is sent again: a transport error, HTTP 429 or a 5xx, and a 200
--- whose body cannot be decoded or lacks the list the caller reads, since a proxy or a
--- captive portal can answer that way. Returns the decoded index, or nil with the
--- reason for the last failure and the number of attempts.
local function readIndex(name, request, isIndex, decode)
    decode = decode or decodeJson
    local attempts = 0
    while true do
        attempts = attempts + 1
        local resp, err = http.get(request)
        local transient, reason
        if err ~= nil or resp == nil then
            transient = true
            reason = "Status: none, Error: " .. tostring(err or "none")
        elseif resp.status_code == 200 then
            local value = decode(resp.body or "")
            if value ~= nil and isIndex(value) then
                return value, nil, attempts
            end
            transient = true
            reason = "Status: 200, Error: the body is not the expected index"
        else
            local status = resp.status_code
            transient = status == 429 or (type(status) == "number" and status >= 500)
            reason = "Status: " .. tostring(status) .. ", Error: none"
        end
        if not transient or attempts >= INDEX_ATTEMPTS then
            return nil, reason, attempts
        end
        local asked = retryAfterSeconds(resp)
        local wait = asked or INDEX_BACKOFF_SECONDS[attempts]
        if wait > INDEX_MAX_WAIT_SECONDS then
            return nil,
                reason .. ", and the index asked to wait " .. tostring(asked) .. " seconds, more than the plugin waits",
                attempts
        end
        print(
            "Warning: the "
                .. name
                .. " request failed ("
                .. reason
                .. "). Trying again, attempt "
                .. tostring(attempts + 1)
                .. " of "
                .. tostring(INDEX_ATTEMPTS)
                .. "."
        )
        pauseBeforeIndexRetry(wait)
    end
end

--- The builds of the latest python-build-standalone release for a platform. The
--- release comes from latest-release.json and the checksums from the release's
--- SHA256SUMS, both from GitHub even when VFOX_PYTHON_UV_BUILD_MIRROR is set, so a
--- mirror that serves other bytes fails the checksum. Either request is retried like
--- any index and then raises.
local function getUvBuilds(osType, archType, libc)
    if osType == nil or archType == nil or libc == nil then
        osType, archType, libc = getUvBuildPlatform()
    end
    fixHeaders()
    local release, reason, attempts = readIndex("uv-build index", {
        url = UV_BUILD_LATEST_RELEASE_URL,
        headers = REQUEST_HEADERS,
    }, isUvBuildRelease)
    if release == nil then
        error("parsing uv-build release info failed" .. attemptsNote(attempts) .. ". " .. reason)
    end
    local prefix = trimTrailingSlash(release.asset_url_prefix)
    if not isHttpsUrl(prefix) then
        error("Invalid uv-build asset URL prefix: " .. prefix)
    end

    local sums
    sums, reason, attempts = readIndex("uv-build checksums", {
        url = prefix .. "/SHA256SUMS",
        headers = REQUEST_HEADERS,
    }, isSha256Sums, parseSha256Sums)
    if sums == nil then
        error("reading the uv-build SHA256SUMS failed" .. attemptsNote(attempts) .. ". " .. reason)
    end

    local builds = {}
    for _, entry in ipairs(sums.entries) do
        local build = parseUvBuildName(entry.filename)
        if build ~= nil and isUvBuildForPlatform(build, osType, archType, libc) then
            build.filename = entry.filename
            -- GitHub's download URLs write the + of a name as %2B. The mirror path is
            -- taken from this URL, so it keeps the form mirrors are asked for today.
            build.url = prefix .. "/" .. (string.gsub(entry.filename, "%+", "%%2B"))
            build.asset = { sha256 = entry.sha256 }
            table.insert(builds, build)
        end
    end
    return builds
end

--- The build the listing has for version, the one with the best asset priority,
--- or nil when the listing has none.
local function selectUvBuild(builds, version)
    local selectedBuild = nil
    local selectedPriority = nil
    for _, build in ipairs(builds) do
        if isSupportedUvBuild(build) and uvBuildVersion(build) == version then
            local priority = uvBuildAssetPriority(build)
            if selectedBuild == nil or priority < selectedPriority then
                selectedBuild = build
                selectedPriority = priority
            end
        end
    end
    return selectedBuild
end

local function findUvBuild(version)
    local osType, archType, libc = getUvBuildPlatform()
    local selectedBuild = selectUvBuild(getUvBuilds(osType, archType, libc), version)
    if selectedBuild ~= nil then
        return selectedBuild
    end
    error(
        "No uv-build prebuilt Python found for version "
            .. version
            .. " on "
            .. osType
            .. "/"
            .. archType
            .. "/"
            .. libc
    )
end

--- The error for an index that cannot be read in the default mode. It names the
--- opt-out, so the user is not left with a silent source build.
local function uvBuildAutoIndexError(detail)
    return "Could not read the uv-build index: "
        .. tostring(detail)
        .. ". Set VFOX_PYTHON_USE_UV_BUILD=0 to build from source with pyenv instead."
end

--- The build for a CPython version on this machine in the default mode. It returns
--- nil and the reason when the index has none, so PreInstall can build from
--- source. A failed request raises instead: the message names the opt-out, so the
--- user is not left with a silent source build.
local function findAutoUvBuild(version)
    local osType, archType = runtimeOs(), runtimeArch()
    local libc = detectLibc(osType)
    if libc == nil then
        return nil, "the C library could not be detected; set VFOX_PYTHON_UV_LIBC to use uv-build"
    end
    libc = normalizeUvBuildLibc(osType, archType, libc)
    local ok, builds = pcall(getUvBuilds, osType, archType, libc)
    if not ok then
        error(uvBuildAutoIndexError(builds))
    end
    local selectedBuild = selectUvBuild(builds, version)
    if selectedBuild == nil then
        local hasPlatformBuild = false
        for _, build in ipairs(builds) do
            if isSupportedUvBuild(build) then
                hasPlatformBuild = true
                break
            end
        end
        local platform = osType .. "/" .. archType .. "/" .. libc
        if hasPlatformBuild then
            return nil, "uv-build has no " .. version .. " archive for " .. platform
        end
        return nil, "uv-build has no build for " .. platform
    end
    return selectedBuild
end

--- The CPython versions the uv-build index lists for this platform, as a set of
--- names. A partial request in the default mode resolves against this set first.
--- It is nil when the libc is unknown, because the index is then not asked (see
--- findAutoUvBuild). A request that fails raises, so the install stops before it
--- starts a source build.
function uvBuildAutoVersionSet()
    local osType, archType = runtimeOs(), runtimeArch()
    local libc = detectLibc(osType)
    if libc == nil then
        return nil
    end
    libc = normalizeUvBuildLibc(osType, archType, libc)
    local ok, builds = pcall(getUvBuilds, osType, archType, libc)
    if not ok then
        error(uvBuildAutoIndexError(builds))
    end
    local names = {}
    for _, build in ipairs(builds) do
        local version = isSupportedUvBuild(build) and uvBuildVersion(build) or nil
        if version ~= nil then
            names[version] = true
        end
    end
    return names
end

local function pathExists(path)
    local file = io.open(path, "r")
    if file then
        file:close()
        return true
    end
    return false
end

local function ensureWindowsDirectory(path)
    local command =
        powerShellCommand("New-Item -ItemType Directory -Force -Path " .. powerShellQuote(path) .. " | Out-Null")
    local exitCode = os.execute(command)
    if not commandSucceeded(exitCode) then
        error("Failed to create directory: " .. path .. ". Exit code: " .. tostring(exitCode))
    end
end

local function writeWindowsFile(path, content)
    local file, err = io.open(path, "w")
    if not file then
        error("Failed to write file: " .. path .. ". Error: " .. (err or "unknown"))
    end
    local ok, writeErr = pcall(function()
        file:write(content)
    end)
    file:close()
    if not ok then
        error("Failed to write file: " .. path .. ". Error: " .. tostring(writeErr))
    end
end

local function createWindowsPipShim(scriptsPath, pythonRelativePath)
    ensureWindowsDirectory(scriptsPath)

    -- pip and pip3 cover the command names exposed by vfox CI and common Windows usage.
    local content = '@echo off\r\n"%~dp0' .. pythonRelativePath .. '" -m pip %*\r\n'
    local shims = { "pip.cmd", "pip3.cmd" }
    for _, shim in ipairs(shims) do
        writeWindowsFile(scriptsPath .. "\\" .. shim, content)
    end
end

local function isPipCommandAvailable(scriptsPath)
    return pathExists(scriptsPath .. "\\pip.exe") or pathExists(scriptsPath .. "\\pip.cmd")
end

--- Installs pip for a Windows Python whose prefix is `root` and whose
--- interpreter is `pythonExe`. `pythonRelativePath` is the interpreter path
--- relative to the Scripts directory, used only when ensurepip does not create
--- the pip launchers itself.
local function ensureWindowsPip(root, pythonExe, pythonRelativePath)
    if runtimeOs() ~= "windows" then
        return
    end

    local scriptsPath = root .. "\\Scripts"
    if not pathExists(pythonExe) then
        error("Cannot install pip: python.exe was not found at " .. pythonExe)
    end
    -- If Scripts does not exist yet, pathExists returns false and setup continues.
    if isPipCommandAvailable(scriptsPath) then
        return
    end

    if not pathExists(root .. "\\Lib\\ensurepip\\__init__.py") then
        print("Warning: Python does not include ensurepip; pip will not be available.")
        return
    end

    print("Installing pip on Windows...")
    local command = powerShellPythonCommand(pythonExe, { "-E", "-s", "-m", "ensurepip", "-U", "--default-pip" })
    local exitCode = os.execute(command)
    if not commandSucceeded(exitCode) then
        -- Server Core can be picky about the PowerShell wrapper; retry the
        -- same interpreter through cmd before reporting the failure.
        print("ensurepip via PowerShell failed; retrying directly...")
        exitCode = os.execute(shellQuote(pythonExe) .. " -E -s -m ensurepip -U --default-pip")
    end
    if not commandSucceeded(exitCode) then
        print("ensurepip failed; interpreter check follows...")
        os.execute(
            shellQuote(pythonExe)
                .. " -E -s -c \"import os, sys; print(sys.version); print('TEMP=' + str(os.environ.get('TEMP')))\""
        )
        error("ensurepip failed while installing pip. Exit code: " .. tostring(exitCode))
    end

    if isPipCommandAvailable(scriptsPath) then
        return
    end

    local windowsBundledPath = root .. "\\Lib\\ensurepip\\_bundled"
    local reinstallCommand = powerShellPythonCommand(pythonExe, {
        "-E",
        "-s",
        "-m",
        "pip",
        "install",
        "--force-reinstall",
        "--no-index",
        "--find-links",
        windowsBundledPath,
        "pip",
    })
    local reinstallExitCode = os.execute(reinstallCommand)
    if not commandSucceeded(reinstallExitCode) then
        error("pip force-reinstall step failed before shim creation. Exit code: " .. tostring(reinstallExitCode))
    end

    local verifyCommand = powerShellPythonCommand(pythonExe, { "-E", "-s", "-m", "pip", "--version" })
    local verifyExitCode = os.execute(verifyCommand)
    if not commandSucceeded(verifyExitCode) then
        error("pip module is not available after installation attempts. Exit code: " .. tostring(verifyExitCode))
    end

    if not isPipCommandAvailable(scriptsPath) then
        createWindowsPipShim(scriptsPath, pythonRelativePath)
    end
end

local function ensureWindowsUvBuildPip(path)
    ensureWindowsPip(path, path .. "\\python.exe", "..\\python.exe")
end

function resolvePythonInstallPath(installPath, version)
    if pathExists(installPath .. "/bin") or pathExists(installPath .. "\\python.exe") then
        return installPath
    end

    -- vfox stores SDK payloads under python-<version>; uv-build archives unpack into that payload directory.
    local uvBuildPath = installPath .. "/python-" .. version
    if pathExists(uvBuildPath .. "/bin") or pathExists(uvBuildPath .. "\\python.exe") then
        return uvBuildPath
    end

    -- Oracle publishes GraalPy as an archive with a top-level
    -- graalpy[-community]-<release>-<platform> directory.
    local parsed = parseGraalPyVersion(version)
    local platform = parsed and graalPyPlatform() or nil
    if platform then
        if platform.suffix:sub(-4) == ".zip" then
            if pathExists(installPath .. "\\bin\\python.exe") then
                return installPath
            end
            local graalPyPath = installPath .. "\\" .. graalPyArchiveName(version, parsed, platform)
            if pathExists(graalPyPath .. "\\bin\\python.exe") then
                return graalPyPath
            end
        else
            local graalPyPath = installPath .. "/" .. graalPyArchiveName(version, parsed, platform)
            if pathExists(graalPyPath .. "/bin") then
                return graalPyPath
            end
        end
    end

    return installPath
end

function graalPyInstall(ctx)
    local sdkInfo = ctx.sdkInfo["python"]
    local path = sdkInfo.path
    local version = sdkInfo.version

    local installPath = resolvePythonInstallPath(path, version)
    if OS_TYPE == "windows" then
        local pythonExe = installPath .. "\\bin\\python.exe"
        if not pathExists(pythonExe) then
            error("Extracted GraalPy archive does not contain bin\\python.exe at expected location: " .. installPath)
        end
        ensureWindowsPip(installPath, pythonExe, "..\\bin\\python.exe")
    else
        local pythonExe = installPath .. "/bin/python3"
        if not pathExists(pythonExe) then
            pythonExe = installPath .. "/bin/python"
        end
        if not pathExists(pythonExe) then
            error("Extracted GraalPy archive does not contain bin/python at expected location: " .. installPath)
        end
        local status = os.execute(shellQuote(pythonExe) .. " -I -m ensurepip")
        if not commandSucceeded(status) then
            error("ensurepip failed while installing pip for GraalPy. Exit code: " .. tostring(status))
        end
        -- ensurepip on GraalPy creates pip3 but not the pip launcher.
        local pip3 = installPath .. "/bin/pip3"
        local pip = installPath .. "/bin/pip"
        if pathExists(pip3) and not pathExists(pip) then
            local copyStatus = os.execute("cp " .. shellQuote(pip3) .. " " .. shellQuote(pip))
            if not commandSucceeded(copyStatus) then
                error("Failed to create the pip launcher for GraalPy. Exit code: " .. tostring(copyStatus))
            end
        end
        fixShebangLines(installPath)
    end

    print("Install GraalPy success!")
end

--- Whether a vfox version directory holds a link to a Python that lives
--- elsewhere (`vfox link`). Such an installation belongs to its owner; the
--- plugin must not rewrite shebangs or report its missing packaging tools.
function isLinkedPythonInstall(versionPath, version)
    if OS_TYPE == "windows" then
        return false
    end
    local linkPath = versionPath .. "/python-" .. version
    local handle = io.popen("test -L " .. shellQuote(linkPath) .. " 2>/dev/null && echo yes")
    if not handle then
        return false
    end
    local output = handle:read("*a") or ""
    handle:close()
    return string.find(output, "yes", 1, true) ~= nil
end

--- The PreInstall result for a selected build. vfox downloads the URL, checks the
--- sha256 and unpacks the archive.
local function uvBuildPackage(build, version)
    local ok, value = pcall(function()
        return {
            version = version,
            url = uvBuildDownloadUrl(build),
            headers = REQUEST_HEADERS,
            sha256 = uvBuildSha256(build),
            note = installNote("uv-build", version),
        }
    end)
    if not ok then
        local err = value
        error("uv-build PreInstall failed: " .. tostring(err))
    end
    local pkg = value
    if pkg == nil then
        error("uv-build PreInstall did not provide install metadata")
    end
    if isNilOrEmpty(pkg.url) then
        error("uv-build PreInstall failed: url is required")
    end
    if isNilOrEmpty(pkg.sha256) then
        error("uv-build PreInstall failed: sha256 is required")
    end
    return pkg
end

function uvBuildPreInstall(version)
    local ok, build = pcall(findUvBuild, version)
    if not ok then
        error("uv-build PreInstall failed: " .. tostring(build))
    end
    return uvBuildPackage(build, version)
end

--- PreInstall for a CPython version in the default mode: the archive when the
--- index lists it, or nil when PreInstall should return the source build instead.
function uvBuildAutoPreInstall(version)
    local build, reason = findAutoUvBuild(version)
    if build == nil then
        print(
            "Python "
                .. version
                .. " has no uv-build archive here ("
                .. reason
                .. "). Building it from source with pyenv."
        )
        return nil
    end
    return uvBuildPackage(build, version)
end

local graalPyReleaseCaches = {}
local graalPyRejectedTokenWarned = false

--- Headers for a GitHub API request. GITHUB_TOKEN or GH_TOKEN, when set, is sent as a
--- bearer token, which raises the anonymous rate limit.
local function gitHubApiHeaders()
    fixHeaders()
    local headers = {
        ["User-Agent"] = REQUEST_HEADERS["User-Agent"],
        ["Accept"] = "application/vnd.github+json",
    }
    local token = os.getenv("GITHUB_TOKEN")
    if token ~= nil then
        -- An env file saved with CRLF leaves a carriage return that makes the header invalid.
        token = token:match("^%s*(.-)%s*$")
    end
    if token == nil or token == "" then
        token = os.getenv("GH_TOKEN")
        if token ~= nil then
            token = token:match("^%s*(.-)%s*$")
        end
    end
    if token ~= nil and token ~= "" then
        headers["Authorization"] = "Bearer " .. token
    end
    return headers
end

--- The next page a GitHub `Link` header names, or nil on the last page. The request
--- carries the token, so only the API itself is followed.
local function nextGitHubPage(resp)
    if type(resp.headers) ~= "table" then
        return nil
    end
    for name, value in pairs(resp.headers) do
        if type(name) == "string" and string.lower(name) == "link" and type(value) == "string" then
            for url, parameters in string.gmatch(value, "<([^>]*)>([^,]*)") do
                if parameters:find('rel="next"', 1, true) and url:find("https://api.github.com/", 1, true) == 1 then
                    return url
                end
            end
        end
    end
    return nil
end

--- Every GraalPy release, from all pages of the list. A page that cannot be read is an
--- error, because a list that is cut short looks like releases that do not exist.
local function readGraalPyReleasePages()
    local headers = gitHubApiHeaders()
    local result, pages = {}, 0
    ---@type string|nil
    local url = GRAALPY_RELEASES_URL
    while url ~= nil do
        pages = pages + 1
        if pages > GRAALPY_MAX_PAGES then
            error("Failed to list GraalPy releases: more than " .. GRAALPY_MAX_PAGES .. " pages")
        end
        local resp, err = http.get({ url = url, headers = headers })
        if resp ~= nil and resp.status_code == 401 and headers["Authorization"] ~= nil then
            if not graalPyRejectedTokenWarned then
                print("Warning: GitHub rejected GITHUB_TOKEN or GH_TOKEN. Reading the GraalPy releases without it.")
                graalPyRejectedTokenWarned = true
            end
            headers["Authorization"] = nil
            resp, err = http.get({ url = url, headers = headers })
        end
        if err ~= nil or resp == nil then
            error("Failed to list GraalPy releases: " .. tostring(err or "empty response"))
        end
        if resp.status_code ~= 200 then
            error("Failed to list GraalPy releases: HTTP " .. tostring(resp.status_code))
        end
        for _, release in ipairs(json.decode(resp.body)) do
            table.insert(result, release)
        end
        url = nextGitHubPage(resp)
    end
    return result
end

--- Lists the GraalPy releases that publish an asset for `suffix`. The GitHub
--- API is the source of truth for both the asset name and the release tag,
--- because 25.3.4.1 is published under the tag graal-25.3.4.
local function getGraalPyReleases(suffix)
    if graalPyReleaseCaches[suffix] ~= nil then
        return graalPyReleaseCaches[suffix]
    end

    local result, seen = {}, {}
    for _, release in ipairs(readGraalPyReleasePages()) do
        if type(release) == "table" and type(release.assets) == "table" then
            for _, asset in ipairs(release.assets) do
                local name = asset.name
                local url = asset.browser_download_url
                if
                    type(name) == "string"
                    and type(url) == "string"
                    and name:match("^graalpy")
                    and name:sub(-#suffix) == suffix
                    and not name:find("-jvm-", 1, true)
                    and isHttpsUrl(url)
                then
                    local version = name:sub(1, #name - #suffix):gsub("^graalpython%-23%.0%.", "graalpy-23.0.")
                    if parseGraalPyVersion(version) and not seen[version] then
                        seen[version] = true
                        result[#result + 1] = {
                            version = version,
                            note = graalPyNote(version),
                            url = url,
                            sha256Url = url .. ".sha256",
                        }
                    end
                end
            end
        end
    end

    -- An empty list is not kept: a later call may get the real one.
    if #result > 0 then
        graalPyReleaseCaches[suffix] = result
    end
    return result
end

local function findGraalPyRelease(version, suffix)
    for _, release in ipairs(getGraalPyReleases(suffix)) do
        if release.version == version then
            return release
        end
    end
    return nil
end

local function graalPySha256(release)
    local resp, err = http.get({
        url = release.sha256Url,
        headers = REQUEST_HEADERS,
    })
    if err ~= nil or resp == nil or resp.status_code ~= 200 then
        local detail = err or (resp and resp.status_code) or "empty response"
        error("Failed to download the GraalPy checksum for " .. release.version .. ": " .. tostring(detail))
    end

    local sha256 = string.lower((resp.body or ""):match("%x+") or "")
    if #sha256 ~= 64 or sha256:match("[^0-9a-f]") then
        error("Invalid GraalPy checksum for " .. release.version)
    end
    return sha256
end

local function graalPyConstructedRelease(version, parsed, platform)
    local asset = graalPyAssetPrefix(version, parsed) .. "-" .. parsed.release .. platform.suffix
    -- Oracle named the 23.0 files graalpython-23.0.x, although the directory inside
    -- them and the pyenv name are graalpy-23.0.x.
    asset = asset:gsub("^graalpy%-23%.0%.", "graalpython-23.0.")
    local major = tonumber(parsed.release:match("^(%d+)"))
    local tagPrefix = (major ~= nil and major <= 22) and "vm-" or "graal-"
    local tags = { parsed.release }
    -- 25.3.4.1 is published under the tag graal-25.3.4.
    local short = parsed.release:match("^(%d+%.%d+%.%d+)%.%d+$")
    if short ~= nil and short ~= parsed.release then
        tags[#tags + 1] = short
    end
    return { tags = tags, asset = asset, tagPrefix = tagPrefix }
end

--- The package is the official GraalPy archive for the running platform. The
--- caller has already resolved `latest`; a version without a matching asset is
--- an error. The GitHub API supplies the exact tag, but a rate limit must not
--- prevent an install: the URL is also constructed from the version and its
--- checksum is verified before it is used.
function graalPyPreInstall(version)
    local parsed = parseGraalPyVersion(version)
    -- graalpy-dev is a pyenv name for a nightly build, which has no release archive.
    if parsed == nil or not parsed.release:match("^%d") then
        error("Unsupported GraalPy version: " .. version .. ". Install a release that `vfox search python` lists.")
    end

    local platform = graalPyPlatform()
    if platform == nil then
        error("GraalPy is not available for " .. tostring(RUNTIME.osType) .. "/" .. tostring(RUNTIME.archType))
    end

    local release
    local apiError
    local ok, found = pcall(findGraalPyRelease, version, platform.suffix)
    if ok then
        release = found
    else
        apiError = found
    end

    if release ~= nil then
        return {
            version = version,
            url = release.url,
            headers = REQUEST_HEADERS,
            sha256 = graalPySha256(release),
            note = installNote(release.note, version),
        }
    end

    local constructed = graalPyConstructedRelease(version, parsed, platform)
    for _, tag in ipairs(constructed.tags) do
        local url = "https://github.com/oracle/graalpython/releases/download/"
            .. constructed.tagPrefix
            .. tag
            .. "/"
            .. constructed.asset
        local checksumOk, checksum = pcall(graalPySha256, {
            version = version,
            sha256Url = url .. ".sha256",
        })
        if checksumOk then
            return {
                version = version,
                url = url,
                headers = REQUEST_HEADERS,
                sha256 = checksum,
                note = installNote(graalPyNote(version), version),
            }
        end
    end

    local detail = apiError and (": " .. tostring(apiError)) or ""
    error("No GraalPy " .. platform.archiveSuffix:sub(2) .. " build found for " .. version .. detail)
end

--- Leaves out the pyenv names of GraalPy releases that cannot be installed on the running
--- platform. PreInstall downloads a graalpy-* archive and never builds it, so the name needs
--- an archive. pyenv installs the legacy graalpython-* names, on 64-bit x86 only. When the
--- releases cannot be read, or none has an archive, every numbered name stays, since an
--- install does not depend on that list.
local function installableNames(names)
    local platform = graalPyPlatform()
    local legacy = platform ~= nil
        and (platform.archiveSuffix == "-linux-amd64" or platform.archiveSuffix == "-macos-amd64")
    local available
    local result = {}
    for _, name in ipairs(names) do
        local parsed = parseGraalPyVersion(name)
        if parsed == nil then
            if legacy or not isGraalPyVersion(name) then
                table.insert(result, name)
            end
        elseif platform ~= nil and parsed.release:match("^%d") then
            if available == nil then
                available = {}
                local ok, releases = pcall(getGraalPyReleases, platform.suffix)
                if ok and #releases > 0 then
                    for _, release in ipairs(releases) do
                        available[release.version] = true
                    end
                else
                    local reason = ok and "the release list names no archive for this platform" or tostring(releases)
                    print("Warning: Could not check which GraalPy releases have an archive: " .. reason)
                    available = false
                end
            end
            if not available or available[name] then
                table.insert(result, name)
            end
        end
    end
    return result
end

function parseGraalPyWindowsVersions()
    if normalizeWindowsArchType() ~= "amd64" then
        return {}
    end

    local result = {}
    for _, release in ipairs(getGraalPyReleases(GRAALPY_WINDOWS_SUFFIX)) do
        result[#result + 1] = {
            version = release.version,
            note = release.note,
        }
    end
    return result
end

--- A source build starts from an empty install path. vfox removes the directory of
--- a failed install and clears an interrupted one before it runs again, so a Python
--- already in the path was unpacked from an archive. Building over it would replace
--- it without a word, so the build stops and says how to recover.
local function ensurePyenvBranch()
    if pyenvBranch ~= "" then
        return
    end

    local headers = gitHubApiHeaders()
    local request = { url = PYENV_LATEST_RELEASE_URL, headers = headers }
    local release, reason, attempts = readIndex("pyenv index", request, isPyenvRelease)
    if release == nil and headers["Authorization"] ~= nil and string.find(reason or "", "Status: 401", 1, true) then
        print("Warning: GitHub rejected GITHUB_TOKEN or GH_TOKEN. Reading the pyenv release without it.")
        headers["Authorization"] = nil
        release, reason, attempts = readIndex("pyenv index", request, isPyenvRelease)
    end
    if release == nil then
        local detail = tostring(reason)
        if string.find(detail, "Status: 403", 1, true) or string.find(detail, "Status: 429", 1, true) then
            detail = detail .. ". Set GITHUB_TOKEN or GH_TOKEN to raise the GitHub API rate limit"
        end
        error("could not read the latest pyenv release" .. attemptsNote(attempts) .. ". " .. detail)
    end
    pyenvBranch = release.tag_name
end

local function uvBuildRejectUnpackedArchive(path, version)
    if pathExists(path .. "/bin/python") then
        error(
            "Python "
                .. version
                .. " is already in "
                .. path
                .. ", so the source build is not started. Run `vfox uninstall python@"
                .. version
                .. "` and install it again."
        )
    end
end

--- Whether the cloned python-build lists a definition for version. A failed
--- listing is reported separately, so it is not mistaken for an unknown version.
local function pythonBuildListsVersion(pythonBuildPath, version)
    local handle, openErr = io.popen(shellQuote(pythonBuildPath) .. " --definitions 2>/dev/null")
    if not handle then
        return nil, openErr
    end
    local listed = false
    local readOk, readErr = pcall(function()
        while true do
            local line, lineErr = handle:read("*l")
            if line == nil then
                if lineErr ~= nil then
                    error(lineErr)
                end
                break
            end
            if line == version then
                listed = true
            end
        end
    end)
    local closeOk, exitCode = pcall(function()
        return handle:close()
    end)
    if not readOk then
        return nil, readErr
    end
    if not closeOk then
        return nil, exitCode
    end
    if exitCode ~= true and exitCode ~= 0 then
        return nil, "exit code " .. tostring(exitCode)
    end
    return listed
end

function linuxCompile(ctx)
    local sdkInfo = ctx.sdkInfo["python"]
    local path = sdkInfo.path
    local version = sdkInfo.version
    uvBuildRejectUnpackedArchive(path, version)
    ensurePyenvBranch()
    local pyenv_url = "https://github.com/pyenv/pyenv.git"
    local dest_pyenv_path = ctx.rootPath .. "/pyenv"
    local branch = ""
    if pyenvBranch ~= "" then
        branch = "--branch " .. shellQuote(pyenvBranch) .. " "
    end
    local status = os.execute(
        "git -c advice.detachedHead=false clone --depth 1 "
            .. branch
            .. shellQuote(pyenv_url)
            .. " "
            .. shellQuote(dest_pyenv_path)
    )
    if status ~= 0 then
        error("git clone failed")
    end
    local pyenv_build_path = dest_pyenv_path .. "/plugins/python-build/bin/python-build"
    local listed, listErr = pythonBuildListsVersion(pyenv_build_path, version)
    if listed == nil then
        error("could not read python-build's version list: " .. tostring(listErr))
    end
    if not listed then
        error(
            "Python "
                .. version
                .. " is not a version python-build can build. Run `vfox search python` to list the available versions."
        )
    end
    local definition_path = dest_pyenv_path .. "/plugins/python-build/share/python-build/" .. version
    print("Building python ...")
    -- Pass the definition inside the clone. With a bare version, python-build
    -- runs a file of that name in the current directory instead.
    -- The install root can be relative. python-build finds the pyenv patches of the
    -- version only through an absolute path.
    local definition_argument = shellQuote(definition_path)
    if definition_path:sub(1, 1) ~= "/" then
        definition_argument = '"$PWD"/' .. definition_argument
    end
    status = os.execute(shellQuote(pyenv_build_path) .. " " .. definition_argument .. " " .. shellQuote(path))
    if status ~= 0 then
        -- python-build only shows the tail of its log, which is ensurepip's
        -- traceback. The usual cause is a build dependency that is not installed:
        -- without the zlib headers the build has no zlib module, so ensurepip
        -- cannot read pip's wheel (issue #550).
        error(
            "python build failed. A missing build dependency is the usual cause, for example "
                .. "zlib1g-dev or libssl-dev on Debian and Ubuntu. The packages for your system are in "
                .. "https://github.com/version-fox/vfox-python/blob/main/docs/platforms.md"
        )
    end
    print("Build python success!")

    -- Fix shebang lines in Python scripts after successful build
    fixShebangLines(path)

    print("Cleaning up ...")
    status = os.execute("rm -rf " .. shellQuote(dest_pyenv_path))
    if status ~= 0 then
        error("remove build tool failed")
    end
end

--- Whether PreInstall returned a uv-build archive for this install. PreInstall sets
--- the note of that package to "uv-build: <version>", and vfox passes the note on to
--- PostInstall in sdkInfo, so PostInstall needs no second request to the index.
function uvBuildNoteArchive(ctx)
    local sdkInfo = ctx.sdkInfo["python"]
    return sdkInfo ~= nil and string.match(sdkInfo.note or "", "^uv%-build") ~= nil
end

function uvBuildInstall(ctx)
    local sdkInfo = ctx.sdkInfo["python"]
    local path = sdkInfo.path
    local version = sdkInfo.version

    if not ctx.rootPath or ctx.rootPath == "" then
        error("vfox root path is required for uv-build installation")
    end
    if not startsWithPath(path, ctx.rootPath) then
        error("Install path is outside the expected vfox root path: " .. path)
    end

    local extractedPath = resolvePythonInstallPath(path, version)
    if not pathExists(extractedPath .. "/bin/python") and not pathExists(extractedPath .. "\\python.exe") then
        error("Extracted uv-build archive does not contain a Python executable at expected location: " .. extractedPath)
    end

    if OS_TYPE ~= "windows" then
        fixShebangLines(extractedPath)
    else
        ensureWindowsUvBuildPip(extractedPath)
        -- uv-build archives only have python.exe and pythonw.exe. Create the
        -- python3 aliases the python.org routes get, so python3 runs this version.
        createPythonAliases(extractedPath, version)
    end

    print("Install Python uv-build success!")
end

--- The python.org installer for the running Windows architecture: the EXE when
--- python.org publishes one, otherwise the MSI. Returns nil when it publishes
--- neither, so PreInstall can stop before any download starts.
function findWindowsInstaller(version)
    local archType = normalizeWindowsArchType()
    local exeArchSuffix = ""
    local msiArchSuffix = ""
    if archType ~= "386" then
        exeArchSuffix = "-" .. archType
        msiArchSuffix = "." .. archType
    end

    -- try get exe file
    local url = DOWNLOAD_SOURCE.EXE:format(version, version, exeArchSuffix)
    local resp, err = http.head({
        url = url,
        headers = REQUEST_HEADERS,
    })
    if err == nil and resp.status_code == 200 then
        return url
    end

    -- try get msi file
    local url = DOWNLOAD_SOURCE.MSI:format(version, version, msiArchSuffix)
    local resp, err = http.head({
        url = url,
        headers = REQUEST_HEADERS,
    })
    if err == nil and resp.status_code == 200 then
        return url
    end
    print("url:\t" .. url)
    return nil
end

function getReleaseForWindows(version)
    local url = findWindowsInstaller(version)
    if url == nil then
        error("No available installer found for current version")
    end
    return url
end

function fixHeaders()
    REQUEST_HEADERS["User-Agent"] = "vfox v" .. RUNTIME.version
end

-- The FTP index includes source-only security releases. The Windows download
-- page lists actual installers, so one request can filter by host architecture.
function parseWindowsVersions()
    fixHeaders()
    local url = "https://www.python.org/downloads/windows/"
    local resp, err = http.get({ url = url, headers = REQUEST_HEADERS })
    if err ~= nil or resp == nil then
        error("Failed to list Windows Python installers: " .. tostring(err or "empty response"))
    end
    if resp.status_code ~= 200 then
        error("Failed to list Windows Python installers: HTTP " .. tostring(resp.status_code))
    end
    local arch = normalizeWindowsArchType()
    if arch ~= "amd64" and arch ~= "386" and arch ~= "arm64" then
        error("Unsupported Windows Python architecture: " .. tostring(arch))
    end
    local result, seen = {}, {}
    html.parse(resp.body):find("a"):each(function(_, selection)
        local href = selection:attr("href") or ""
        local filename = href:match("([^/]+)$") or ""
        local version = filename:match("^python%-(%d+%.%d+%.%d+)") or filename:match("^python%-(%d+%.%d+)")
        if not version then
            return
        end
        local exeSuffix = arch == "386" and "" or "-" .. arch
        local msiSuffix = arch == "386" and "" or "." .. arch
        if
            filename ~= "python-" .. version .. exeSuffix .. ".exe"
            and filename ~= "python-" .. version .. msiSuffix .. ".msi"
        then
            return
        end
        if compare_versions(version, "2.5.0") >= 0 and not seen[version] then
            seen[version] = true
            table.insert(result, { version = version, note = "" })
        end
    end)
    table.sort(result, function(a, b)
        return compare_versions(a.version, b.version) > 0
    end)
    if #result == 0 then
        error("No Windows Python installers found for " .. arch .. " at " .. url)
    end
    return result
end

function parseVersion()
    fixHeaders()

    local resp, err = http.get({
        url = PYTHON_URL,
        headers = REQUEST_HEADERS,
    })
    if err ~= nil or resp == nil or resp.status_code ~= 200 then
        local detail = err or (resp and resp.status_code) or "empty response"
        error("paring release info failed. " .. tostring(detail))
    end
    local result = {}
    html.parse(resp.body):find("a"):each(function(i, selection)
        local href = selection:attr("href") or ""
        local sn = string.match(href, "^%d")
        local es = string.match(href, "/$")
        if sn and es then
            local vn = string.sub(href, 1, -2)
            if RUNTIME.osType == "windows" then
                if compare_versions(vn, "2.5.0") >= 0 then
                    table.insert(result, {
                        version = string.sub(href, 1, -2),
                        note = "",
                    })
                end
            else
                table.insert(result, {
                    version = vn,
                    note = "",
                })
            end
        end
    end)
    table.sort(result, function(a, b)
        return compare_versions(a.version, b.version) > 0
    end)
    return result
end

function compare_versions(v1, v2)
    local graal1 = parseGraalPyVersion(v1)
    local graal2 = parseGraalPyVersion(v2)
    if graal1 and graal2 then
        local releaseOrder = python_version.compare(graal1.release, graal2.release)
        if releaseOrder ~= 0 then
            return releaseOrder
        end
        if graal1.pythonMinor and graal2.pythonMinor then
            local minorOrder = python_version.compare(graal1.pythonMinor, graal2.pythonMinor)
            if minorOrder ~= 0 then
                return minorOrder
            end
        elseif graal1.pythonMinor ~= graal2.pythonMinor then
            return graal1.pythonMinor and 1 or -1
        end
        if graal1.community ~= graal2.community then
            return graal1.community and 1 or -1
        end
        return v1 > v2 and 1 or (v1 < v2 and -1 or 0)
    end

    local pypy1 = v1:match("^pypy(%d+%.%d+)%-")
    local pypy2 = v2:match("^pypy(%d+%.%d+)%-")
    if pypy1 and pypy2 then
        local pythonOrder = python_version.compare(pypy1, pypy2)
        if pythonOrder ~= 0 then
            return pythonOrder
        end
        -- Once the language release matches, compare the PyPy implementation release too.
        return python_version.compare(v1, v2)
    end

    -- Other named pyenv entries (GraalPy, Stackless, etc.) must not compare as if
    -- their implementation prefix were a Python release number.
    if not v1:match("^%d") or not v2:match("^%d") then
        return python_version.compare(v1, v2)
    end

    local v1_parts = {}
    for part in string.gmatch(v1, "[^.]+") do
        table.insert(v1_parts, tonumber(part))
    end

    local v2_parts = {}
    for part in string.gmatch(v2, "[^.]+") do
        table.insert(v2_parts, tonumber(part))
    end

    for i = 1, math.max(#v1_parts, #v2_parts) do
        local v1_part = v1_parts[i] or 0
        local v2_part = v2_parts[i] or 0
        if v1_part > v2_part then
            return 1
        elseif v1_part < v2_part then
            return -1
        end
    end

    return 0
end

local function pyenvVersionNote(version)
    if version:match("^graalpy") or version:match("^graalpython") then
        return graalPyNote(version)
    end
    return ""
end

--- Sorts CPython items ({ version = ... }) newest first, by
--- python_version.order_available: a build whose final release is not listed
--- yet comes after every final release. An item whose version does not start
--- with a digit, such as a GraalPy or PyPy name, keeps its place after the
--- CPython releases, in its original order.
local function sortNewestFirst(items)
    local releases, others = {}, {}
    for _, item in ipairs(items) do
        if string.match(item.version, "^%d") then
            table.insert(releases, item)
        else
            table.insert(others, item)
        end
    end
    python_version.order_available(releases)
    for _, item in ipairs(others) do
        table.insert(releases, item)
    end
    return releases
end

--- The part of an error message that points at a token when the GitHub API refused a
--- request with 403 or 429, the answers of its rate limit.
local function gitHubRateLimitNote(reason)
    if string.find(reason, "Status: 403", 1, true) or string.find(reason, "Status: 429", 1, true) then
        return ". Set GITHUB_TOKEN or GH_TOKEN to raise the GitHub API rate limit"
    end
    return ""
end

--- The names pyenv can build: the files of plugins/python-build/share/python-build at
--- the latest pyenv release. The tag is kept for the source build, which clones pyenv
--- at it. Either request is retried like any index and then raises. The list is public,
--- so when GitHub answers 401 to a request with a token, such as an expired one or one
--- meant for GitHub Enterprise, both requests are sent again without it.
local function getPyenvVersions()
    local headers = gitHubApiHeaders()
    local request = { url = PYENV_LATEST_RELEASE_URL, headers = headers }
    local release, reason, attempts = readIndex("pyenv index", request, isPyenvRelease)
    if release == nil and headers["Authorization"] ~= nil and string.find(reason or "", "Status: 401", 1, true) then
        print("Warning: GitHub rejected GITHUB_TOKEN or GH_TOKEN. Reading the pyenv list without it.")
        headers["Authorization"] = nil
        release, reason, attempts = readIndex("pyenv index", request, isPyenvRelease)
    end
    if release == nil then
        error("parsing release info failed" .. attemptsNote(attempts) .. ". " .. reason .. gitHubRateLimitNote(reason))
    end

    local tree
    tree, reason, attempts = readIndex("pyenv definitions", {
        url = string.format(PYENV_DEFINITIONS_URL, release.tag_name),
        headers = headers,
    }, isPyenvDefinitions)
    if tree == nil and headers["Authorization"] ~= nil and string.find(reason or "", "Status: 401", 1, true) then
        print("Warning: GitHub rejected GITHUB_TOKEN or GH_TOKEN. Reading the pyenv list without it.")
        headers["Authorization"] = nil
        tree, reason, attempts = readIndex("pyenv definitions", {
            url = string.format(PYENV_DEFINITIONS_URL, release.tag_name),
            headers = headers,
        }, isPyenvDefinitions)
    end
    if tree == nil then
        error(
            "reading the pyenv definitions failed"
                .. attemptsNote(attempts)
                .. ". "
                .. reason
                .. gitHubRateLimitNote(reason)
        )
    end

    pyenvBranch = release.tag_name
    local versions = {}
    for _, entry in ipairs(tree.tree) do
        -- The directory also holds patches/, a tree; every definition is a file.
        if type(entry) == "table" and entry.type == "blob" and type(entry.path) == "string" then
            table.insert(versions, entry.path)
        end
    end
    return versions
end

function parseVersionFromPyenv()
    local result = {}
    local versions = getPyenvVersions()

    local releases = {}
    local namedVersions = {}

    for _, version in ipairs(versions) do
        if string.match(version, "^%d") then
            table.insert(releases, { version = version, note = "" })
        else
            table.insert(namedVersions, version)
        end
    end

    table.sort(namedVersions, function(a, b)
        return compare_versions(a, b) > 0
    end)
    -- After the sort: compare_versions is not a consistent order across distributions, so
    -- leaving names out first would move the ones that stay.
    namedVersions = installableNames(namedVersions)

    result = sortNewestFirst(releases)
    for _, version in ipairs(namedVersions) do
        table.insert(result, {
            version = version,
            note = pyenvVersionNote(version),
        })
    end

    return result
end

function parseVersionFromUvBuild()
    local result = {}
    local seen = {}
    for _, build in ipairs(getUvBuilds()) do
        if isSupportedUvBuild(build) then
            local version = uvBuildVersion(build)
            if version and not seen[version] then
                table.insert(result, {
                    version = version,
                    note = "",
                })
                seen[version] = true
            end
        end
    end
    return sortNewestFirst(result)
end

--- The list for the default mode on Linux and macOS: every release the pyenv list
--- names, plus the CPython releases only the uv-build index lists. The source of
--- each install is chosen in PreInstall, so the list is the same whichever source
--- an install ends up using.
function parseVersionFromAuto()
    local okPyenv, pyenvList = pcall(parseVersionFromPyenv)
    local okUv, uvList = pcall(parseVersionFromUvBuild)
    if not okPyenv and not okUv then
        error("Could not list Python versions. pyenv: " .. tostring(pyenvList) .. "; uv-build: " .. tostring(uvList))
    end
    if not okPyenv then
        print("Warning: Could not list the pyenv versions: " .. tostring(pyenvList))
        pyenvList = {}
    end
    if not okUv then
        print("Warning: Could not list the uv-build versions: " .. tostring(uvList))
        uvList = {}
    end

    local releases = {}
    local seen = {}
    local function addRelease(version)
        if not seen[version] then
            seen[version] = true
            table.insert(releases, { version = version, note = "" })
        end
    end
    local named = {}
    for _, item in ipairs(uvList) do
        addRelease(item.version)
    end
    for _, item in ipairs(pyenvList) do
        if string.match(item.version, "^%d") then
            addRelease(item.version)
        else
            table.insert(named, item)
        end
    end

    local result = sortNewestFirst(releases)
    for _, item in ipairs(named) do
        table.insert(result, item)
    end
    return result
end

-- Fix shebang lines in Python scripts that point to temporary directories
function fixShebangLines(installPath)
    return fixShebangForVersion(installPath, nil)
end

--- Lists the files find reports under dir, or returns nil and a reason when find fails.
--- io.popen drops stderr, so it is merged into stdout. Listed files start with dir;
--- any other line is a message from find, and the first one goes into the reason.
local function findFiles(dir, tests)
    local handle, popenErr = io.popen("find " .. shellQuote(dir) .. " " .. tests .. " 2>&1")
    if not handle then
        return nil, popenErr or "could not start find"
    end
    local files = {}
    local message
    local prefix = dir .. "/"
    local readOk, readErr = pcall(function()
        while true do
            local line, lineErr = handle:read("*l")
            if line == nil then
                if lineErr ~= nil then
                    error(lineErr)
                end
                break
            end
            if line:sub(1, #prefix) == prefix then
                files[#files + 1] = line
            elseif line ~= "" and message == nil then
                message = line
            end
        end
    end)
    local closeOk, exitCode = pcall(function()
        return handle:close()
    end)
    if not readOk then
        return nil, readErr
    end
    if not closeOk then
        return nil, exitCode
    end
    if exitCode ~= 0 and exitCode ~= true then
        local reason = "find exited with " .. tostring(exitCode)
        if message ~= nil then
            reason = reason .. ": " .. message
        end
        return nil, reason
    end
    return files
end

-- Fix shebang lines for a specific Python version installation
function fixShebangForVersion(installPath, version)
    local versionInfo = version and (" for version " .. version) or ""
    print("Fixing shebang lines in Python scripts" .. versionInfo .. "...")

    local binPath = installPath .. "/bin"
    local pythonExecutable = installPath .. "/bin/python"

    -- Check if bin directory exists
    local binDirCheck = io.open(binPath, "r")
    if not binDirCheck then
        print("No bin directory found at " .. binPath .. ", skipping shebang fix")
        return false, 0
    end
    binDirCheck:close()

    -- -perm -100 is the owner execute bit, which both GNU find and BSD find
    -- accept. GNU find rejects -perm +111, and BSD find does not document /mode.
    local files, findErr = findFiles(binPath, "-type f -perm -100")
    if files == nil then
        print("Warning: could not scan bin directory " .. binPath .. ", skipping shebang fix: " .. tostring(findErr))
        return false, 0
    end
    if #files == 0 then
        local allFiles, allErr = findFiles(binPath, "-type f")
        if allFiles and #allFiles > 0 then
            print("Warning: no executable files found in " .. binPath .. ", skipping shebang fix")
            return false, 0
        elseif allFiles == nil then
            print("Warning: could not scan bin directory " .. binPath .. ", skipping shebang fix: " .. tostring(allErr))
            return false, 0
        end
    end

    local fixedCount = 0
    local checkedCount = 0

    -- Process each executable file
    for _, filePath in ipairs(files) do
        checkedCount = checkedCount + 1
        -- Check if it's a Python script by examining the first line
        local file = io.open(filePath, "r")
        if file then
            local firstLine = file:read("*l")
            file:close()

            -- Check if it has a shebang line pointing to a temporary directory
            if firstLine and firstLine:match("^#!/.*%.version%-fox/temp/[^/]+/") then
                local filename = filePath:match("([^/]+)$")
                print("Fixing shebang in: " .. filename)
                if fixSingleShebang(filePath, pythonExecutable) then
                    fixedCount = fixedCount + 1
                end
            end
        end
    end

    print(
        "Shebang fix completed"
            .. versionInfo
            .. ". Checked "
            .. checkedCount
            .. " files, fixed "
            .. fixedCount
            .. " files."
    )
    return true, fixedCount
end

-- Fix shebang line in a single file
function fixSingleShebang(filePath, newPythonPath)
    -- Read the entire file
    local file = io.open(filePath, "r")
    if not file then
        print("Warning: Could not open file for reading: " .. filePath)
        return false
    end

    local content = file:read("*all")
    file:close()

    if not content or content == "" then
        print("Warning: File is empty: " .. filePath)
        return false
    end

    -- Replace the shebang line - match any path containing .version-fox/temp/
    local newContent, replacements = content:gsub("^#!/[^\n]*%.version%-fox/temp/[^/]+/[^\n]*", "#!" .. newPythonPath)

    if replacements == 0 then
        -- No replacement made, file might not have the problematic shebang
        return false
    end

    -- Create backup of original file
    local backupPath = filePath .. ".bak"
    local backupFile = io.open(backupPath, "w")
    if backupFile then
        backupFile:write(content)
        backupFile:close()
    end

    -- Write the file back
    local file = io.open(filePath, "w")
    if not file then
        print("Warning: Could not open file for writing: " .. filePath)
        return false
    end

    file:write(newContent)
    file:close()

    -- Preserve executable permissions
    local chmodResult = os.execute("chmod +x " .. shellQuote(filePath))
    if chmodResult ~= 0 then
        print("Warning: Could not set executable permissions on: " .. filePath)
    end

    -- Remove backup file if everything succeeded
    os.remove(backupPath)

    return true
end

-- Check Python installation health and return detailed status
function checkPythonHealth(installPath, version)
    local versionInfo = version and (" " .. version) or ""
    print("Checking Python" .. versionInfo .. " installation health...")

    local binPath = installPath .. "/bin"
    local pythonExecutable = installPath .. "/bin/python"

    local healthReport = {
        installPath = installPath,
        version = version,
        binPath = binPath,
        pythonExecutable = pythonExecutable,
        binDirExists = false,
        pythonExists = false,
        scriptsChecked = {},
        problemsFound = {},
        overallHealth = "unknown",
    }

    -- Check if bin directory exists
    local binDirCheck = io.open(binPath, "r")
    if not binDirCheck then
        healthReport.overallHealth = "critical"
        table.insert(healthReport.problemsFound, "Bin directory not found: " .. binPath)
        return healthReport
    end
    binDirCheck:close()
    healthReport.binDirExists = true

    -- Check if Python executable exists
    local pythonCheck = io.open(pythonExecutable, "r")
    if not pythonCheck then
        healthReport.overallHealth = "critical"
        table.insert(healthReport.problemsFound, "Python executable not found: " .. pythonExecutable)
        return healthReport
    end
    pythonCheck:close()
    healthReport.pythonExists = true

    -- Check critical Python scripts
    local criticalScripts = { "pip", "pip3", "easy_install" }
    local problemCount = 0

    for _, scriptName in ipairs(criticalScripts) do
        local scriptPath = binPath .. "/" .. scriptName
        local scriptInfo = {
            name = scriptName,
            path = scriptPath,
            exists = false,
            executable = false,
            shebangOk = false,
            shebangLine = "",
        }

        -- Check if script exists
        local scriptFile = io.open(scriptPath, "r")
        if scriptFile then
            scriptInfo.exists = true
            local firstLine = scriptFile:read("*l")
            scriptFile:close()

            if firstLine then
                scriptInfo.shebangLine = firstLine
                -- Check if shebang points to temporary directory
                if firstLine:match("^#!/.*%.version%-fox/temp/[^/]+/") then
                    scriptInfo.shebangOk = false
                    problemCount = problemCount + 1
                    table.insert(healthReport.problemsFound, scriptName .. " has problematic shebang: " .. firstLine)
                else
                    scriptInfo.shebangOk = true
                end
            end

            -- Check if script is executable
            local execCheck = os.execute("test -x " .. shellQuote(scriptPath) .. " 2>/dev/null")
            scriptInfo.executable = (execCheck == 0)
            if not scriptInfo.executable then
                problemCount = problemCount + 1
                table.insert(healthReport.problemsFound, scriptName .. " is not executable")
            end
        else
            table.insert(healthReport.problemsFound, scriptName .. " not found")
        end

        table.insert(healthReport.scriptsChecked, scriptInfo)
    end

    -- Determine overall health
    if problemCount == 0 then
        healthReport.overallHealth = "healthy"
    elseif problemCount <= 2 then
        healthReport.overallHealth = "warning"
    else
        healthReport.overallHealth = "critical"
    end

    return healthReport
end

-- Fix shebang issues for all installed Python versions
function fixAllPythonVersions(sdkCachePath)
    print("Starting batch fix for all Python installations...")

    if not sdkCachePath then
        print("Error: SDK cache path not provided")
        return false
    end

    local pythonCachePath = sdkCachePath .. "/python"

    -- Check if Python cache directory exists
    local pythonCacheCheck = io.open(pythonCachePath, "r")
    if not pythonCacheCheck then
        print("No Python installations found at: " .. pythonCachePath)
        return false
    end
    pythonCacheCheck:close()

    -- Find all Python version directories
    local findCmd = "find " .. pythonCachePath .. " -maxdepth 1 -type d -name 'v-*' 2>/dev/null"
    local findResult = io.popen(findCmd)
    if not findResult then
        print("Could not scan Python installations directory")
        return false
    end

    local totalFixed = 0
    local versionsProcessed = 0

    for versionPath in findResult:lines() do
        if versionPath and versionPath ~= "" then
            local version = versionPath:match("v%-(.+)$")
            if version then
                versionsProcessed = versionsProcessed + 1
                print("\n--- Processing Python " .. version .. " ---")

                -- Check health first
                local healthReport = checkPythonHealth(versionPath, version)

                if healthReport.overallHealth == "healthy" then
                    print("Python " .. version .. " is healthy, skipping")
                else
                    print("Python " .. version .. " has " .. #healthReport.problemsFound .. " issues, fixing...")
                    local success, fixedCount = fixShebangForVersion(versionPath, version)
                    if success then
                        totalFixed = totalFixed + fixedCount
                    end
                end
            end
        end
    end

    findResult:close()

    print("\n=== Batch Fix Summary ===")
    print("Versions processed: " .. versionsProcessed)
    print("Total files fixed: " .. totalFixed)
    print("Batch fix completed!")

    return true
end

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

local command = {}

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(value)
    local chunks, result = {}, {}
    for i = 1, #value, 3 do
        local a, b, c = value:byte(i, i + 2)
        local number = a * 65536 + (b or 0) * 256 + (c or 0)
        local first = math.floor(number / 262144) + 1
        local second = math.floor(number / 4096) % 64 + 1
        local third = math.floor(number / 64) % 64 + 1
        local fourth = number % 64 + 1
        result[#result + 1] = alphabet:sub(first, first)
            .. alphabet:sub(second, second)
            .. (b and alphabet:sub(third, third) or "=")
            .. (c and alphabet:sub(fourth, fourth) or "=")
        -- GopherLua runs out of registry space when one table holds a whole long script.
        if #result >= 256 then
            chunks[#chunks + 1] = table.concat(result)
            result = {}
        end
    end
    chunks[#chunks + 1] = table.concat(result)
    return table.concat(chunks)
end

-- Encode UTF-8 values separately so even non-ASCII paths produce an ASCII
-- PowerShell script, without exposing arguments to either shell's parser.
local function literal(value)
    if value:find("[\r\n%z]") then
        error("Windows command argument contains a control character")
    end
    return "([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('" .. base64(value) .. "')))"
end

local function powershell(script)
    script = "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; " .. script
    -- GopherLua launches cmd.exe /c, which reinterprets a quoted -Command.
    -- -EncodedCommand takes UTF-16LE base64 with no quotes or metacharacters.
    local utf16 = script:gsub(".", function(char)
        assert(char:byte() < 128, "PowerShell script must contain only ASCII")
        return char .. "\0"
    end)
    return "powershell -NoProfile -NonInteractive -EncodedCommand " .. base64(utf16)
end

function command.native(program, args)
    local parts = { "&", literal(program) }
    for _, arg in ipairs(args) do
        table.insert(parts, literal(arg))
    end
    return powershell(table.concat(parts, " ") .. "; exit $LASTEXITCODE")
end

--- Runs a Python interpreter with its output written to files, prints that
--- output, and exits with the interpreter's exit code. A failing ensurepip on
--- an old CPython release printed nothing through the PowerShell host, so a
--- failure also prints what the start and the install root looked like.
function command.pythonLogged(program, args)
    local arguments = {}
    for _, arg in ipairs(args) do
        table.insert(arguments, literal(arg))
    end
    local script = "$program = "
        .. literal(program)
        .. "; $arguments = @("
        .. table.concat(arguments, ", ")
        .. [[);
$root = Split-Path -Parent $program;
$out = [IO.Path]::GetTempFileName();
$err = [IO.Path]::GetTempFileName();
$exitCode = 1;
try {
    $process = Start-Process -FilePath $program -ArgumentList $arguments -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out -RedirectStandardError $err;
    $exitCode = $process.ExitCode;
} catch {
    Write-Output ('Could not start the interpreter: ' + $_.Exception.Message);
} finally {
    Get-Content -LiteralPath $out | ForEach-Object { Write-Output $_ };
    Get-Content -LiteralPath $err | ForEach-Object { Write-Output $_ };
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue;
    if ($exitCode -ne 0) {
        Write-Output ('Interpreter exit code: ' + $exitCode);
        if ($exitCode -eq -1073741515) {
            Write-Output 'Missing DLL (0xC0000135): old CPython releases need the Visual C++ runtime they were built with, such as VC++ 2010 (msvcr100.dll) for 3.4.';
        }
        Write-Output ('Interpreter present: ' + (Test-Path -LiteralPath $program));
        if (Test-Path -LiteralPath $root) {
            Get-ChildItem -LiteralPath $root -File | Where-Object { $_.Extension -in '.exe', '.dll' } | ForEach-Object { Write-Output ('  ' + $_.Name) };
        }
    }
}; exit $exitCode]]
    return powershell(script)
end

function command.msi(file, path)
    local function argument(value)
        if value:find('"', 1, true) then
            error("Windows installer path contains an invalid quote")
        end
        -- A backslash immediately before the closing native quote is escaped.
        return '"' .. value:gsub("(\\+)$", "%1%1") .. '"'
    end
    local args = "/quiet /a " .. argument(file) .. " TargetDir=" .. argument(path)
    if path:find("%", 1, true) then
        -- Windows Installer expands percent variables during FileCopy even
        -- when TARGETDIR contains the literal path. Install through a temporary
        -- junction, keeping the real SDK directory in its final location.
        local script = "$target = "
            .. literal(path)
            .. [[;
$temp = [IO.Path]::GetTempPath();
if ($temp.Contains('%')) {
    throw 'Python MSI installation requires a TEMP directory without percent signs';
}
if (-not [IO.Directory]::Exists($target)) {
    throw 'Python MSI junction target directory does not exist';
}
$alias = [IO.Path]::Combine($temp, 'vfox-python-msi-' + [Guid]::NewGuid().ToString('N'));
$created = $false;
$exitCode = 1;
try {
    New-Item -ItemType Junction -Path $alias -Target $target | Out-Null;
    $created = $true;
    $arguments = ]]
            .. literal("/quiet /a " .. argument(file) .. " TargetDir=")
            .. [[ + [char]34 + $alias + [char]34;
    $process = Start-Process -FilePath msiexec.exe -Wait -PassThru -ArgumentList $arguments;
    $exitCode = $process.ExitCode;
} finally {
    if ($created) {
        [IO.Directory]::Delete($alias);
    }
}; exit $exitCode]]
        return powershell(script)
    end
    return powershell(
        "$process = Start-Process -FilePath msiexec.exe -Wait -PassThru -ArgumentList "
            .. literal(args)
            .. "; exit $process.ExitCode"
    )
end

-- python.org never signed the installers of these three releases. The values are the SHA-256 of
-- the files it publishes, whose MD5 is the one on the release pages.
command.unsignedInstallers = {
    ["python-2.5.msi"] = "a229aad91b0db396222d255f07312483d904aa3155c249a39152489d29158084",
    ["python-2.5.amd64.msi"] = "3619c635ebd56461696cc5e3dfaa26617cae20a2fa8af026dbafe3f5e7e66ea7",
    ["python-2.5.1.msi"] = "02cdb49aae617b87ebe17f7c56d7644a132ea1ea6f190474d5fc5e99947713c5",
    ["python-2.5.1.amd64.msi"] = "1575f0c7d4cbe47e9fc5840e9ade4992d76d1de36ef8e9ecb566e26911d1f6b3",
    ["python-2.5.2.msi"] = "ce1ce6ff8d382497dc32cc47fe109c37844fe7c1c2a3d55f140d84a308c34cc1",
    ["python-2.5.2.amd64.msi"] = "72ef962efd02b177763228f9eea12e0ff61314555b0b35703e6312108b9cb082",
}

-- Exits with 0 only when the file is the python.org installer of this version and architecture
-- ("amd64", "arm64" or "386"). Anything else, including a check that cannot run, prints the
-- reason and exits with 1. The file needs a valid Authenticode signature by the Python Software
-- Foundation, and the signed content must name the version and architecture, because an older
-- installer is signed as well. For the few files that were never signed, sha256 is compared
-- instead.
function command.verifyInstaller(path, version, arch, sha256)
    local bits = ({ amd64 = "64-bit", arm64 = "ARM64", ["386"] = "32-bit" })[arch]
    assert(bits ~= nil, "unknown installer architecture: " .. tostring(arch))
    local values = "$path = "
        .. literal(path)
        .. "; $product = "
        .. literal("Python " .. version)
        .. "; $bits = "
        .. literal(bits)
        .. "; $sha256 = "
        .. literal(sha256 or "")
        .. ";"
    -- vfox started from PowerShell 7 passes on a PSModulePath whose Security module Windows
    -- PowerShell 5.1 cannot load, so only the modules of the running PowerShell are used.
    -- The subject is matched from its start: CN, at most one plain OU, then O. .NET quotes
    -- values that contain separators, so no other field can imitate this prefix.
    -- An EXE names itself in its version resource, "Python 3.12.10 (64-bit)". An MSI does so in
    -- its summary: property 3 is the subject, "Python 2.7.18 (64-bit)" or, for 32-bit and some
    -- early releases, "Python 2.7.18", and property 7 starts with the platform.
    return powershell(values .. [[
try {
    $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules');
    if ($sha256) {
        $actual = (Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash;
        if ($actual -ne $sha256) {
            throw ('SHA-256 is ' + $actual);
        }
        exit 0;
    }
    $signature = Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $path;
    $status = [string]$signature.Status;
    $subject = [string]$signature.SignerCertificate.Subject;
    if ($status -cne 'Valid') {
        throw ('signature status ' + $status + ': ' + $signature.StatusMessage);
    }
    if ($subject -cnotmatch '^CN=Python Software Foundation, (OU=[^",=+]+, )?O=Python Software Foundation, ') {
        throw ('unexpected signer: ' + $subject);
    }
    if ([IO.Path]::GetExtension($path) -eq '.msi') {
        $get = [Reflection.BindingFlags]::GetProperty;
        $installer = New-Object -ComObject WindowsInstaller.Installer;
        $summary = [__ComObject].InvokeMember('SummaryInformation', $get, $null, $installer, @($path, 0));
        $title = [string][__ComObject].InvokeMember('Property', $get, $null, $summary, @(3));
        $platform = ([string][__ComObject].InvokeMember('Property', $get, $null, $summary, @(7))).Split(';')[0];
        $names = @{ 'x64' = '64-bit'; 'Intel' = '32-bit' };
        $found = ($title -creplace ' \(64[- ]bit\)$', '') + ' (' + $names[$platform] + ')';
    } else {
        $found = [string][Diagnostics.FileVersionInfo]::GetVersionInfo($path).ProductName;
    }
    $expected = $product + ' (' + $bits + ')';
    if ($found -cne $expected) {
        throw ('expected ' + $expected + ', the file is ' + $found);
    }
} catch {
    Write-Output ('Installer check failed: ' + $_.Exception.Message);
    exit 1;
}; exit 0]])
end

-- Not an MSI filename: confirms the complete listing reached its final step,
-- even when a Lua 5.1 pipe close reports only that the child was reaped.
command.filesComplete = "__VFOX_PYTHON_MSI_LIST_COMPLETE__"

function command.files(path)
    return powershell(
        "try { Get-ChildItem -LiteralPath "
            .. literal(path)
            .. " -Filter '*.msi' -File -ErrorAction Stop | ForEach-Object { $_.Name }; "
            .. "Write-Output '"
            .. command.filesComplete
            .. "' } catch { exit 1 }; exit 0"
    )
end

function command.copy(source, target)
    return powershell("Copy-Item -LiteralPath " .. literal(source) .. " -Destination " .. literal(target) .. " -Force")
end

-- Registry values and paths are passed as UTF-8 base64 literals. The .NET
-- Registry API avoids PowerShell provider wildcard and default-value syntax.
-- PEP 514 puts the install path and the executable values under the
-- InstallPath subkey; the other values stay on the tag key.
function command.registrySet(subkey, installPath, tagValues, installValues)
    local lines = {
        "$base = [Microsoft.Win32.Registry]::CurrentUser;",
        "$key = $base.CreateSubKey(" .. literal(subkey) .. ");",
        "if ($null -eq $key) { throw 'Could not create the Python launcher registry key' };",
        "try {",
    }
    for _, item in ipairs(tagValues) do
        lines[#lines + 1] = "    $key.SetValue("
            .. literal(item.name)
            .. ", "
            .. literal(item.value)
            .. ", [Microsoft.Win32.RegistryValueKind]::String);"
    end
    lines[#lines + 1] = "    $install = $key.CreateSubKey(" .. literal("InstallPath") .. ");"
    lines[#lines + 1] = "    if ($null -eq $install) { throw 'Could not create the InstallPath registry key' };"
    lines[#lines + 1] = "    try {"
    lines[#lines + 1] = "        $install.SetValue('', "
        .. literal(installPath)
        .. ", [Microsoft.Win32.RegistryValueKind]::String);"
    for _, item in ipairs(installValues) do
        lines[#lines + 1] = "        $install.SetValue("
            .. literal(item.name)
            .. ", "
            .. literal(item.value)
            .. ", [Microsoft.Win32.RegistryValueKind]::String);"
    end
    lines[#lines + 1] = "    } finally {"
    lines[#lines + 1] = "        $install.Close();"
    lines[#lines + 1] = "    }"
    lines[#lines + 1] = "} finally {"
    lines[#lines + 1] = "    $key.Close();"
    lines[#lines + 1] = "}"
    lines[#lines + 1] = "exit 0"
    return powershell(table.concat(lines, "\n"))
end

function command.registryDeleteIfOwned(subkey, expectedPath)
    local lines = {
        "$base = [Microsoft.Win32.Registry]::CurrentUser;",
        "$key = $base.OpenSubKey(" .. literal(subkey) .. ");",
        "if ($null -eq $key) { exit 0 };",
        "$managed = $key.GetValue('VfoxManaged');",
        "$installPath = $null;",
        "$install = $key.OpenSubKey('InstallPath');",
        "if ($null -ne $install) {",
        "    $installPath = $install.GetValue('');",
        "    $install.Close();",
        "}",
        "if ([string]::IsNullOrEmpty($installPath)) { $installPath = $key.GetValue('') };",
        "$key.Close();",
        "if ($managed -ne '1') { exit 0 };",
        "if ([string]::IsNullOrEmpty($installPath)) { exit 0 };",
        "if ([string]::Compare($installPath, " .. literal(expectedPath) .. ", $true) -ne 0) { exit 0 };",
        "$base.DeleteSubKeyTree(" .. literal(subkey) .. ", $false);",
        "$company = $base.OpenSubKey('Software\\Python\\VersionFox');",
        "if ($null -ne $company) {",
        "    $hasChildren = $company.SubKeyCount -gt 0;",
        "    $company.Close();",
        "    if (-not $hasChildren) { $base.DeleteSubKey('Software\\Python\\VersionFox', $false) }",
        "}",
        "exit 0",
    }
    return powershell(table.concat(lines, "\n"))
end

function command.removeTree(path)
    return powershell(
        "if (Test-Path -LiteralPath "
            .. literal(path)
            .. ") { Remove-Item -LiteralPath "
            .. literal(path)
            .. " -Recurse -Force }"
    )
end

-- Unpacks a cabinet into a folder with expand.exe, which ships with Windows. Run
-- the System32 copy by full path: under Git Bash, PATH puts GNU expand first and
-- it rejects -F:*. The argument is passed as a value, so PowerShell does not
-- expand the wildcard.
function command.expand(cabinetPath, folderPath)
    local systemRoot = os.getenv("SystemRoot")
    if systemRoot == nil or systemRoot == "" then
        systemRoot = "C:\\Windows"
    end
    systemRoot = systemRoot:gsub("[\\/]+$", "")
    return command.native(systemRoot .. "\\System32\\expand.exe", { "-F:*", cabinetPath, folderPath })
end

-- Creates a folder and any missing parents.
function command.makeDirectory(path)
    return powershell("New-Item -ItemType Directory -Force -Path " .. literal(path) .. " | Out-Null")
end

return command

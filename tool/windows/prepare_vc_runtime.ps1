# Called by ISPP for BOTH brands and local/CI packaging. No application build.
[CmdletBinding()]
param([string]$Root, [string]$Bundle, [switch]$DownloadOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'vc_runtime.ps1')

function Write-XbRuntimePolicy([string]$Directory, $Config) {
    # Both checkers use the same runner-selected policy, never the build host.
    $minimum = ConvertTo-XbVersion $Config.minimumVersion
    if ($Config.architecture -cnotin @('x64', 'arm64') -or $null -eq $minimum -or
        $minimum.Major -ne 14 -or $minimum.Minor -gt 65535 -or
        $minimum.Build -gt 65535 -or $minimum.Revision -gt 65535) {
        throw 'Invalid native VC runtime policy'
    }
    $Config | ConvertTo-Json | Set-Content (Join-Path $Directory 'vc_runtime.json') -Encoding UTF8
    @(
        '#define XbVcArch "' + $Config.architecture + '"'
        '#define XbVcMinimum "' + $minimum.ToString(4) + '"'
    ) | Set-Content (Join-Path $Directory 'vc_runtime_policy.iss') -Encoding ASCII
}

function Test-XbCompilerPolicy([string]$BuildDirectory, $Config) {
    $files = @(Get-ChildItem -LiteralPath (Join-Path $BuildDirectory 'CMakeFiles') -Filter CMakeCXXCompiler.cmake -Recurse -File)
    if ($files.Count -ne 1) { throw 'Missing or ambiguous CMake compiler inventory; use a clean Windows build directory' }
    # CMake writes UTF-8. PowerShell 5.1 otherwise assumes ANSI without a BOM,
    # corrupting non-ASCII compiler paths before deriving the Redist directory.
    $text = Get-Content -LiteralPath $files[0].FullName -Raw -Encoding UTF8
    if ($text -notmatch 'set\(CMAKE_CXX_COMPILER_ID "MSVC"\)' -or
        $text -notmatch 'set\(CMAKE_CXX_COMPILER_VERSION "(\d+\.\d+)\.\d+(?:\.\d+)?"\)') {
        throw 'Unrecognized Windows compiler; review VC runtime policy before packaging'
    }
    if ($Matches[1] -ne $Config.validatedCompilerFamily) {
        throw 'MSVC family changed; review minimumVersion and bundled runtime before packaging'
    }
    if ($text -notmatch 'set\(CMAKE_CXX_COMPILER "([^"\r\n]+)"\)') { throw 'Missing actual compiler path' }
    $compiler = $Matches[1].Replace('\', '/')
    $architecture = [regex]::Escape($Config.architecture)
    if ($compiler -notmatch ('^(.*)/Tools/MSVC/[^/]+/bin/Host[^/]+/' + $architecture + '/cl\.exe$')) {
        throw 'MSVC compiler target does not match the application architecture'
    }
    Assert-XbToolchainRuntime (Join-Path $Matches[1] 'Redist/MSVC') $Config
}

function Assert-XbToolchainRuntime([string]$Directory, $Config) {
    $family = '14.' + $Config.validatedCompilerFamily.Split('.')[1]
    $dlls = @(Get-ChildItem -Path (Join-Path $Directory ($family + '.*/' + $Config.architecture + '/Microsoft.VC*.CRT/msvcp140.dll')) -File)
    if ($dlls.Count -eq 0) { throw 'Missing MSVC redistributable inventory; cannot validate minimum runtime' }
    foreach ($dll in $dlls) {
        $version = Get-XbFileVersion $dll.FullName
        if ($version.Major -ne 14 -or $version.Minor -ne [int]$family.Split('.')[1] -or
            $version -gt [version]$Config.minimumVersion) {
            throw 'Toolchain redistributable exceeds approved minimum; review policy before packaging'
        }
    }
}

function Test-XbBundleArchitecture([string]$Path) {
    $runners = @('FlClash.exe','OmoFly.exe','Daishu.exe') | Where-Object { Test-Path -LiteralPath (Join-Path $Path $_) -PathType Leaf }
    if (@($runners).Count -ne 1) { throw 'Expected exactly one branded Windows runner' }
    $stream = [IO.File]::OpenRead((Join-Path $Path @($runners)[0]))
    $reader = New-Object IO.BinaryReader($stream)
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Not a PE executable' }
        $stream.Position = 0x3c; $offset = $reader.ReadInt32()
        if ($offset -lt 64 -or $offset -gt ($stream.Length - 6)) { throw 'Invalid PE offset' }
        $stream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) { throw 'Not a PE executable' }
        switch ($reader.ReadUInt16()) {
            0x8664 { return 'x64' }
            0xaa64 { return 'arm64' }
            default { throw 'Unsupported Windows runner architecture' }
        }
    } finally { $reader.Dispose(); $stream.Dispose() }
}

function Assert-XbMicrosoftPayload([string]$Path, $Config) {
    if (!(Test-XbPayloadHash $Path $Config)) { throw 'VC runtime size/hash mismatch' }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
        throw 'VC runtime must have a valid Microsoft Authenticode signature'
    }
    $version = Get-XbFileVersion $Path
    if ($version -ne [version]$Config.bundledVersion) { throw 'VC runtime file version mismatch' }
}

function Save-XbRuntimePayload([string]$Destination, $Config) {
    if (!(Test-XbPayloadHash $Destination $Config)) {
        $partial = $Destination + '.' + [guid]::NewGuid().ToString('N') + '.partial.exe'
        try {
            for ($attempt = 1; $attempt -le 3; $attempt++) {
                try {
                    Invoke-WebRequest -Uri $Config.url -OutFile $partial -UseBasicParsing -TimeoutSec 60 | Out-Null
                    break
                } catch {
                    $responseProperty = $_.Exception.PSObject.Properties['Response']
                    if ($null -ne $responseProperty -and $null -ne $responseProperty.Value) {
                        $status = [int]$responseProperty.Value.StatusCode
                        if ($status -ne 408 -and $status -ne 429 -and ($status -lt 500 -or $status -gt 599)) { throw }
                    }
                    if ($attempt -eq 3) { throw }
                    Start-Sleep -Seconds (5 * $attempt)
                }
            }
            # An invalid download is NOT retried as if it were a network failure.
            Assert-XbMicrosoftPayload $partial $Config
            Move-Item -LiteralPath $partial -Destination $Destination -Force
        } finally { Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue }
    }
    Assert-XbMicrosoftPayload $Destination $Config
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') { throw 'Packaging requires Windows Authenticode verification' }
        $Root = [IO.Path]::GetFullPath($Root)
        $config = Read-XbRuntimeConfig (Join-Path $Root 'tool/windows/vc_runtime.json')
        if (!$DownloadOnly) {
            $architecture = Test-XbBundleArchitecture $Bundle
            $config = Read-XbRuntimeConfig (Join-Path $Root 'tool/windows/vc_runtime.json') $architecture
            Test-XbCompilerPolicy (Join-Path $Root ('build/windows/' + $config.architecture)) $config
        }
        $directory = Join-Path $Root 'build/windows-prerequisites'
        [IO.Directory]::CreateDirectory($directory) | Out-Null
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Save-XbRuntimePayload (Join-Path $directory 'vc_redist.x64.exe') $config
        if (!$DownloadOnly) {
            # Use the inbox .NET Framework compiler. The cleanup helper itself
            # has no dependency on the VC runtime or the installed client.
            $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
            $helper = Join-Path $directory 'xb_proxy_cleanup.exe'
            & $compiler /nologo /target:exe /platform:anycpu "/out:$helper" (Join-Path $PSScriptRoot 'InstallerProxyCleanup.cs')
            if ($LASTEXITCODE -ne 0) { throw 'Cannot build installer proxy cleanup helper' }
            # This pinned Microsoft X64 redistributable contains both ARM64 and
            # X64 runtimes. The installer policy targets the actual runner, not
            # the build host or the redistributable bootstrapper's architecture.
            Write-XbRuntimePolicy $directory $config
        }
        Write-Output "VC runtime verified: bundled $($config.bundledVersion), minimum $($config.minimumVersion)"
        exit 0
    } catch {
        Write-Error $_ -ErrorAction Continue
        exit 1
    }
}

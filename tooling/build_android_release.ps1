#Requires -Version 5.1

<#
.SYNOPSIS
Builds an obfuscated Android release with separate Dart symbols and all supported ABIs.

.DESCRIPTION
Apk produces three split APKs with the existing version code and compressed native
libraries. UniversalApk produces one universal APK containing all three ABIs with
compressed native libraries. AppBundle produces one bundle for device-specific store
delivery with uncompressed native libraries. Dart obfuscation is enabled and symbols
remain outside build so flutter clean does not remove them. Retain this exact symbol
folder to recover readable release stack traces with flutter symbolize.

.PARAMETER Format
Apk (default), UniversalApk, or AppBundle. All three include ARM 32-bit, ARM 64-bit,
and x86-64.

.PARAMETER DartDefineFromFile
Optional configuration path forwarded to Flutter. The helper does not read
its contents. Relative paths are resolved from the caller's directory.

.PARAMETER NoPub
Skips Flutter's dependency resolution when dependencies are already prepared.

.PARAMETER RequireSigning
Fails the build if android/key.properties is missing or incomplete instead of
building unsigned release artifacts with a warning.

.EXAMPLE
.\tooling\build_android_release.ps1 -NoPub

.EXAMPLE
.\tooling\build_android_release.ps1 -Format UniversalApk -NoPub

.EXAMPLE
.\tooling\build_android_release.ps1 -Format AppBundle -DartDefineFromFile C:\config\release.json -NoPub
#>

[CmdletBinding()]
param(
    [ValidateSet('Apk', 'UniversalApk', 'AppBundle')]
    [string]$Format = 'Apk',
    [string]$DartDefineFromFile,
    [switch]$NoPub,
    [switch]$RequireSigning
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$originalLocation = Get-Location
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath
# An invocation through the project's junction must still build at its target.
$projectDirectory = Get-Item -LiteralPath $projectRoot -Force
if (($projectDirectory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
    $targets = @($projectDirectory.Target)
    if ($targets.Count -ne 1) {
        throw 'Could not resolve the physical project directory.'
    }
    $projectRoot = (Resolve-Path -LiteralPath $targets[0]).ProviderPath
}

$definePath = $null
if (-not [string]::IsNullOrWhiteSpace($DartDefineFromFile)) {
    $definePath = if ([System.IO.Path]::IsPathRooted($DartDefineFromFile)) {
        $DartDefineFromFile
    } else {
        Join-Path $originalLocation.Path $DartDefineFromFile
    }
    $definePath = [System.IO.Path]::GetFullPath($definePath)
    if (-not (Test-Path -LiteralPath $definePath -PathType Leaf)) {
        throw "Dart define file not found: $definePath"
    }
}

$keyPropertiesPath = Join-Path $projectRoot 'android\key.properties'
$hasReleaseSigning = $false
if (Test-Path -LiteralPath $keyPropertiesPath -PathType Leaf) {
    $signingKeys = @{}
    foreach ($line in Get-Content -LiteralPath $keyPropertiesPath) {
        if ($line -match '^\s*([^#=]+?)\s*=\s*(.*)$') {
            $signingKeys[$Matches[1].Trim()] = $Matches[2].Trim()
        }
    }
    $hasReleaseSigning =
        $signingKeys.ContainsKey('keyAlias') -and -not [string]::IsNullOrWhiteSpace($signingKeys['keyAlias']) -and
        $signingKeys.ContainsKey('keyPassword') -and -not [string]::IsNullOrWhiteSpace($signingKeys['keyPassword']) -and
        $signingKeys.ContainsKey('storeFile') -and -not [string]::IsNullOrWhiteSpace($signingKeys['storeFile']) -and
        $signingKeys.ContainsKey('storePassword') -and -not [string]::IsNullOrWhiteSpace($signingKeys['storePassword'])
    if (-not $hasReleaseSigning) {
        $signingMessage = "Release signing config at '$keyPropertiesPath' is incomplete (requires keyAlias, keyPassword, storeFile, storePassword). Release outputs will be unsigned."
        if ($RequireSigning) { throw $signingMessage }
        Write-Warning $signingMessage
    }
} else {
    $signingMessage = "Release signing config not found at '$keyPropertiesPath'. Release outputs will be unsigned unless android/key.properties is configured."
    if ($RequireSigning) { throw $signingMessage }
    Write-Warning $signingMessage
}

$symbolRoot = $null
$symbolDirectory = $null
$createdSymbolRoot = $false
$createdSymbolDirectory = $false
$buildSucceeded = $false

try {
    $flutterCommand = (Get-Command flutter -CommandType Application -ErrorAction Stop |
        Select-Object -First 1).Source
    Set-Location -LiteralPath $projectRoot

    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
    $symbolName = '{0}-{1}-{2}' -f $stamp, $Format.ToLowerInvariant(), [Guid]::NewGuid().ToString('N')
    $symbolRoot = Join-Path $projectRoot 'artifacts\android-symbols'
    if (-not (Test-Path -LiteralPath $symbolRoot)) {
        $null = New-Item -ItemType Directory -Path $symbolRoot
        $createdSymbolRoot = $true
    }
    $symbolDirectory = Join-Path $symbolRoot $symbolName
    # No -Force: an existing symbol directory must never be overwritten.
    $null = New-Item -ItemType Directory -Path $symbolDirectory
    $createdSymbolDirectory = $true

    $buildArguments = @('build')
    if ($Format -eq 'Apk') {
        $buildArguments += @(
            'apk',
            '--split-per-abi',
            '-P', 'force-version-code-ignoring-abi=true',
            '-P', 'compressNativeLibs=true'
        )
        $outputPaths = @(
            'build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk',
            'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk',
            'build\app\outputs\flutter-apk\app-x86_64-release.apk'
        )
    } elseif ($Format -eq 'UniversalApk') {
        $buildArguments += @(
            'apk',
            '-P', 'compressNativeLibs=true'
        )
        $outputPaths = @('build\app\outputs\flutter-apk\app-release.apk')
    } else {
        $buildArguments += @(
            'appbundle',
            '-P', 'compressNativeLibs=false'
        )
        $outputPaths = @('build\app\outputs\bundle\release\app-release.aab')
    }
    $buildArguments += @(
        '--release',
        '--obfuscate',
        '--target-platform=android-arm,android-arm64,android-x64',
        ('--split-debug-info=' + $symbolDirectory)
    )
    if ($NoPub) { $buildArguments += '--no-pub' }
    if ($null -ne $definePath) { $buildArguments += ('--dart-define-from-file=' + $definePath) }

    Write-Host "Building Android $Format release. Dart symbols: $symbolDirectory"
    & $flutterCommand @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Android release build failed with exit code $LASTEXITCODE."
    }

    foreach ($outputPath in $outputPaths) {
        $file = Get-Item -LiteralPath (Join-Path $projectRoot $outputPath)
        Write-Host ('{0:N2} MiB ({1:N0} bytes)  {2}' -f ($file.Length / 1MB), $file.Length, $file.FullName)
    }
    if (-not $hasReleaseSigning) {
        Write-Warning "Built UNSIGNED $Format artifact(s) because release signing is not configured at '$keyPropertiesPath'."
    }
    Write-Host "Retain Dart symbols: $symbolDirectory"
    $buildSucceeded = $true
} finally {
    try {
        Set-Location -LiteralPath $originalLocation.Path
    } finally {
        if (-not $buildSucceeded) {
            if ($createdSymbolDirectory -and $null -ne $symbolDirectory -and
                (Test-Path -LiteralPath $symbolDirectory) -and
                @(Get-ChildItem -LiteralPath $symbolDirectory -Force).Count -eq 0) {
                Remove-Item -LiteralPath $symbolDirectory -Force
            }
            if ($createdSymbolRoot -and $null -ne $symbolRoot -and
                (Test-Path -LiteralPath $symbolRoot) -and
                @(Get-ChildItem -LiteralPath $symbolRoot -Force).Count -eq 0) {
                Remove-Item -LiteralPath $symbolRoot -Force
            }
        }
    }
}

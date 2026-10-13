#Requires -Version 5.1

<#
.SYNOPSIS
Builds an Android release with separate Dart symbols and all supported ABIs.

.DESCRIPTION
Apk produces three APKs with the existing version code. AppBundle produces
one bundle for device-specific store delivery. Dart symbols remain outside
build so flutter clean does not remove them. Retain this exact symbol folder
to recover readable release stack traces with flutter symbolize.

.PARAMETER Format
Apk (default) or AppBundle. Both include ARM 32-bit, ARM 64-bit, and x86-64.

.PARAMETER DartDefineFromFile
Optional configuration path forwarded to Flutter. The helper does not read
its contents. Relative paths are resolved from the caller's directory.

.PARAMETER NoPub
Skips Flutter's dependency resolution when dependencies are already prepared.

.EXAMPLE
.\tooling\build_android_release.ps1 -NoPub

.EXAMPLE
.\tooling\build_android_release.ps1 -Format AppBundle -DartDefineFromFile C:\config\release.json -NoPub
#>

[CmdletBinding()]
param(
    [ValidateSet('Apk', 'AppBundle')]
    [string]$Format = 'Apk',
    [string]$DartDefineFromFile,
    [switch]$NoPub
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
}

try {
    $flutterCommand = (Get-Command flutter -CommandType Application -ErrorAction Stop |
        Select-Object -First 1).Source
    Set-Location -LiteralPath $projectRoot

    $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ')
    $symbolName = '{0}-{1}-{2}' -f $stamp, $Format.ToLowerInvariant(), [Guid]::NewGuid().ToString('N')
    $symbolRoot = Join-Path $projectRoot 'artifacts\android-symbols'
    if (-not (Test-Path -LiteralPath $symbolRoot)) {
        $null = New-Item -ItemType Directory -Path $symbolRoot
    }
    $symbolDirectory = Join-Path $symbolRoot $symbolName
    # No -Force: an existing symbol directory must never be overwritten.
    $null = New-Item -ItemType Directory -Path $symbolDirectory

    $buildArguments = @('build')
    if ($Format -eq 'Apk') {
        $buildArguments += @('apk', '--split-per-abi', '-P', 'force-version-code-ignoring-abi=true')
        $outputPaths = @(
            'build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk',
            'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk',
            'build\app\outputs\flutter-apk\app-x86_64-release.apk'
        )
    } else {
        $buildArguments += 'appbundle'
        $outputPaths = @('build\app\outputs\bundle\release\app-release.aab')
    }
    $buildArguments += @(
        '--release',
        '--target-platform=android-arm,android-arm64,android-x64',
        ('--split-debug-info=' + $symbolDirectory)
    )
    if ($NoPub) { $buildArguments += '--no-pub' }
    if ($null -ne $definePath) { $buildArguments += ('--dart-define-from-file=' + $definePath) }

    Write-Host "Building Android $Format release. Dart symbols: $symbolDirectory"
    & $flutterCommand @buildArguments
    if ($LASTEXITCODE -ne 0) {
        throw "Android release build failed with exit code $LASTEXITCODE. Symbol directory: $symbolDirectory"
    }

    foreach ($outputPath in $outputPaths) {
        $file = Get-Item -LiteralPath (Join-Path $projectRoot $outputPath)
        Write-Host ('{0:N2} MiB ({1:N0} bytes)  {2}' -f ($file.Length / 1MB), $file.Length, $file.FullName)
    }
    Write-Host "Retain Dart symbols: $symbolDirectory"
} finally {
    Set-Location -LiteralPath $originalLocation.Path
}

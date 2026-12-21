#Requires -Version 5.1

<#
.SYNOPSIS
Verifies Sabari's Nest on Windows.

.DESCRIPTION
Runs dependency resolution, formatting checks, analysis, tests, and builds.
Checks use the physical project directory so native assets have a writable
canonical destination. Tests use an alias for launch arguments; Windows
CMake uses a short temporary drive with a workspace subdirectory.
Only aliases and temporary files created here are removed. Build verification
starts with flutter clean to discard generated caches from earlier aliases.
The package configuration from dependency resolution is restored before exit.

.PARAMETER SkipBuilds
Runs dependency resolution and Dart checks without platform builds.
#>

[CmdletBinding()]
param(
    [switch]$SkipBuilds
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-ProjectJunction {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$ExpectedTarget
    )

    $item = Get-Item -LiteralPath $Path -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 -or
        $item.LinkType -ne 'Junction') {
        return $false
    }
    $targets = @($item.Target)
    if ($targets.Count -ne 1) {
        return $false
    }
    $actualTarget = [System.IO.Path]::GetFullPath($targets[0]).TrimEnd('\')
    return $actualTarget -ieq $ExpectedTarget
}

function Invoke-VerificationStep {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    Write-Host "Checking: $Label"
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Label failed with exit code $LASTEXITCODE."
    }
}

function Get-SubstMappings {
    $mappings = @{}
    $output = & subst.exe
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not inspect temporary drive mappings.'
    }
    foreach ($line in @($output)) {
        if ($line -match '^([A-Za-z]):\\: => (.+)$') {
            $mappings[$Matches[1].ToUpperInvariant()] =
                [System.IO.Path]::GetFullPath($Matches[2]).TrimEnd('\')
        }
    }
    return $mappings
}

if ([System.Environment]::OSVersion.Platform -ne [System.PlatformID]::Win32NT) {
    throw 'This verification script requires Windows. Use the platform commands in README.md on other hosts.'
}

# Resolve from the script, so callers do not need to start in the project.
$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath.TrimEnd('\')
$originalLocation = Get-Location
$temporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')
$junctionContainer = Join-Path $temporaryRoot ('sabari-flutter-check-' + [Guid]::NewGuid().ToString('N'))
$junctionPath = Join-Path $junctionContainer 'workspace'
$packagePathScript = Join-Path $junctionContainer 'package_root.dart'
$packageConfigPath = Join-Path $projectRoot '.dart_tool\package_config.json'
$packageConfigBackup = $null
$createdContainer = $false
$createdJunction = $false
$createdPackageScript = $false
$driveLetter = $null
$createdDrive = $false

try {
    $null = Get-Command flutter -ErrorAction Stop
    $null = Get-Command dart -ErrorAction Stop

    if ($junctionPath.Contains("'")) {
        throw 'The Windows temporary directory also contains an apostrophe. Choose a temporary directory without apostrophes before running verification.'
    }
    if (-not [System.IO.Path]::GetFullPath($junctionContainer).StartsWith(
        $temporaryRoot + '\', [System.StringComparison]::OrdinalIgnoreCase
    )) {
        throw 'The temporary verification directory is outside the expected location.'
    }

    if (-not (Test-Path -LiteralPath $junctionContainer)) {
        $null = New-Item -ItemType Directory -Path $junctionContainer
        $createdContainer = $true
    }
    $containerItem = Get-Item -LiteralPath $junctionContainer -Force
    if (($containerItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'The temporary verification container must be a normal directory.'
    }

    if (-not (Test-Path -LiteralPath $junctionPath)) {
        $null = New-Item -ItemType Junction -Path $junctionPath -Target $projectRoot
        $createdJunction = $true
    }
    if (-not (Test-ProjectJunction $junctionPath $projectRoot)) {
        throw 'The verification junction does not point to this exact project.'
    }

    Set-Location -LiteralPath $projectRoot
    if (-not $SkipBuilds) {
        Invoke-VerificationStep 'generated build caches' 'flutter' @('clean')
    }
    Invoke-VerificationStep 'dependencies' 'flutter' @('pub', 'get')
    Invoke-VerificationStep 'formatting' 'dart' @('format', '--output=none', '--set-exit-if-changed', 'lib', 'test', 'hook/build.dart')
    Invoke-VerificationStep 'analysis' 'flutter' @('analyze', '--no-pub')

    # This file is generated metadata. Dart produces the same encoded URI that
    # Flutter's native-asset builder uses for the physical project directory.
    $dartSource = @'
import 'dart:convert';
import 'dart:io';

void main(List<String> arguments) {
  final file = File('.dart_tool/package_config.json');
  final config = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final packages = config['packages'] as List<dynamic>;
  final package = packages.singleWhere(
    (dynamic value) => value['name'] == 'hostel_admin',
  ) as Map<String, dynamic>;
  package['rootUri'] = arguments.contains('--relative')
      ? '../'
      : Directory.current.uri.toString();
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config) + '\n');
}
'@
    [System.IO.File]::WriteAllText(
        $packagePathScript, $dartSource, (New-Object System.Text.UTF8Encoding($false))
    )
    $createdPackageScript = $true
    $packageConfigBackup = [System.IO.File]::ReadAllBytes($packageConfigPath)
    Invoke-VerificationStep 'native package paths' 'dart' @($packagePathScript)
    $aliasPackages = Join-Path $junctionPath '.dart_tool\package_config.json'
    $aliasTests = Join-Path $junctionPath 'test'
    Invoke-VerificationStep 'tests' 'flutter' @(('--packages=' + $aliasPackages), 'test', '--no-pub', $aliasTests)

    if (-not $SkipBuilds) {
        Invoke-VerificationStep 'Android debug APK' 'flutter' @('build', 'apk', '--debug', '--no-pub')
        Invoke-VerificationStep 'web release' 'flutter' @('build', 'web', '--no-pub')

        $mappings = Get-SubstMappings
        foreach ($letter in @($mappings.Keys)) {
            if ($mappings[$letter] -ieq $junctionContainer) {
                $driveLetter = $letter
                break
            }
        }
        if ($null -eq $driveLetter) {
            $occupied = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object {
                $_.Name.Substring(0, 1).ToUpperInvariant()
            }) + @($mappings.Keys)
            foreach ($candidate in 'ZYXWVUTSRQPONMLKJIHGFED'.ToCharArray()) {
                $letter = $candidate.ToString()
                if ($occupied -notcontains $letter) {
                    $driveLetter = $letter
                    break
                }
            }
            if ($null -eq $driveLetter) {
                throw 'No free temporary drive is available for the Windows build.'
            }
            & subst.exe ($driveLetter + ':') $junctionContainer
            if ($LASTEXITCODE -ne 0) {
                throw 'Could not create the temporary Windows build drive.'
            }
            $createdDrive = $true
        }
        $mappings = Get-SubstMappings
        if (-not $mappings.ContainsKey($driveLetter) -or
            $mappings[$driveLetter] -ine $junctionContainer) {
            throw 'The temporary drive does not point to this exact verification container.'
        }
        # Let native hooks resolve the package from the Windows build alias.
        Invoke-VerificationStep 'Windows package paths' 'dart' @($packagePathScript, '--relative')
        # A subdirectory avoids the trailing drive-root slash in CMake quotes.
        Set-Location -LiteralPath ($driveLetter + ':\workspace')
        Invoke-VerificationStep 'Windows debug' 'flutter' @('build', 'windows', '--debug', '--no-pub')
    }

    Write-Host 'Verification completed successfully.'
} finally {
    try {
        try {
            Set-Location -LiteralPath $originalLocation.Path
        } finally {
            if ($null -ne $packageConfigBackup) {
                [System.IO.File]::WriteAllBytes($packageConfigPath, $packageConfigBackup)
            }
        }
    } finally {
        try {
            if ($createdDrive) {
                try {
                    $mappings = Get-SubstMappings
                    if ($mappings.ContainsKey($driveLetter) -and
                        $mappings[$driveLetter] -ieq $junctionContainer) {
                        & subst.exe ($driveLetter + ':') '/D'
                        if ($LASTEXITCODE -ne 0) {
                            Write-Warning 'Could not remove the temporary verification drive.'
                        }
                    } else {
                        Write-Warning 'The temporary drive mapping changed during the run; it was left untouched.'
                    }
                } catch {
                    Write-Warning ('Could not clean up the temporary verification drive: ' + $_.Exception.Message)
                }
            }
        } finally {
            try {
                if ($createdPackageScript -and (Test-Path -LiteralPath $packagePathScript)) {
                    $item = Get-Item -LiteralPath $packagePathScript -Force
                    if (-not $item.PSIsContainer -and
                        ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                        [System.IO.File]::Delete($packagePathScript)
                    }
                }
            } finally {
                try {
                    if ($createdJunction -and (Test-Path -LiteralPath $junctionPath)) {
                        if (Test-ProjectJunction $junctionPath $projectRoot) {
                            # The nonrecursive overload removes the junction, not its target.
                            [System.IO.Directory]::Delete($junctionPath, $false)
                        } else {
                            Write-Warning 'The verification junction changed during the run; it was left untouched.'
                        }
                    }
                } finally {
                    if ($createdContainer -and (Test-Path -LiteralPath $junctionContainer)) {
                        $containerItem = Get-Item -LiteralPath $junctionContainer -Force
                        if (($containerItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0 -and
                            @(Get-ChildItem -LiteralPath $junctionContainer -Force).Count -eq 0) {
                            [System.IO.Directory]::Delete($junctionContainer, $false)
                        }
                    }
                }
            }
        }
    }
}

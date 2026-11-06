#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-SubstMappings {
    $mappings = @{}
    foreach ($line in @(& subst.exe)) {
        if ($line -match '^([A-Za-z]):\\: => (.+)$') {
            $mappings[$Matches[1].ToUpperInvariant()] = [System.IO.Path]::GetFullPath($Matches[2]).TrimEnd('\')
        }
    }
    if ($LASTEXITCODE -ne 0) { throw 'Could not inspect temporary drive mappings.' }
    return $mappings
}

function Test-ProjectJunction([string]$Path, [string]$ExpectedTarget) {
    $item = Get-Item -LiteralPath $Path -Force
    $targets = @($item.Target)
    return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -and
        $item.LinkType -eq 'Junction' -and $targets.Count -eq 1 -and
        [System.IO.Path]::GetFullPath($targets[0]).TrimEnd('\') -ieq $ExpectedTarget)
}

$projectRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..')).TrimEnd('\')
$originalLocation = Get-Location
$temporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')
$container = Join-Path $temporaryRoot ('sabari-windows-update-' + [Guid]::NewGuid().ToString('N'))
$junction = Join-Path $container 'workspace'
$packageScript = Join-Path $container 'package_root.dart'
$createdContainer = $false
$createdJunction = $false
$createdDrive = $false
$createdScript = $false
$packageConfigChanged = $false
$driveLetter = $null
try {
    if (-not $container.StartsWith($temporaryRoot + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
        $container.Contains("'") -or (Test-Path -LiteralPath $container)) {
        throw 'Unexpected temporary verification path.'
    }
    $null = New-Item -ItemType Directory -Path $container
    $createdContainer = $true
    $null = New-Item -ItemType Junction -Path $junction -Target $projectRoot
    $createdJunction = $true
    if (-not (Test-ProjectJunction $junction $projectRoot)) { throw 'Unexpected junction target.' }
    $source = @'
import 'dart:convert';
import 'dart:io';
void main(List<String> arguments) {
  final file = File('.dart_tool/package_config.json');
  final config = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final packages = config['packages'] as List<dynamic>;
  final package = packages.singleWhere((dynamic value) => value['name'] == 'hostel_admin') as Map<String, dynamic>;
  package['rootUri'] = arguments.contains('--relative') ? '../' : Directory.current.uri.toString();
  file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(config) + '\n');
}
'@
    [System.IO.File]::WriteAllText($packageScript, $source, (New-Object System.Text.UTF8Encoding($false)))
    $createdScript = $true
    $mappings = Get-SubstMappings
    $occupied = @([System.IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }) + @($mappings.Keys)
    foreach ($candidate in 'ZYXWVUTSRQPONMLKJIHGFED'.ToCharArray()) {
        if ($occupied -notcontains $candidate.ToString()) { $driveLetter = $candidate.ToString(); break }
    }
    if ($null -eq $driveLetter) { throw 'No unused drive is available.' }
    & subst.exe ($driveLetter + ':') $container
    if ($LASTEXITCODE -ne 0) { throw 'Could not create temporary build drive.' }
    $createdDrive = $true
    $mappings = Get-SubstMappings
    if (-not $mappings.ContainsKey($driveLetter) -or $mappings[$driveLetter] -ine $container) {
        throw 'Unexpected temporary drive target.'
    }
    Set-Location -LiteralPath $projectRoot
    & dart $packageScript '--relative'
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare Windows package paths.' }
    $packageConfigChanged = $true
    Set-Location -LiteralPath ($driveLetter + ':\workspace')
    & flutter build windows --debug --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Windows debug build failed.' }
} finally {
    Set-Location -LiteralPath $projectRoot
    if ($packageConfigChanged -and $createdScript) {
        & dart $packageScript
        if ($LASTEXITCODE -ne 0) { Write-Warning 'Canonical package paths could not be restored.' }
    }
    Set-Location -LiteralPath $originalLocation.Path
    if ($createdDrive) {
        $mappings = Get-SubstMappings
        if ($mappings.ContainsKey($driveLetter) -and $mappings[$driveLetter] -ieq $container) {
            & subst.exe ($driveLetter + ':') '/D'
        }
    }
    if ($createdScript -and (Test-Path -LiteralPath $packageScript)) { [System.IO.File]::Delete($packageScript) }
    if ($createdJunction -and (Test-Path -LiteralPath $junction) -and (Test-ProjectJunction $junction $projectRoot)) {
        [System.IO.Directory]::Delete($junction, $false)
    }
    if ($createdContainer -and (Test-Path -LiteralPath $container) -and
        @(Get-ChildItem -LiteralPath $container -Force).Count -eq 0) { [System.IO.Directory]::Delete($container, $false) }
}

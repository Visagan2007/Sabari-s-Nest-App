#Requires -Version 5.1

<#
.SYNOPSIS
Builds the pure-Rust hostel_core WebAssembly bundle into web/pkg/.

.DESCRIPTION
Compiles rust/hostel_core for wasm32-unknown-unknown via wasm-pack using
a temporary apostrophe-free junction on Windows so cargo/wasm-bindgen
paths remain valid when the repository path contains an apostrophe.
Output goes to web/pkg/hostel_core.js and web/pkg/hostel_core_bg.wasm
(no-modules target matching frb_generated.dart's wasmBindgenName).

Uses stable Rust 1.100.0 without nightly -Z build-std or +atomics flags;
see Task 4 report for runtime COOP/COEP / WorkerPool notes.

.PARAMETER DebugBuild
Builds an unoptimized dev WASM bundle instead of --release.
#>

[CmdletBinding()]
param(
    [switch]$DebugBuild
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

$projectRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).ProviderPath.TrimEnd('\')
$temporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\')
$junctionPath = Join-Path $temporaryRoot ('sabari-wasm-build-' + [Guid]::NewGuid().ToString('N'))
$createdJunction = $false
$previousToolchain = $env:RUSTUP_TOOLCHAIN

try {
    $null = Get-Command wasm-pack -ErrorAction Stop
    $null = Get-Command rustup -ErrorAction Stop

    if ($junctionPath.Contains("'")) {
        throw 'The Windows temporary directory contains an apostrophe. Choose a TEMP directory without apostrophes before building WASM.'
    }

    $null = New-Item -ItemType Junction -Path $junctionPath -Target $projectRoot
    $createdJunction = $true
    if (-not (Test-ProjectJunction $junctionPath $projectRoot)) {
        throw 'The WASM build junction does not point to this exact project.'
    }

    $env:RUSTUP_TOOLCHAIN = '1.100.0'
    $argsList = @(
        'build',
        '-t', 'no-modules',
        '-d', (Join-Path $junctionPath 'web\pkg'),
        '--no-typescript',
        '--out-name', 'hostel_core'
    )
    if ($DebugBuild) {
        $argsList += '--dev'
    } else {
        $argsList += '--release'
    }
    $argsList += (Join-Path $junctionPath 'rust\hostel_core')

    Write-Host "Building hostel_core WASM bundle ($($argsList -join ' '))"
    & wasm-pack @argsList
    if ($LASTEXITCODE -ne 0) {
        throw "wasm-pack build failed with exit code $LASTEXITCODE."
    }

    $jsOut = Join-Path $projectRoot 'web\pkg\hostel_core.js'
    $wasmOut = Join-Path $projectRoot 'web\pkg\hostel_core_bg.wasm'
    foreach ($artifact in @($jsOut, $wasmOut)) {
        if (-not (Test-Path -LiteralPath $artifact)) {
            throw "Expected WASM artifact missing: $artifact"
        }
        $length = (Get-Item -LiteralPath $artifact).Length
        if ($length -le 0) {
            throw "Expected WASM artifact is empty: $artifact"
        }
        Write-Host ("Generated {0} ({1} bytes)" -f $artifact, $length)
    }
} finally {
    if ($null -eq $previousToolchain) {
        Remove-Item Env:RUSTUP_TOOLCHAIN -ErrorAction SilentlyContinue
    } else {
        $env:RUSTUP_TOOLCHAIN = $previousToolchain
    }
    if ($createdJunction -and (Test-Path -LiteralPath $junctionPath)) {
        if (Test-ProjectJunction $junctionPath $projectRoot) {
            [System.IO.Directory]::Delete($junctionPath, $false)
        } else {
            Write-Warning 'The WASM build junction changed during the run; it was left untouched.'
        }
    }
}

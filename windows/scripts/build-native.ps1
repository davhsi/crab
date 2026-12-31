# Builds TinyASR as a Windows DLL (cdylib) from the Rust crate and copies it to windows\native\<rid>\tinyasr.dll.
param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Rid = "win-x64",
    [switch]$SkipClone
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$Tiny = Join-Path $RepoRoot "vendor\tinyasr"

if (-not (Test-Path (Join-Path $Tiny "Cargo.toml"))) {
    if ($SkipClone) { throw "vendor\tinyasr is missing and -SkipClone was set." }
    Write-Host "[tinyasr] cloning https://github.com/dkaraush/tinyasr.git"
    New-Item -ItemType Directory -Force (Join-Path $RepoRoot "vendor") | Out-Null
    git clone --depth 1 https://github.com/dkaraush/tinyasr.git $Tiny
    if ($LASTEXITCODE -ne 0) { throw "git clone of tinyasr failed" }
}

# Upstream's Cargo.toml only declares rlib + staticlib. Add cdylib so Windows gets a tinyasr.dll.
$cargoToml = Join-Path $Tiny "Cargo.toml"
$toml = Get-Content -Raw $cargoToml
if ($toml -notmatch '"cdylib"') {
    $patched = $toml -replace 'crate-type\s*=\s*\["rlib",\s*"staticlib"\]', 'crate-type = ["rlib", "staticlib", "cdylib"]'
    if ($patched -eq $toml) { throw "Could not patch crate-type in vendor\tinyasr\Cargo.toml" }
    Set-Content -NoNewline -Path $cargoToml -Value $patched
    Write-Host "[tinyasr] enabled cdylib crate type"
}

$target = if ($Rid -eq "win-arm64") { "aarch64-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }
Write-Host "[tinyasr] cargo build --release --features c-api --target $target"
Push-Location $Tiny
try {
    cargo build --release --features c-api --target $target
    if ($LASTEXITCODE -ne 0) { throw "cargo build failed (exit $LASTEXITCODE)" }
} finally {
    Pop-Location
}

$built = Join-Path $Tiny "target\$target\release\tinyasr.dll"
if (-not (Test-Path $built)) { throw "Native library was not produced at $built" }
$outDir = Join-Path $RepoRoot "windows\native\$Rid"
New-Item -ItemType Directory -Force $outDir | Out-Null
Copy-Item -Force $built (Join-Path $outDir "tinyasr.dll")
Write-Host "[ok] tinyasr.dll -> $outDir"

# Also place a copy at vendor\tinyasr\target\release\tinyasr.dll, the development fallback the .NET
# resolver searches when the CLI or app is run without the native folder next to it.
$devDir = Join-Path $Tiny "target\release"
New-Item -ItemType Directory -Force $devDir | Out-Null
Copy-Item -Force $built (Join-Path $devDir "tinyasr.dll")
Write-Host "[ok] tinyasr.dll -> $devDir (dev fallback)"

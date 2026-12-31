# Publishes Crab for Windows as a self-contained single-file app, bundles the native TinyASR DLL and models,
# and writes dist\Crab-<version>-<rid>.zip with a matching .sha256 file.
param(
    [ValidateSet("win-x64", "win-arm64")]
    [string]$Rid = "win-x64",
    [string]$Version = "0.2.0",
    [switch]$SkipNative,
    [switch]$SkipPublish
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$NativeDll = Join-Path $RepoRoot "windows\native\$Rid\tinyasr.dll"

if (-not (Test-Path $NativeDll)) {
    if ($SkipNative) { throw "tinyasr.dll is missing at $NativeDll and -SkipNative was set." }
    & (Join-Path $PSScriptRoot "build-native.ps1") -Rid $Rid
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $NativeDll)) { throw "Native build did not produce $NativeDll" }
}

$Models = Join-Path $RepoRoot "models"
if (-not (Test-Path (Join-Path $Models "en-es-it-pt.tzf"))) {
    & (Join-Path $PSScriptRoot "fetch-models.ps1") -Dir $Models
}
foreach ($needed in @("en-es-it-pt.tzf", "silero_vad.onnx", "tinypar.tpar")) {
    if (-not (Test-Path (Join-Path $Models $needed))) { throw "Model file missing: $needed" }
}

$publishDir = Join-Path $RepoRoot "windows\publish\$Rid"
if (-not $SkipPublish) {
    if (Test-Path $publishDir) { Remove-Item -Recurse -Force $publishDir }
    Write-Host "[publish] Crab.App ($Rid, self-contained)"
    dotnet publish (Join-Path $RepoRoot "windows\Crab.App\Crab.App.csproj") -c Release -r $Rid `
        --self-contained true `
        -p:PublishSingleFile=true `
        -p:IncludeNativeLibrariesForSelfExtract=true `
        -p:EnableCompressionInSingleFile=true `
        "-p:DebugType=none" `
        "-p:DebugSymbols=false" `
        "-p:Version=$Version" `
        -o $publishDir
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }
}

if (-not (Test-Path (Join-Path $publishDir "Crab.exe"))) { throw "Published app not found in $publishDir" }

# Native library and model pack sit next to the executable so they are easy to see and replace.
Copy-Item -Force $NativeDll (Join-Path $publishDir "tinyasr.dll")
New-Item -ItemType Directory -Force (Join-Path $publishDir "models") | Out-Null
foreach ($file in @("en-es-it-pt.tzf", "silero_vad.onnx", "tinypar.tpar")) {
    Copy-Item -Force (Join-Path $Models $file) (Join-Path $publishDir "models\$file")
}
Copy-Item -Force (Join-Path $RepoRoot "LICENSE") $publishDir
Copy-Item -Force (Join-Path $RepoRoot "THIRD_PARTY_NOTICES.md") $publishDir
Copy-Item -Force (Join-Path $RepoRoot "README.md") $publishDir
Copy-Item -Force (Join-Path $RepoRoot "windows\README.md") (Join-Path $publishDir "README-WINDOWS.md")
# Remove files single-file publish left behind that would confuse users.
foreach ($extra in @("Crab.pdb", "Crab.deps.json", "Crab.runtimeconfig.json", "web.config")) {
    $path = Join-Path $publishDir $extra
    if (Test-Path $path) { Remove-Item -Force $path }
}

$dist = Join-Path $RepoRoot "dist"
New-Item -ItemType Directory -Force $dist | Out-Null
$zipName = "Crab-$Version-$Rid.zip"
$zip = Join-Path $dist $zipName
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $publishDir "*") -DestinationPath $zip -CompressionLevel Optimal
$hash = (Get-FileHash -Path $zip -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $zipName" | Set-Content -Path (Join-Path $dist "$zipName.sha256") -Encoding ASCII
Write-Host "[ok] $zip"
Write-Host "[sha256] $hash"

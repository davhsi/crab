# Downloads the default TinyASR language pack (English, Spanish, Italian, Portuguese) plus VAD and paragraph model.
# Everything is fetched once, verified to be gzip, unpacked locally, and then used fully offline.
param(
    [string]$Dir = ""
)

$ErrorActionPreference = "Stop"
if (-not $Dir) { $Dir = Join-Path $PSScriptRoot "..\..\models" }
New-Item -ItemType Directory -Force $Dir | Out-Null

$base = if ($env:TINYASR_MODEL_BASE) { $env:TINYASR_MODEL_BASE } else { "https://raw.githubusercontent.com/dkaraush/tinyasr/main/models" }
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

Add-Type -AssemblyName System.IO.Compression

foreach ($name in @("silero_vad.onnx", "tinypar.tpar", "tinylid.bin", "en-es-it-pt.tzf")) {
    $out = Join-Path $Dir $name
    if ((Test-Path $out) -and ((Get-Item $out).Length -gt 0)) {
        Write-Host "[ok] $name already present"
        continue
    }
    $gz = "$out.gz"
    $url = "$base/$name.gz"
    Write-Host "[get] $url"
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $gz
            break
        } catch {
            if ($attempt -eq 3) { throw "Failed to download $url : $($_.Exception.Message)" }
            Start-Sleep -Seconds 2
        }
    }
    $in = [IO.File]::OpenRead($gz)
    try {
        $outStream = [IO.File]::Create($out)
        try {
            $gzip = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
            try { $gzip.CopyTo($outStream) } finally { $gzip.Dispose() }
        } finally { $outStream.Dispose() }
    } finally { $in.Dispose() }
    Remove-Item -Force $gz -ErrorAction SilentlyContinue
    Write-Host "[ok] $name"
}

Write-Host "Models are ready in $Dir"
Get-ChildItem $Dir | Where-Object { $_.Name -in @("silero_vad.onnx", "tinypar.tpar", "tinylid.bin", "en-es-it-pt.tzf") } |
    ForEach-Object { "{0,8:N1} MB  {1}" -f ($_.Length / 1MB), $_.Name }

# Headless checks for the Windows port: gesture state machine, deterministic cleanup, AI guards and a real
# TinyASR transcription of a synthesized WAV. Run after `dotnet build windows\Crab.Cli\Crab.Cli.csproj -c Release`.
$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$cli = Join-Path $RepoRoot "windows\Crab.Cli\bin\Release\net8.0\Crab.Cli.dll"
$models = Join-Path $RepoRoot "models"

if (-not (Test-Path $cli)) { throw "CLI not built: $cli" }

function Invoke-Cli {
    param([string[]]$CliArgs)
    # The CLI writes progress to stderr. Windows PowerShell 5.1 turns redirected native stderr into error
    # records, which would trip $ErrorActionPreference = "Stop", so relax it just around the native call.
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $lines = & dotnet $cli @CliArgs 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    return [pscustomobject]@{ Code = $code; Output = ($lines -join "`n") }
}

function Assert-Contains {
    param([string]$Text, [string]$Needle, [string]$Label)
    if ($Text -notmatch $Needle) {
        throw "FAIL  $Label`n      expected to match: $Needle`n      got: $Text"
    }
    Write-Host "PASS  $Label"
}

# 1. Version
$r = Invoke-Cli @("--version")
if ($r.Code -ne 0) { throw "FAIL  --version exited $($r.Code): $($r.Output)" }
Assert-Contains $r.Output "Crab 0\.2\.0" "version"
Assert-Contains $r.Output "TinyASR library \d+" "TinyASR library loads"

# 2. Push-to-talk / double-tap state machine
$r = Invoke-Cli @("--gesture-selftest")
if ($r.Code -ne 0 -or $r.Output -notmatch "7/7 passed") { throw "FAIL  gesture selftest`n$($r.Output)" }
Write-Host "PASS  gesture self-test 7/7"

# 3. Deterministic cleanup
$r = Invoke-Cli @("--clean-text", "um so i think the the plan is ready")
if ($r.Code -ne 0) { throw "FAIL  clean-text exited $($r.Code): $($r.Output)" }
Assert-Contains $r.Output "So I think the plan is ready" "fillers, stutters and casing"
Assert-Contains $r.Output "cleanup=Built-in rules" "rules engine label"

# 4. Custom vocabulary and corrections
$r = Invoke-Cli @("--clean-text", "open ai makes tiny asr", "--replace", "open ai => OpenAI\n tiny asr => TinyASR", "--vocab", "OpenAI,TinyASR")
if ($r.Code -ne 0) { throw "FAIL  clean-text corrections exited $($r.Code): $($r.Output)" }
Assert-Contains $r.Output "OpenAI makes TinyASR" "corrections"

# 5. Questions and requests never reach the AI: this would time out / fail against port 9 if it tried,
#    so the "AI skipped" note proves the guard fired and the text was returned verbatim.
$r = Invoke-Cli @("--clean-text", "Can you tell me a joke?", "--ai", "--endpoint", "http://127.0.0.1:9/v1")
if ($r.Code -ne 0) { throw "FAIL  clean-text question exited $($r.Code): $($r.Output)" }
Assert-Contains $r.Output "Can you tell me a joke\?" "question stays a question"
Assert-Contains $r.Output "AI skipped for a question or request" "AI request guard"

# 6. Non-loopback AI endpoints are refused, keeping the "local only" promise enforced in code.
$r = Invoke-Cli @("--clean-text", "the the deployment is ready", "--ai", "--endpoint", "https://example.com/v1")
if ($r.Code -ne 0) { throw "FAIL  clean-text remote endpoint exited $($r.Code): $($r.Output)" }
Assert-Contains $r.Output "The deployment is ready" "remote AI falls back to rules"
Assert-Contains $r.Output "must be on this PC" "non-loopback endpoint rejected"

# 7. Live TinyASR transcription of a synthesized WAV (Windows PowerShell 5.1 has System.Speech).
$wav = Join-Path ([IO.Path]::GetTempPath()) "crab-smoke.wav"
$synthScript = Join-Path ([IO.Path]::GetTempPath()) "crab-synth.ps1"
$speak = @'
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
$s.SetOutputToWaveFile("__WAV__")
$s.Speak("Hello from Crab. This is a test of local dictation.")
$s.Dispose()
'@
Set-Content -Path $synthScript -Value $speak.Replace("__WAV__", $wav) -Encoding ASCII
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $synthScript | Out-Null
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $wav)) { throw "FAIL  could not synthesize test WAV with System.Speech" }

if (Test-Path (Join-Path $models "en-es-it-pt.tzf")) {
    $r = Invoke-Cli @("--transcribe", $wav, "--models", $models, "--language", "en")
    if ($r.Code -ne 0) { throw "FAIL  --transcribe exited $($r.Code): $($r.Output)" }
    Assert-Contains $r.Output "(?i)hello" "live transcription contains Hello"
    Assert-Contains $r.Output "(?i)local dictation" "live transcription contains local dictation"
    Assert-Contains $r.Output "realtime" "realtime speed reported"
} else {
    throw "FAIL  speech models not found in $models (run windows\scripts\fetch-models.ps1 first)"
}

Write-Host "All Windows CLI checks passed."

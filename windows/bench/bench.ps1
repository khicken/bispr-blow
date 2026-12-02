# Times what a user waits on, against the built app: launch to ready, then each clip's wait after
# release (asr = transcript, clean = cleanup). Run make-clips.ps1 once first.
param([string]$Exe = "$PSScriptRoot\..\bin\publish\BisprBlow.exe", [int]$Runs = 1)
$clips = 'short','medium','long' | ForEach-Object { Join-Path $PSScriptRoot "$_.wav" }
for ($i = 0; $i -lt $Runs; $i++) { & $Exe --bench @clips | Out-Host }

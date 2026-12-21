# Builds .build\BisprBlow-Windows.zip, the self-contained app, and .build\BisprBlow-Setup.exe, a small
# installer that downloads that zip from the release. Installed apps update from the zip.
# The models are NOT in either. They are 1.3 GB, and the app fetches them on first run, so the
# download stays small and a machine that already has them never gets a second copy.
# Calls build.ps1 so the bundle is assembled in exactly one place.
# -Url points the installer at another copy of the zip, for a test before the release exists.
param([string]$Url)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

& .\build.ps1 -NoInstall -SkipWeights

$zip = Join-Path $PSScriptRoot '..\.build\BisprBlow-Windows.zip'
New-Item -ItemType Directory -Force (Split-Path $zip) | Out-Null
Remove-Item $zip -ErrorAction SilentlyContinue
Compress-Archive -Path 'bin\publish\*' -DestinationPath $zip
Write-Host "Built $(Resolve-Path $zip) ($([math]::Round((Get-Item $zip).Length / 1MB)) MB)"

$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe" |
    Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is missing. Install it with: winget install JRSoftware.InnoSetup' }
$version = ((Get-Item bin\publish\BisprBlow.exe).VersionInfo.ProductVersion -split '\+')[0]
if (-not $Url) { $Url = "https://github.com/khicken/bispr-blow/releases/download/v$version/BisprBlow-Windows.zip" }
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
$size = (Get-ChildItem bin\publish -Recurse -File | Measure-Object Length -Sum).Sum
& $iscc /Qp "/DVersion=$version" "/DUrl=$Url" "/DHash=$hash" "/DSize=$size" installer.iss
if ($LASTEXITCODE) { throw 'The installer did not compile.' }
Write-Host "Built BisprBlow-Setup.exe for $version, which downloads $Url"

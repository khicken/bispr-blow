# Puts the inference DLLs beside a build. They are the ones v0.3.02 shipped, from the same packages, so
# the text the models write stays the same. bindings.sh must match these versions.
param([string]$Out = "$PSScriptRoot\target\release\runtimes\win-x64\native")
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$packages = @(
    @{ Id = 'llamasharp.backend.vulkan.windows'; Version = '0.30.0'; From = 'LLamaSharpRuntimes/win-x64/native/'
       Hash = '407f4ea53631e7a845af7df517e19617d5b2448e275ed87dbaf42a4bfdaf9c3d' }
    @{ Id = 'llamasharp.backend.cpu'; Version = '0.30.0'; From = 'LLamaSharpRuntimes/win-x64/native/'
       Hash = 'd99f24c96d56a0f86fa7b20b436bd85040919a851bff5d693bdc6e9fde8c4e1c' }
    @{ Id = 'org.k2fsa.sherpa.onnx.runtime.win-x64'; Version = '2.0.3'; From = 'runtimes/win-x64/native/'
       Hash = '81700a55c167e09500ee0f528bfc333e97f052faffe58bc8be78779ad90dc3cf' }
)
foreach ($p in $packages) {
    $file = Join-Path ([IO.Path]::GetTempPath()) "$($p.Id).$($p.Version).nupkg"
    if (-not (Test-Path $file) -or (Get-FileHash $file).Hash -ne $p.Hash) {
        Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$($p.Id)/$($p.Version)/$($p.Id).$($p.Version).nupkg" -OutFile $file -UseBasicParsing
        if ((Get-FileHash $file).Hash -ne $p.Hash) { throw "$($p.Id) is not the file expected" }
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($file)
    try {
        foreach ($entry in $zip.Entries) {
            # mtmd.dll reads images, which this app never does, and nothing loads it.
            if (-not $entry.FullName.StartsWith($p.From) -or -not $entry.Name.EndsWith('.dll') -or $entry.Name -eq 'mtmd.dll') { continue }
            $target = Join-Path $Out $entry.FullName.Substring($p.From.Length)
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
    } finally { $zip.Dispose() }
}

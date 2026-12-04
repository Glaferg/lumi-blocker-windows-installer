$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot 'Compile.ps1')

$dist = Join-Path $repo 'dist\LumiSetup'
if (Test-Path -LiteralPath (Join-Path $repo 'dist')) {
    Remove-Item -LiteralPath (Join-Path $repo 'dist') -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $dist | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $dist 'lib') | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $dist 'share') | Out-Null

Copy-Item -LiteralPath (Join-Path $repo 'src\installer\Install-Lumi.ps1') -Destination (Join-Path $dist 'Install-Lumi.ps1') -Force
Get-ChildItem -LiteralPath (Join-Path $repo 'src\installer\lib') -Filter '*.ps1' | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path (Join-Path $dist 'lib') $_.Name) -Force
}
Get-ChildItem -LiteralPath (Join-Path $repo 'share') -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination (Join-Path (Join-Path $dist 'share') $_.Name) -Force
}

$helperOut = Join-Path $dist 'LumiHelper.exe'
Invoke-Csc -Output $helperOut -Sources @((Join-Path $repo 'src\helper\LumiHelper.cs')) -References @('System.Web.Extensions.dll')

$payload = Join-Path $repo 'dist\payload.zip'
if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory($dist, $payload)

$setupExe = Join-Path $repo 'dist\Install-Lumi.exe'
$removeExe = Join-Path $repo 'dist\Uninstall-Lumi.exe'
$csc = Get-CscPath
$zipDll = Join-Path (Split-Path -Parent $csc) 'System.IO.Compression.FileSystem.dll'
$cscArgs = @(
    '/nologo', '/optimize+', '/target:winexe', '/platform:anycpu', '/utf8output',
    ('/win32icon:' + (Join-Path $repo 'share\brand\lumi.ico')),
    ('/win32manifest:' + (Join-Path $repo 'src\setup\app.manifest')),
    ('/out:' + $setupExe),
    ('/r:System.Windows.Forms.dll'),
    ('/r:System.Drawing.dll'),
    ('/r:' + $zipDll),
    ('/resource:' + $payload + ',Lumi.Payload'),
    ('/resource:' + (Join-Path $repo 'share\brand\resting-128.png') + ',Lumi.Resting'),
    ('/resource:' + (Join-Path $repo 'share\brand\happy-128.png') + ',Lumi.Happy'),
    ('/resource:' + (Join-Path $repo 'share\brand\active-128.png') + ',Lumi.Active'),
    ('/resource:' + (Join-Path $repo 'share\brand\lumi.ico') + ',Lumi.Icon'),
    ('/resource:' + (Join-Path $repo 'share\consent.txt') + ',Lumi.Consent'),
    (Join-Path $repo 'src\setup\LumiSetup.cs')
)
& $csc @cscArgs
if ($LASTEXITCODE -ne 0) { throw 'Install-Lumi.exe did not compile.' }
Copy-Item -LiteralPath $setupExe -Destination $removeExe -Force
Copy-Item -LiteralPath $setupExe -Destination (Join-Path $dist 'Install-Lumi.exe') -Force
Copy-Item -LiteralPath $setupExe -Destination (Join-Path $dist 'Uninstall-Lumi.exe') -Force

$publish = Join-Path $repo 'dist\publish'
New-Item -ItemType Directory -Force -Path $publish | Out-Null
Copy-Item -LiteralPath $setupExe -Destination (Join-Path $publish 'Install-Lumi.exe') -Force
Copy-Item -LiteralPath $removeExe -Destination (Join-Path $publish 'Uninstall-Lumi.exe') -Force
Write-Output ('Built ' + $setupExe)
Write-Output ('Built ' + $removeExe)

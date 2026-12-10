$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot

function Assert-True {
    param($Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Write-RealStep {
    param([string]$Message)
    Write-Host $Message
    [Console]::Out.Flush()
}

function Start-LumiExe {
    param([string]$File, [string]$Arguments)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    # "powershell -ExecutionPolicy Bypass" hands Bypass to child programs through this variable.
    # A person double-clicking the exe does not have it, so it must not reach Lumi here.
    $null = $psi.EnvironmentVariables.Remove('PSExecutionPolicyPreference')
    return [System.Diagnostics.Process]::Start($psi)
}

function Wait-LumiProgram {
    param($Process, [int]$Seconds, [string]$LogPath, [string]$Label)
    $deadline = (Get-Date).AddSeconds($Seconds)
    while (-not $Process.HasExited -and (Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        if ($LogPath -and (Test-Path -LiteralPath $LogPath)) {
            $tail = @(Get-Content -LiteralPath $LogPath -Tail 2 -ErrorAction SilentlyContinue)
            if ($tail.Count -gt 0) { Write-RealStep ($Label + ' ' + ($tail -join ' | ')) }
        }
    }
    if (-not $Process.HasExited) {
        try { $Process.Kill() } catch {}
        throw ($Label + ' did not finish.')
    }
    return $Process.ExitCode
}

Write-RealStep 'Real Ollama test started.'
Get-ExecutionPolicy -List | Format-Table | Out-String | Write-Host
if ($env:LUMI_EXPECT_RESTRICTED -eq '1') {
    Assert-True ((Get-ExecutionPolicy -Scope LocalMachine) -eq 'Restricted') 'This run was meant to start with scripts turned off for the computer.'
    Assert-True ((Get-ExecutionPolicy -Scope CurrentUser) -eq 'Restricted') 'This run was meant to start with scripts turned off for the user.'
}

$installExe = Join-Path $repo 'dist\Install-Lumi.exe'
$removeExe = Join-Path $repo 'dist\Uninstall-Lumi.exe'
Assert-True (Test-Path -LiteralPath $installExe) 'Install-Lumi.exe was not built.'
Assert-True (Test-Path -LiteralPath $removeExe) 'Uninstall-Lumi.exe was not built.'

$shotDir = Join-Path $repo 'tests\out\real-screens'
New-Item -ItemType Directory -Force -Path $shotDir | Out-Null
foreach ($which in @('consent', 'progress', 'complete', 'ready', 'remove', 'removed', 'error')) {
    $path = Join-Path $shotDir ($which + '.png')
    Write-RealStep ('Drawing ' + $which)
    $draw = Start-LumiExe -File $installExe -Arguments ('/draw ' + $which + ' "' + $path + '"')
    $code = Wait-LumiProgram -Process $draw -Seconds 30 -LogPath '' -Label ('draw ' + $which)
    Assert-True ($code -eq 0 -and (Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path).Length -gt 1500)) ('Missing screen ' + $which)
}

$zone = "[ZoneTransfer]`r`nZoneId=3`r`n"
Set-Content -LiteralPath $installExe -Stream Zone.Identifier -Value $zone -Encoding ascii
Set-Content -LiteralPath $removeExe -Stream Zone.Identifier -Value $zone -Encoding ascii
$marked = Get-Content -LiteralPath $installExe -Stream Zone.Identifier -Raw
Assert-True ($marked -match 'ZoneId=3') 'The installer was not marked as a downloaded file.'

$work = Join-Path $env:TEMP ('lumi-real-' + [Guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
$ready = Join-Path $work 'once.ready'
Write-RealStep 'Checking that a second launch does not open another window.'
$hold = Start-LumiExe -File $installExe -Arguments ('/hold "' + $ready + '"')
$opened = $false
$deadline = (Get-Date).AddSeconds(25)
while (-not (Test-Path -LiteralPath $ready) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
$opened = Test-Path -LiteralPath $ready
try {
    Assert-True $opened 'The first double-click did not open a window.'
    $secondReady = Join-Path $work 'second.ready'
    $second = Start-LumiExe -File $installExe -Arguments ('/hold "' + $secondReady + '"')
    $secondCode = Wait-LumiProgram -Process $second -Seconds 20 -LogPath '' -Label 'second launch'
    Assert-True ($secondCode -eq 2) ('A second double-click stayed open. exit=' + $secondCode)
    Assert-True (-not (Test-Path -LiteralPath $secondReady)) 'A second double-click opened another window.'
} finally {
    if ($opened) { Set-Content -LiteralPath ($ready + '.stop') -Value 'stop' -Encoding ascii }
    if ($hold -and -not $hold.HasExited) {
        if (-not $hold.WaitForExit(10000)) { try { Stop-Process -Id $hold.Id -Force } catch {} }
    }
}

$driveName = $env:SystemDrive.TrimEnd('\').TrimEnd(':')
$freeGb = [math]::Round(((Get-PSDrive -Name $driveName).Free / 1GB), 1)
Write-RealStep ('Free disk ' + $freeGb + ' GB')
Assert-True ($freeGb -ge 20) ('Not enough free disk for Ollama and Gemma. ' + $freeGb + ' GB free.')

$root = Join-Path $work 'Lumi'
$documents = [Environment]::GetFolderPath('MyDocuments')
$sentinel = Join-Path $documents 'lumi-real-sentinel.txt'
Set-Content -LiteralPath $sentinel -Value 'keep' -Encoding ascii
$savedOrigins = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
$hostKey = 'HKCU:\Software\Mozilla\NativeMessagingHosts\lumi_focus'
$savedHost = $null
if (Test-Path -LiteralPath $hostKey) { $savedHost = (Get-Item -LiteralPath $hostKey).GetValue('') }
$installed = $false
try {
    Write-RealStep 'Installing Ollama and Gemma.'
    $setup = Start-LumiExe -File $installExe -Arguments ('/silent -InstallRoot "' + $root + '"')
    $log = Join-Path $root 'logs\install.log'
    $setupCode = Wait-LumiProgram -Process $setup -Seconds 5400 -LogPath $log -Label 'setup'
    $logText = ''
    if (Test-Path -LiteralPath $log) { $logText = [System.IO.File]::ReadAllText($log) }
    if ($setupCode -ne 0) { throw ('Setup failed with exit ' + $setupCode + "`n" + $logText) }
    $installed = $true
    $result = [System.IO.File]::ReadAllText((Join-Path $root 'result.json')) | ConvertFrom-Json
    Assert-True ($result.ok -eq $true) ('Setup did not report success. ' + $result.message)
    $settings = [System.IO.File]::ReadAllText((Join-Path $root 'settings.json')) | ConvertFrom-Json
    Assert-True ($settings.model -eq 'gemma3:4b') 'Gemma was not recorded.'
    Assert-True ($settings.mode -eq 'thorough') 'Thorough mode was not selected.'
    $origins = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
    Assert-True ($origins -and $origins.Contains('moz-extension://*')) ('Firefox was not allowed to reach the model. origins=' + $origins)
    Assert-True (Test-Path -LiteralPath $hostKey) 'The helper was not registered.'
    $registered = (Get-Item -LiteralPath $hostKey).GetValue('')
    $manifest = [System.IO.File]::ReadAllText($registered) | ConvertFrom-Json
    Assert-True ($manifest.name -eq 'lumi_focus') 'The helper name was not registered.'
    Assert-True (Test-Path -LiteralPath $manifest.path) 'The helper program is missing.'
    $ollama = Join-Path $env:LOCALAPPDATA 'Programs\Ollama\ollama.exe'
    Assert-True (Test-Path -LiteralPath $ollama) 'Ollama was not installed.'
    $listPsi = New-Object System.Diagnostics.ProcessStartInfo
    $listPsi.FileName = $ollama
    $listPsi.Arguments = 'list'
    $listPsi.UseShellExecute = $false
    $listPsi.RedirectStandardOutput = $true
    $listPsi.RedirectStandardError = $true
    $listPsi.CreateNoWindow = $true
    $listProc = [System.Diagnostics.Process]::Start($listPsi)
    $listOut = $listProc.StandardOutput.ReadToEndAsync()
    $listErr = $listProc.StandardError.ReadToEndAsync()
    if (-not $listProc.WaitForExit(60000)) {
        try { $listProc.Kill() } catch {}
        throw 'Asking Ollama which models are installed did not finish.'
    }
    $listed = $listOut.Result + $listErr.Result
    Assert-True ($listed -match 'gemma3:4b') ('Gemma is not installed. ' + $listed)
    Assert-True ($logText.Contains('api/show')) 'Setup did not check that Lumi can talk to Gemma.'
    Assert-True ($logText -notmatch 'model show failed') 'Gemma did not answer.'
    Assert-True (Test-Path -LiteralPath $sentinel) 'A document was removed.'

    Write-RealStep 'Removing Lumi and Ollama.'
    $remove = Start-LumiExe -File $removeExe -Arguments ('/silent /remove-ollama -InstallRoot "' + $root + '"')
    $removeLog = Join-Path $root 'logs\uninstall.log'
    $removeCode = Wait-LumiProgram -Process $remove -Seconds 600 -LogPath $removeLog -Label 'remove'
    Assert-True ($removeCode -eq 0) ('Remove failed with exit ' + $removeCode)
    $installed = $false
    Assert-True (-not (Test-Path -LiteralPath $root)) 'Lumi files remained.'
    Assert-True (-not (Test-Path -LiteralPath $hostKey)) 'The helper registration remained.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'Programs\Ollama'))) 'Ollama remained after removal.'
    $after = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
    if ([string]::IsNullOrEmpty($savedOrigins)) { Assert-True ([string]::IsNullOrEmpty($after)) 'The Firefox permission was not cleared.' }
    else { Assert-True ($after -eq $savedOrigins) 'The previous Firefox permission was not restored.' }
    Assert-True (Test-Path -LiteralPath $sentinel) 'A document was removed.'
    Write-RealStep 'Real Ollama checks passed.'
} finally {
    Remove-Item -LiteralPath $sentinel -Force -ErrorAction SilentlyContinue
    if ($installed) {
        try {
            $cleanup = Start-LumiExe -File $removeExe -Arguments ('/silent /remove-ollama -InstallRoot "' + $root + '"')
            [void]$cleanup.WaitForExit(600000)
        } catch {}
    }
    if ($null -ne $savedHost) {
        try {
            if (-not (Test-Path -LiteralPath $hostKey)) { New-Item -Path $hostKey -Force | Out-Null }
            Set-Item -LiteralPath $hostKey -Value $savedHost
        } catch {}
    }
    try {
        if ([string]::IsNullOrEmpty($savedOrigins)) { [Environment]::SetEnvironmentVariable('OLLAMA_ORIGINS', $null, 'User') }
        else { [Environment]::SetEnvironmentVariable('OLLAMA_ORIGINS', $savedOrigins, 'User') }
    } catch {}
}

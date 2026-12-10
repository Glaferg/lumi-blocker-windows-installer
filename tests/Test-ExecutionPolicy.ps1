# Runs the built programs on a computer whose script policy is Restricted (see Set-RestrictedPolicy.ps1).
#   -Mode OldVsNew   the old build must fail, the new build must run
#   -Mode Workaround the ways a person can unblock the OLD build without a new download
#   -Mode GroupPolicy an administrator rule must give a clear message, not a stack trace
param(
    [Parameter(Mandatory = $true)][ValidateSet('OldVsNew', 'Workaround', 'GroupPolicy')][string]$Mode,
    [string]$OldDist = 'old\dist',
    [string]$NewDist = 'dist'
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$outDir = Join-Path $repo 'tests\out\policy'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

function Assert-True {
    param($Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Write-Step {
    param([string]$Message)
    Write-Host $Message
    [Console]::Out.Flush()
}

function Invoke-LumiExe {
    param([string]$Exe, [string]$Label, [string[]]$ExeArgs, [hashtable]$ExtraEnv, [switch]$Seed)
    $root = Join-Path $env:TEMP ('lumi-policy-' + [Guid]::NewGuid().ToString('n'))
    if ($Seed) {
        # Something for the uninstall engine to remove, so a pass proves the engine really ran.
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $root 'settings.json'), '{}')
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = (($ExeArgs + @('-InstallRoot', ('"' + $root + '"'))) -join ' ')
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    # "powershell -ExecutionPolicy Bypass" hands Bypass to child programs through this variable.
    # A person double-clicking the exe does not have it, so it must not reach Lumi here.
    $null = $psi.EnvironmentVariables.Remove('PSExecutionPolicyPreference')
    if ($ExtraEnv) { foreach ($key in @($ExtraEnv.Keys)) { $psi.EnvironmentVariables[$key] = [string]$ExtraEnv[$key] } }
    $process = [System.Diagnostics.Process]::Start($psi)
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(240000)) {
        try { $process.Kill() } catch {}
        throw ($Label + ' did not finish.')
    }
    $null = $outTask.Wait(10000)
    $null = $errTask.Wait(10000)
    $log = ''
    $logPath = Join-Path $root 'logs\install.log'
    if (Test-Path -LiteralPath $logPath) { $log = [System.IO.File]::ReadAllText($logPath) }
    $result = @{ Label = $Label; Exit = $process.ExitCode; Out = $outTask.Result; Err = $errTask.Result; Log = $log; Root = $root }
    $safe = ($Label -replace '[^A-Za-z0-9]+', '-')
    [System.IO.File]::WriteAllText((Join-Path $outDir ($safe + '.txt')), ('exit ' + $result.Exit + [Environment]::NewLine + '--- stdout ---' + [Environment]::NewLine + $result.Out + [Environment]::NewLine + '--- stderr ---' + [Environment]::NewLine + $result.Err + [Environment]::NewLine + '--- install.log ---' + [Environment]::NewLine + $log))
    Write-Step ($Label + ': exit ' + $result.Exit)
    return $result
}

function Show-Policy {
    Get-ExecutionPolicy -List | Format-Table | Out-String | Write-Host
    Write-Step ('PSExecutionPolicyPreference in this test process: ' + [Environment]::GetEnvironmentVariable('PSExecutionPolicyPreference'))
}

$oldInstall = Join-Path $OldDist 'Install-Lumi.exe'
$oldRemove = Join-Path $OldDist 'Uninstall-Lumi.exe'
$newInstall = Join-Path $NewDist 'Install-Lumi.exe'
$newRemove = Join-Path $NewDist 'Uninstall-Lumi.exe'

function Test-Blocked {
    param($Run)
    return ($Run.Log -match 'PSSecurityException' -or $Run.Log -match 'running scripts is disabled')
}

if ($Mode -ne 'GroupPolicy') { Show-Policy }

if ($Mode -eq 'OldVsNew') {
    Assert-True ((Get-ExecutionPolicy -Scope LocalMachine) -eq 'Restricted') 'LocalMachine is not Restricted.'
    foreach ($path in @($oldInstall, $oldRemove, $newInstall, $newRemove)) {
        Assert-True (Test-Path -LiteralPath $path) ('Missing ' + $path)
        Assert-True ((Get-Content -LiteralPath $path -Stream Zone.Identifier -Raw -ErrorAction SilentlyContinue) -match 'ZoneId=3') ('Not marked as downloaded: ' + $path)
    }
    Write-Step ('old Install-Lumi.exe sha256 ' + (Get-FileHash -LiteralPath $oldInstall -Algorithm SHA256).Hash)
    Write-Step ('new Install-Lumi.exe sha256 ' + (Get-FileHash -LiteralPath $newInstall -Algorithm SHA256).Hash)

    $oldI = Invoke-LumiExe -Exe $oldInstall -Label 'old install' -ExeArgs @('/silent')
    Assert-True ($oldI.Exit -ne 0) 'The OLD install program should fail under Restricted, but it exited 0.'
    Assert-True (Test-Blocked $oldI) ('The OLD install program failed, but not with the script-policy error. Log: ' + $oldI.Log)
    $oldU = Invoke-LumiExe -Exe $oldRemove -Label 'old uninstall' -ExeArgs @('/silent') -Seed
    Assert-True ($oldU.Exit -ne 0) 'The OLD uninstall program should fail under Restricted, but it exited 0.'
    Assert-True (Test-Blocked $oldU) ('The OLD uninstall program failed, but not with the script-policy error. Log: ' + $oldU.Log)
    Write-Step 'Confirmed: the old build fails under Restricted with the script-policy error.'

    $newU = Invoke-LumiExe -Exe $newRemove -Label 'new uninstall' -ExeArgs @('/silent') -Seed
    Assert-True (-not (Test-Blocked $newU)) ('The NEW uninstall program was blocked by the script policy. ' + $newU.Log + $newU.Err)
    Assert-True ($newU.Exit -eq 0) ('The NEW uninstall program failed. exit=' + $newU.Exit + ' ' + $newU.Log + $newU.Err)
    Assert-True (-not (Test-Path -LiteralPath $newU.Root)) 'The NEW uninstall program exited 0 but did not remove the install folder, so the engine did not run.'
    Assert-True (Test-Path -LiteralPath (Join-Path $oldU.Root 'settings.json')) 'The OLD uninstall program should have left the install folder alone.'
    Write-Step 'Confirmed: the new uninstall program runs the engine under Restricted.'
    Write-Step 'The new install program is proven by the real Ollama end-to-end job, which runs under the same Restricted state.'
}

if ($Mode -eq 'Workaround') {
    # 1. One PowerShell window, nothing saved, nothing to undo: set the policy for that window only,
    #    then start the program from it.
    $viaProcess = Invoke-LumiExe -Exe $oldRemove -Label 'old uninstall, process-only Bypass in a window' -ExeArgs @('/silent') -ExtraEnv @{ PSExecutionPolicyPreference = 'Bypass' }
    Write-Step ('process-only workaround: exit ' + $viaProcess.Exit + ' blocked=' + (Test-Blocked $viaProcess))
    # 2. The saved per-user setting.
    try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force } catch { Write-Step 'Saved; this window keeps its own Bypass.' }
    Assert-True ((Get-ExecutionPolicy -Scope CurrentUser) -eq 'RemoteSigned') 'CurrentUser was not set.'
    try {
        Show-Policy
        $viaUser = Invoke-LumiExe -Exe $oldRemove -Label 'old uninstall, CurrentUser RemoteSigned' -ExeArgs @('/silent')
        Write-Step ('CurrentUser RemoteSigned workaround: exit ' + $viaUser.Exit + ' blocked=' + (Test-Blocked $viaUser))
    } finally {
        try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy Undefined -Force } catch { Write-Step 'Saved; this window keeps its own Bypass.' }
    }
    Write-Step ('After undo, CurrentUser is: ' + (Get-ExecutionPolicy -Scope CurrentUser))
    $afterUndo = Invoke-LumiExe -Exe $oldRemove -Label 'old uninstall, after undo' -ExeArgs @('/silent')
    Write-Step ('after undo: exit ' + $afterUndo.Exit + ' blocked=' + (Test-Blocked $afterUndo))
    Assert-True ($viaProcess.Exit -eq 0 -and -not (Test-Blocked $viaProcess)) 'The process-only workaround did not unblock the old program.'
    Assert-True ($viaUser.Exit -eq 0 -and -not (Test-Blocked $viaUser)) 'CurrentUser RemoteSigned did not unblock the old program.'
    Assert-True ($afterUndo.Exit -ne 0 -and (Test-Blocked $afterUndo)) 'Undoing the CurrentUser setting did not restore the original behavior.'
}

if ($Mode -eq 'GroupPolicy') {
    # Simulate administrator rules. Group Policy writes these registry values; Windows PowerShell reads
    # them as the MachinePolicy scope, which beats every other scope, including a process-only Bypass.
    $key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\PowerShell'
    $variants = @(
        @{ Name = 'AllSigned'; Enable = 1; Level = 'AllSigned'; Required = $true },
        @{ Name = 'scripts disabled'; Enable = 0; Level = $null; Required = $false }
    )
    foreach ($variant in $variants) {
        Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $key -Force | Out-Null
        Set-ItemProperty -Path $key -Name EnableScripts -Value $variant.Enable -Type DWord
        if ($variant.Level) { Set-ItemProperty -Path $key -Name ExecutionPolicy -Value $variant.Level -Type String }
        try {
            Write-Step ('Administrator rule: ' + $variant.Name)
            # Read it in a fresh PowerShell: a running one keeps what it read when it started.
            $machine = (& (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -NoProfile -Command '(Get-ExecutionPolicy -Scope MachinePolicy).ToString()' | Out-String).Trim()
            Write-Step ('MachinePolicy reads as: ' + $machine)
            if ($machine -eq 'Undefined') {
                Assert-True (-not $variant.Required) 'The simulated administrator rule did not register as MachinePolicy.'
                Write-Step 'This variant is not read by Windows PowerShell as a rule, so it is skipped.'
                continue
            }
            $gp = Invoke-LumiExe -Exe $newRemove -Label ('new uninstall under administrator rule ' + $variant.Name) -ExeArgs @('/silent')
            Assert-True ($gp.Exit -eq 1) ('Expected exit 1 under an administrator rule, got ' + $gp.Exit + ' ' + $gp.Err + $gp.Log)
            Assert-True ($gp.Err -match 'Scripts are turned off on this computer') ('No clear message on stderr: ' + $gp.Err)
            Assert-True ($gp.Err -notmatch 'Exception') 'The message still shows a stack trace.'
            Assert-True ($gp.Log -match 'EnableScripts=') ('The log does not name the administrator rule: ' + $gp.Log)
            Write-Step ('Confirmed: the administrator rule (' + $variant.Name + ') gives the plain message and exit 1.')
        } finally {
            Remove-Item -Path $key -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Step ('MachinePolicy after cleanup: ' + (Get-ExecutionPolicy -Scope MachinePolicy))
}
Write-Step ('Mode ' + $Mode + ' passed.')

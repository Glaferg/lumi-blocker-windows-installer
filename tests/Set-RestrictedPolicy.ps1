# Puts this computer in the strictest everyday state: scripts are off for the whole computer and
# for the current user, and the Lumi programs carry the "downloaded from the internet" mark.
# Used by CI only. Later steps start the test script with -ExecutionPolicy Bypass (the test
# script itself is a file), and the test script removes PSExecutionPolicyPreference before it
# starts Lumi, so Lumi sees the real computer state.
param([string[]]$Files = @())
$ErrorActionPreference = 'Stop'
# The test process itself runs with a process-only Bypass, so Windows warns that the saved setting is
# overridden here. The saved setting is still written; the checks below read it back.
try { Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy Restricted -Force } catch { Write-Host 'Saved; this window keeps its own Bypass.' }
try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy Restricted -Force } catch { Write-Host 'Saved; this window keeps its own Bypass.' }
Get-ExecutionPolicy -List | Format-Table | Out-String | Write-Host
$zone = '[ZoneTransfer]' + [Environment]::NewLine + 'ZoneId=3' + [Environment]::NewLine
# cmd.exe passes a comma list as one text
$Files = @($Files | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
foreach ($file in $Files) {
    if (-not (Test-Path -LiteralPath $file)) { throw ('Missing ' + $file) }
    Set-Content -LiteralPath $file -Stream Zone.Identifier -Value $zone -Encoding ascii
    Write-Host ('Marked as downloaded: ' + $file)
}
foreach ($scope in @('LocalMachine', 'CurrentUser')) {
    $value = (Get-ExecutionPolicy -Scope $scope).ToString()
    Write-Host ($scope + ' policy: ' + $value)
    if ($value -ne 'Restricted') { throw ($scope + ' is not Restricted.') }
}

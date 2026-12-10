# Puts this computer in the strictest everyday state: scripts are off for the whole computer and
# for the current user, and the Lumi programs carry the "downloaded from the internet" mark.
# Used by CI only. Later steps start the test script with -ExecutionPolicy Bypass (the test
# script itself is a file), and the test script removes PSExecutionPolicyPreference before it
# starts Lumi, so Lumi sees the real computer state.
param([string[]]$Files = @())
$ErrorActionPreference = 'Stop'
Set-ExecutionPolicy -Scope LocalMachine -ExecutionPolicy Restricted -Force
Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy Restricted -Force
Get-ExecutionPolicy -List | Format-Table | Out-String | Write-Host
$zone = '[ZoneTransfer]' + [Environment]::NewLine + 'ZoneId=3' + [Environment]::NewLine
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

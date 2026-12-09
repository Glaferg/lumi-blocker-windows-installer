$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
& (Join-Path $PSScriptRoot 'Test-Logic.ps1')

$dist = Join-Path $repo 'dist\LumiSetup'
$installer = Join-Path $dist 'Install-Lumi.ps1'
if (-not (Test-Path -LiteralPath $installer)) {
    throw 'Build the installer before running this test.'
}

. (Join-Path $dist 'lib\Log.ps1')
. (Join-Path $dist 'lib\Product.ps1')
. (Join-Path $dist 'lib\Messages.ps1')
. (Join-Path $dist 'lib\Firefox.ps1')
. (Join-Path $dist 'lib\Origins.ps1')
. (Join-Path $dist 'lib\NativeHost.ps1')
. (Join-Path $dist 'lib\Ollama.ps1')
. (Join-Path $dist 'lib\Settings.ps1')
. (Join-Path $dist 'lib\Ui.ps1')
. (Join-Path $PSScriptRoot '..\build\Compile.ps1')

function Assert-True {
    param($Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Test-SameFile {
    param([string]$Left, [string]$Right)
    if (-not $Left -or -not $Right) { return $false }
    try {
        $a = (Get-Item -LiteralPath $Left).FullName
        $b = (Get-Item -LiteralPath $Right).FullName
        return ($a -eq $b)
    } catch {
        return ($Left -eq $Right)
    }
}

function Assert-CleanOutput {
    param([string]$Text)
    foreach ($token in @('VERYSILENT', 'Exception', 'registry', 'native messaging', 'HRESULT', 'OLLAMA_ORIGINS', 'LUMI:', 'stack trace')) {
        if ($Text -and $Text.ToLower().Contains($token.ToLower())) {
            throw ('User text contained "' + $token + '"')
        }
    }
}

function Start-LocalByteServer {
    param([byte[]]$Payload)
    $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $pipe = [powershell]::Create()
    $pipe.Runspace = $runspace
    [void]$pipe.AddScript({
        param($Server, $Body)
        while ($true) {
            $client = $null
            try {
                $client = $Server.AcceptTcpClient()
                $stream = $client.GetStream()
                $stream.ReadTimeout = 5000
                $buf = New-Object byte[] 4096
                $raw = New-Object System.IO.MemoryStream
                $header = ''
                while ($header -notmatch "`r`n`r`n") {
                    $n = $stream.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $raw.Write($buf, 0, $n)
                    $header = [System.Text.Encoding]::ASCII.GetString($raw.ToArray())
                    if ($header.Length -gt 65536) { break }
                }
                $length = 0
                foreach ($line in ($header -split "`r`n")) {
                    if ($line -like 'Content-Length:*') { $length = [int]($line.Substring(15).Trim()) }
                }
                $marker = $header.IndexOf("`r`n`r`n")
                $have = 0
                if ($marker -ge 0) { $have = $raw.Length - ($marker + 4) }
                while ($have -lt $length) {
                    $n = $stream.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $have += $n
                }
                $prefixText = 'HTTP/1.1 200 OK' + "`r`n" + 'Content-Length: ' + $Body.Length + "`r`n" + 'Connection: close' + "`r`n`r`n"
                $prefix = [System.Text.Encoding]::ASCII.GetBytes($prefixText)
                $stream.Write($prefix, 0, $prefix.Length)
                $stream.Write($Body, 0, $Body.Length)
                $stream.Flush()
            } catch {
                if (-not $client) { break }
            } finally {
                if ($client) { $client.Close() }
            }
        }
    })
    [void]$pipe.AddArgument($listener)
    [void]$pipe.AddArgument($Payload)
    $handle = $pipe.BeginInvoke()
    return @{ Listener = $listener; PowerShell = $pipe; Handle = $handle; Port = $port }
}

function Invoke-LumiChild {
    param([string[]]$InstallerArgs, [hashtable]$Environment)
    $quoted = New-Object System.Collections.Generic.List[string]
    foreach ($arg in $InstallerArgs) {
        if ($arg -match '[\s"]') { $quoted.Add('"' + ($arg -replace '"', '`"') + '"') }
        else { $quoted.Add($arg) }
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $installer + '" ' + ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    if ($InstallerArgs -contains '-Silent') { $psi.EnvironmentVariables['LUMI_SILENT'] = '1' }
    if ($InstallerArgs -contains '-AcceptConsent') { $psi.EnvironmentVariables['LUMI_ACCEPT'] = '1' }
    if ($InstallerArgs -contains '-AllowUnsignedOllamaSetup') { $psi.EnvironmentVariables['LUMI_ALLOW_UNSIGNED'] = '1' }
    if ($Environment) {
        foreach ($key in @($Environment.Keys)) {
            $psi.EnvironmentVariables[$key] = [string]$Environment[$key]
        }
    }
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $psi
    [void]$process.Start()
    $outTask = $process.StandardOutput.ReadToEndAsync()
    $errTask = $process.StandardError.ReadToEndAsync()
    $finished = $process.WaitForExit(180000)
    if (-not $finished) {
        try { $process.Kill() } catch {}
        $process.WaitForExit(5000) | Out-Null
    }
    $outTask.Wait(10000) | Out-Null
    $errTask.Wait(10000) | Out-Null
    $stdout = ''
    $stderr = ''
    if ($outTask.IsCompleted) { $stdout = $outTask.Result }
    if ($errTask.IsCompleted) { $stderr = $errTask.Result }
    $logDir = Join-Path $repo 'tests\out\logs'
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    $stamp = [DateTime]::UtcNow.ToString('HHmmssfff')
    [System.IO.File]::WriteAllText((Join-Path $logDir ($stamp + '-exit.txt')), ('exit ' + $process.ExitCode + "`r`n" + $psi.Arguments + "`r`n--- stdout ---`r`n" + $stdout + "`r`n--- stderr ---`r`n" + $stderr))
    if (-not $finished) { throw 'Setup did not finish.' }
    return @{
        ExitCode = $process.ExitCode
        Stdout = $stdout
        Stderr = $stderr
    }
}

function Send-NativeMessage {
    param([string]$Exe, [string]$Json)
    $dir = Join-Path $env:TEMP ('lumi-pipe-' + [Guid]::NewGuid().ToString('n'))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    try {
        $inFile = Join-Path $dir 'in.bin'
        $outFile = Join-Path $dir 'out.bin'
        $errFile = Join-Path $dir 'err.txt'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Json)
        $len = [System.BitConverter]::GetBytes([int]$bytes.Length)
        $all = New-Object byte[] (4 + $bytes.Length)
        [System.Buffer]::BlockCopy($len, 0, $all, 0, 4)
        [System.Buffer]::BlockCopy($bytes, 0, $all, 4, $bytes.Length)
        [System.IO.File]::WriteAllBytes($inFile, $all)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $env:ComSpec
        $psi.Arguments = '/d /s /c ""' + $Exe + '" < "' + $inFile + '" > "' + $outFile + '" 2> "' + $errFile + '""'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $process = [System.Diagnostics.Process]::Start($psi)
        if (-not $process.WaitForExit(15000)) {
            try { $process.Kill() } catch {}
            throw 'The helper did not answer.'
        }
        $errText = ''
        if (Test-Path -LiteralPath $errFile) { $errText = [System.IO.File]::ReadAllText($errFile) }
        $helperLog = Join-Path (Split-Path -Parent $Exe) 'logs\helper.log'
        $logText = ''
        if (Test-Path -LiteralPath $helperLog) { $logText = [System.IO.File]::ReadAllText($helperLog) }
        if (-not (Test-Path -LiteralPath $outFile)) {
            throw ('The helper answer was incomplete. exit=' + $process.ExitCode + ' err=' + $errText + ' log=' + $logText)
        }
        $memory = [System.IO.File]::ReadAllBytes($outFile)
        if ($memory.Length -lt 4) {
            throw ('The helper answer was incomplete. bytes=' + $memory.Length + ' exit=' + $process.ExitCode + ' err=' + $errText + ' log=' + $logText)
        }
        $count = [System.BitConverter]::ToInt32($memory, 0)
        if ($count -lt 2 -or $memory.Length -lt (4 + $count)) {
            throw ('The helper answer was incomplete. count=' + $count + ' bytes=' + $memory.Length + ' exit=' + $process.ExitCode + ' err=' + $errText + ' log=' + $logText)
        }
        $text = [System.Text.Encoding]::UTF8.GetString($memory, 4, $count)
        return ($text | ConvertFrom-Json)
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Assert-GentleBitmap {
    param([string]$Path)
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($Path)
    try {
        $corner = $bmp.GetPixel(8, 8)
        if ($corner.R -ne 30 -or $corner.G -ne 34 -or $corner.B -ne 42) {
            throw ('Background drifted in ' + $Path)
        }
        for ($y = 0; $y -lt $bmp.Height; $y += 4) {
            for ($x = 0; $x -lt $bmp.Width; $x += 4) {
                $color = $bmp.GetPixel($x, $y)
                if ($color.A -gt 0 -and $color.R -eq 0 -and $color.G -eq 0 -and $color.B -eq 0) {
                    throw ('Jet black in ' + $Path)
                }
                if ($color.R -gt 200 -and $color.G -lt 90 -and $color.B -lt 90) {
                    throw ('Harsh red in ' + $Path)
                }
            }
        }
    } finally {
        $bmp.Dispose()
    }
}

function Assert-LumiBlue {
    param([string]$Path)
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($Path)
    try {
        $found = $false
        for ($y = 0; $y -lt $bmp.Height; $y += 2) {
            for ($x = 0; $x -lt $bmp.Width; $x += 2) {
                $color = $bmp.GetPixel($x, $y)
                $nearRed = [Math]::Abs($color.R - 106) -le 24
                $nearGreen = [Math]::Abs($color.G - 140) -le 24
                $nearBlue = [Math]::Abs($color.B - 175) -le 24
                if ($nearRed -and $nearGreen -and $nearBlue) {
                    $found = $true
                    break
                }
            }
            if ($found) { break }
        }
        if (-not $found) { throw ('Lumi icon was not drawn in ' + $Path) }
    } finally {
        $bmp.Dispose()
    }
}

function Assert-PrimaryPill {
    param([string]$Path)
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($Path)
    try {
        $minX = $bmp.Width
        $minY = $bmp.Height
        $maxX = -1
        $maxY = -1
        $count = 0
        $top = [Math]::Max(0, $bmp.Height - 160)
        for ($y = $top; $y -lt $bmp.Height; $y++) {
            for ($x = 0; $x -lt $bmp.Width; $x++) {
                $color = $bmp.GetPixel($x, $y)
                if ($color.R -eq 106 -and $color.G -eq 140 -and $color.B -eq 175) {
                    $count++
                    if ($x -lt $minX) { $minX = $x }
                    if ($y -lt $minY) { $minY = $y }
                    if ($x -gt $maxX) { $maxX = $x }
                    if ($y -gt $maxY) { $maxY = $y }
                }
            }
        }
        if ($count -lt 200) { throw 'The primary button was not filled.' }
        $width = $maxX - $minX + 1
        $height = $maxY - $minY + 1
        if ($height -lt 16 -or $width -lt $height) { throw 'The primary button is not a pill.' }
        $beside = $bmp.GetPixel([Math]::Max(0, $minX - 6), [int](($minY + $maxY) / 2))
        if ($beside.R -ne 30 -or $beside.G -ne 34 -or $beside.B -ne 42) {
            throw ('Primary button edge was ' + $beside.R + ',' + $beside.G + ',' + $beside.B)
        }
    } finally {
        $bmp.Dispose()
    }
}

function Assert-Pixel {
    param([string]$Path, [int]$X, [int]$Y, [int]$Red, [int]$Green, [int]$Blue, [string]$Message)
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($Path)
    try {
        $color = $bmp.GetPixel($X, $Y)
    } finally {
        $bmp.Dispose()
    }
    if ($color.R -ne $Red -or $color.G -ne $Green -or $color.B -ne $Blue) {
        throw ($Message + ' was ' + $color.R + ',' + $color.G + ',' + $color.B)
    }
}

$work = Join-Path $env:TEMP ('lumi-ci-' + [Guid]::NewGuid().ToString('n'))
$savedOrigins = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
$hostKey = 'HKCU:\Software\Mozilla\NativeMessagingHosts\lumi_focus'
$savedHost = $null
if (Test-Path -LiteralPath $hostKey) { $savedHost = (Get-Item -LiteralPath $hostKey).GetValue('') }
$cleanupPids = New-Object System.Collections.Generic.List[int]
$servers = New-Object System.Collections.Generic.List[object]
$layout = Get-LumiLayout

try {
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    $setupExe = Join-Path $repo 'dist\Install-Lumi.exe'
    $removeExe = Join-Path $repo 'dist\Uninstall-Lumi.exe'
    Assert-True (Test-Path -LiteralPath $setupExe) 'Install-Lumi.exe was not built.'
    Assert-True (Test-Path -LiteralPath $removeExe) 'Uninstall-Lumi.exe was not built.'
    $shotDir = Join-Path $repo 'tests\out\screenshots'
    New-Item -ItemType Directory -Force -Path $shotDir | Out-Null
    $consentShot = Join-Path $shotDir 'exe-consent.png'
    $removeShot = Join-Path $shotDir 'exe-remove.png'
    function Start-LumiExe {
        param([string]$File, [string]$Arguments)
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $File
        $psi.Arguments = $Arguments
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        return [System.Diagnostics.Process]::Start($psi)
    }
    function Invoke-LumiSetupDraw {
        param([string]$Which, [string]$Path)
        $proc = Start-LumiExe -File $setupExe -Arguments ('/draw ' + $Which + ' "' + $Path + '"')
        if (-not $proc.WaitForExit(20000)) {
            try { $proc.Kill() } catch {}
            throw ('The ' + $Which + ' window did not draw in time.')
        }
        if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $Path)) {
            $err = ''
            if (Test-Path -LiteralPath ($Path + '.err')) { $err = [System.IO.File]::ReadAllText($Path + '.err') }
            throw ('The ' + $Which + ' window did not draw. exit=' + $proc.ExitCode + ' ' + $err)
        }
    }
    Invoke-LumiSetupDraw -Which 'consent' -Path $consentShot
    Invoke-LumiSetupDraw -Which 'remove' -Path $removeShot
    foreach ($pair in @(
        @{ Which = 'progress'; Name = 'exe-progress.png' },
        @{ Which = 'complete'; Name = 'exe-complete.png' },
        @{ Which = 'ready'; Name = 'exe-ready.png' },
        @{ Which = 'removed'; Name = 'exe-removed.png' },
        @{ Which = 'error'; Name = 'exe-error.png' }
    )) {
        Invoke-LumiSetupDraw -Which $pair.Which -Path (Join-Path $shotDir $pair.Name)
    }
    Assert-Pixel -Path $consentShot -X 30 -Y 220 -Red 30 -Green 34 -Blue 42 -Message 'Setup window background'
    Assert-Pixel -Path $removeShot -X 30 -Y 220 -Red 30 -Green 34 -Blue 42 -Message 'Remove window background'
    Assert-PrimaryPill -Path $consentShot
    Assert-LumiBlue -Path $consentShot
    Assert-LumiBlue -Path $removeShot
    $zone = "[ZoneTransfer]`r`nZoneId=3`r`n"
    Set-Content -LiteralPath $setupExe -Stream Zone.Identifier -Value $zone -Encoding ascii
    $zonedShot = Join-Path $shotDir 'exe-zoned.png'
    $zoned = Start-LumiExe -File $setupExe -Arguments ('/draw consent "' + $zonedShot + '"')
    if (-not $zoned.WaitForExit(20000)) {
        try { $zoned.Kill() } catch {}
        throw 'The downloaded installer did not open.'
    }
    Assert-True ($zoned.ExitCode -eq 0 -and (Test-Path -LiteralPath $zonedShot)) 'The downloaded installer did not draw.'
    $ready = Join-Path $work 'once.ready'
    $hold = Start-LumiExe -File $setupExe -Arguments ('/hold "' + $ready + '"')
    $deadline = (Get-Date).AddSeconds(20)
    while (-not (Test-Path -LiteralPath $ready) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
    Assert-True (Test-Path -LiteralPath $ready) 'The first double-click did not open a window.'
    $ready2 = Join-Path $work 'once-second.ready'
    $second = Start-LumiExe -File $setupExe -Arguments ('/hold "' + $ready2 + '"')
    if (-not $second.WaitForExit(15000)) {
        try { Stop-Process -Id $second.Id -Force } catch {}
        throw 'A second double-click stayed open.'
    }
    Assert-True ($second.ExitCode -eq 2) ('A second double-click opened another setup. exit=' + $second.ExitCode)
    Assert-True (-not (Test-Path -LiteralPath $ready2)) 'A second double-click drew its own window.'
    Set-Content -LiteralPath ($ready + '.stop') -Value 'stop' -Encoding ascii
    if (-not $hold.WaitForExit(10000)) {
        try { Stop-Process -Id $hold.Id -Force } catch {}
        throw 'The first window did not close.'
    }
    $fakeDir = Join-Path $work 'fakes'
    New-Item -ItemType Directory -Force -Path $fakeDir | Out-Null
    $fakeSetup = Join-Path $fakeDir 'OllamaSetup.exe'
    Invoke-Csc -Output $fakeSetup -Sources @((Join-Path $repo 'tests\fakes\FakeOllama.cs'))
    $oldFirefox = Join-Path $fakeDir 'FirefoxOld.exe'
    $newFirefox = Join-Path $fakeDir 'FirefoxNew.exe'
    Invoke-Csc -Output $oldFirefox -Sources @((Join-Path $repo 'tests\fakes\FakeFirefox.cs'))
    Invoke-Csc -Output $newFirefox -Sources @((Join-Path $repo 'tests\fakes\FakeFirefoxNew.cs'))
    $oldStatus = Get-LumiFirefoxStatus -ExecutablePath $oldFirefox -MinimumMajor 115
    $newStatus = Get-LumiFirefoxStatus -ExecutablePath $newFirefox -MinimumMajor 115
    Assert-True ($oldStatus.Status -eq 'older' -and $oldStatus.Major -eq 100) 'An older Firefox build was accepted.'
    Assert-True ($newStatus.Status -eq 'ok' -and $newStatus.Major -eq 128) 'A current Firefox build was rejected.'
    $missingStatus = Get-LumiFirefoxStatus -ExecutablePath (Join-Path $work 'missing-firefox.exe') -MinimumMajor 115
    Assert-True ($missingStatus.Status -eq 'missing') 'A missing Firefox build was treated as installed.'
    $notepad = Join-Path $env:SystemRoot 'System32\notepad.exe'
    Assert-True (Test-TrustedExecutable -Path $notepad) 'Signature check did not trust a Windows program.'

    $profile = Join-Path $work 'firefox'
    $profileDir = Join-Path $profile 'profile'
    New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $profile 'profiles.ini'), "[Profile0]`r`nName=test`r`nIsRelative=1`r`nPath=profile`r`n")
    [System.IO.File]::WriteAllText((Join-Path $profileDir 'extensions.json'), '{"addons":[{"id":"lumi-focus@test","type":"extension","defaultLocale":{"name":"Lumi Focus"},"active":true}]}')

    $payload = [System.IO.File]::ReadAllBytes($fakeSetup)
    $fileServer = Start-LocalByteServer -Payload $payload
    $servers.Add($fileServer)
    $setupUrl = 'http://127.0.0.1:' + $fileServer.Port + '/OllamaSetup.exe'
    $probe = Join-Path $work 'probe.exe'
    try {
        Save-RemoteFile -Url $setupUrl -Destination $probe -TimeoutMs 20000
    } catch {
        $serverErrors = @($fileServer.PowerShell.Streams.Error | ForEach-Object { $_.ToString() })
        throw ('The download check failed. ' + ($serverErrors -join ' '))
    }
    Assert-True ((Get-Item -LiteralPath $probe).Length -eq $payload.Length) 'The download helper did not save the file.'

    $common = @{
        FirefoxExecutable = (Join-Path $work 'missing-firefox.exe')
        FirefoxProfileRoot = $profile
        Model = 'lumi-ci-tiny'
        OllamaSetupUrl = $setupUrl
    }

    $declinedRoot = Join-Path $work 'Declined Install'
    $declined = Invoke-LumiChild -InstallerArgs @(
        '-Silent', '-InstallRoot', $declinedRoot, '-ResultPath', (Join-Path $work 'declined.json'),
        '-FirefoxExecutable', $common.FirefoxExecutable
    )
    Assert-True ($declined.ExitCode -eq 3) ('Setup continued without a yes. Exit ' + $declined.ExitCode + ' out=' + $declined.Stdout + ' err=' + $declined.Stderr)
    Assert-CleanOutput $declined.Stdout
    Assert-True ($declined.Stdout.Contains('Lumi was not installed.')) 'Decline text was wrong.'
    Assert-True (-not (Test-Path -LiteralPath $declinedRoot)) 'Setup created files after a no.'
    Assert-True (-not (Test-Path -LiteralPath $hostKey)) 'Setup changed Firefox before a yes.'

    $unverifiedRoot = Join-Path $work 'Unverified Install'
    $unverifiedOllama = Join-Path $work 'unverified\Ollama'
    $unverifiedShots = Join-Path $repo 'tests\out\screenshots\unverified'
    $unverified = Invoke-LumiChild -InstallerArgs @(
        '-Silent', '-AcceptConsent', '-InstallRoot', $unverifiedRoot,
        '-OllamaSetupUrl', $setupUrl, '-OllamaProgramDir', $unverifiedOllama,
        '-Model', $common.Model, '-FirefoxExecutable', $common.FirefoxExecutable,
        '-FirefoxProfileRoot', $profile, '-ScreenshotDir', $unverifiedShots,
        '-ResultPath', (Join-Path $work 'unverified.json')
    )
    Assert-True ($unverified.ExitCode -eq 1) 'An unverified download was accepted.'
    Assert-CleanOutput $unverified.Stdout
    Assert-True ($unverified.Stdout.Contains('Run setup again.')) ('Unverified text was wrong. out=' + $unverified.Stdout + ' err=' + $unverified.Stderr)
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $unverifiedOllama 'setup-count.txt'))) 'The unverified download was started.'
    Assert-Pixel -Path (Join-Path $unverifiedShots 'error.png') -X $layout.CharacterX -Y $layout.CharacterY -Red 106 -Green 140 -Blue 175 -Message 'Gentle blue Lumi'
    $unverifiedRemove = Invoke-LumiChild -InstallerArgs @('-Silent', '-Uninstall', '-InstallRoot', $unverifiedRoot)
    Assert-True ($unverifiedRemove.ExitCode -eq 0) 'Remove failed after an unverified download.'

    $modelRoot = Join-Path $work 'Model Install'
    $modelOllama = Join-Path $work 'modelfail\Ollama'
    $modelShots = Join-Path $repo 'tests\out\screenshots\model'
    $modelRun = Invoke-LumiChild -InstallerArgs @(
        '-Silent', '-AcceptConsent', '-AllowUnsignedOllamaSetup', '-InstallRoot', $modelRoot,
        '-OllamaSetupUrl', $setupUrl, '-OllamaProgramDir', $modelOllama,
        '-Model', $common.Model, '-FirefoxExecutable', $common.FirefoxExecutable,
        '-FirefoxProfileRoot', $profile, '-ScreenshotDir', $modelShots,
        '-ResultPath', (Join-Path $work 'model.json')
    ) -Environment @{ LUMI_FAKE_PULL_EXIT = '3' }
    Assert-True ($modelRun.ExitCode -eq 1) 'A failed model download looked successful.'
    Assert-CleanOutput $modelRun.Stdout
    Assert-True ($modelRun.Stdout.Contains('Balanced mode will carry you for now.')) 'Model problem text was wrong.'
    $modelSettings = [System.IO.File]::ReadAllText((Join-Path $modelRoot 'settings.json')) | ConvertFrom-Json
    Assert-True ($modelSettings.mode -eq 'balanced') 'Failed Thorough setup did not move to Balanced.'
    $modelState = Read-LumiJsonFile -Path (Join-Path $modelRoot 'install-state.json')
    if ($modelState.ContainsKey('backendPid')) { $cleanupPids.Add([int]$modelState['backendPid']) }
    Assert-Pixel -Path (Join-Path $modelShots 'error.png') -X $layout.CharacterX -Y $layout.CharacterY -Red 106 -Green 140 -Blue 175 -Message 'Gentle blue Lumi'
    $modelLog = [System.IO.File]::ReadAllText((Join-Path $modelRoot 'logs\install.log'))
    Assert-True ($modelLog.Contains('Getting Gemma ready')) 'Model download step was skipped.'
    Assert-True ($modelRun.Stdout -notmatch 'fake pull') 'Model error text included program output.'
    $modelRemove = Invoke-LumiChild -InstallerArgs @('-Silent', '-Uninstall', '-InstallRoot', $modelRoot)
    Assert-True ($modelRemove.ExitCode -eq 0) 'Remove failed after a model problem.'
    Assert-True (Test-Path -LiteralPath $modelOllama) 'Ollama was removed when it should stay.'
    if ($modelState.ContainsKey('backendPid')) {
        $still = Get-Process -Id ([int]$modelState['backendPid']) -ErrorAction SilentlyContinue
        Assert-True (-not $still) 'The background program kept running after Remove.'
    }

    $root = Join-Path $work 'Lumi Install'
    $ollamaDir = Join-Path $work 'happy\Ollama'
    $shots = Join-Path $repo 'tests\out\screenshots\success'
    $resultPath = Join-Path $work 'success.json'
    $run = Invoke-LumiChild -InstallerArgs @(
        '-Silent', '-AcceptConsent', '-AllowUnsignedOllamaSetup', '-InstallRoot', $root,
        '-OllamaSetupUrl', $setupUrl, '-OllamaProgramDir', $ollamaDir,
        '-Model', 'lumi-ci-tiny', '-FirefoxExecutable', $common.FirefoxExecutable,
        '-FirefoxProfileRoot', $profile, '-ScreenshotDir', $shots, '-ResultPath', $resultPath
    )
    Assert-True ($run.ExitCode -eq 0) ('Setup failed: ' + $run.Stdout + $run.Stderr)
    Assert-CleanOutput $run.Stdout
    Assert-True ($run.Stdout.Contains('Lumi is ready on this computer.')) 'Success text was wrong.'
    Assert-True ($run.Stdout.Contains('Firefox is not on this computer yet.')) 'Missing Firefox was not explained.'
    Assert-True (-not $run.Stdout.Contains('Add Lumi Focus')) 'Installed Lumi Focus was not found.'
    foreach ($relative in @(
        'LumiHelper.exe', 'Install-Lumi.exe', 'Uninstall-Lumi.exe', 'settings.json', 'default-settings.json', 'consent.txt',
        'bring-a-tab-back.txt', 'firefox-command.json', 'install-state.json', 'result.json',
        'native-host\lumi_focus.json', 'logs\install.log', 'share\product.json', 'lib\Ui.ps1'
    )) {
        Assert-True (Test-Path -LiteralPath (Join-Path $root $relative)) ('Missing ' + $relative)
    }
    $manifest = [System.IO.File]::ReadAllText((Join-Path $root 'native-host\lumi_focus.json')) | ConvertFrom-Json
    $helperPath = Join-Path $root 'LumiHelper.exe'
    Assert-True ($manifest.name -eq 'lumi_focus') 'Helper name was not registered.'
    Assert-True ($manifest.type -eq 'stdio') 'Helper type was not registered.'
    Assert-True (Test-SameFile $manifest.path $helperPath) ('Helper path was not registered. manifest=' + $manifest.path)
    Assert-True (@($manifest.allowed_extensions) -contains 'lumi-focus@test') 'Lumi Focus was not allowed to talk to the helper.'
    $registered = (Get-Item -LiteralPath $hostKey).GetValue('')
    Assert-True (Test-SameFile $registered (Join-Path $root 'native-host\lumi_focus.json')) ('Firefox was not pointed at the helper note. registered=' + $registered)
    Assert-True (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Mozilla\NativeMessagingHosts\lumi_focus')) 'Setup wrote a machine-wide Firefox key.'
    Assert-True (-not (Test-Path -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Mozilla\NativeMessagingHosts\lumi_focus')) 'Setup wrote a 32-bit machine-wide Firefox key.'
    $programs = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    Assert-True (Test-Path -LiteralPath (Join-Path $programs 'Install Lumi.lnk')) 'Setup shortcut is missing.'
    Assert-True (Test-Path -LiteralPath (Join-Path $programs 'Uninstall Lumi.lnk')) 'Uninstall shortcut is missing.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $programs 'Lumi Setup.lnk'))) 'The old setup shortcut is still there.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $programs 'Remove Lumi.lnk'))) 'The old remove shortcut is still there.'
    $shellLink = New-Object -ComObject WScript.Shell
    $removeLink = $shellLink.CreateShortcut((Join-Path $programs 'Uninstall Lumi.lnk'))
    Assert-True ($removeLink.TargetPath -like '*Uninstall-Lumi.exe') ('Uninstall does not open the program. target=' + $removeLink.TargetPath)
    Assert-True ($removeLink.TargetPath -notlike '*powershell*') 'Uninstall still opens PowerShell.'
    Assert-True ($removeLink.IconLocation -like '*Uninstall-Lumi.exe*') 'Uninstall does not use the Lumi icon.'
    $settings = [System.IO.File]::ReadAllText((Join-Path $root 'settings.json')) | ConvertFrom-Json
    Assert-True ($settings.mode -eq 'thorough') 'A finished setup did not choose Thorough.'
    Assert-True ($settings.model -eq 'lumi-ci-tiny') 'The setup did not record the model it downloaded.'
    Assert-True ($settings.fallbackMode -eq 'balanced') 'Thorough fallback is not Balanced.'
    Assert-True ($settings.reopenLastClosedShortcut.windows -eq 'Ctrl+Alt+S') 'Settings shortcut is not Ctrl+Alt+S.'
    Assert-True ($settings.collectPersonalData -eq $false) 'Settings allow personal data collection.'
    $defaultsOnDisk = [System.IO.File]::ReadAllText((Join-Path $root 'default-settings.json')) | ConvertFrom-Json
    Assert-True ($defaultsOnDisk.model -eq 'gemma3:4b') 'The default model file was overwritten.'
    $origins = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
    Assert-True ($origins -eq (Merge-OllamaOrigins -Current $savedOrigins -Required 'moz-extension://*')) 'Firefox was not allowed to reach the model.'
    $log = [System.IO.File]::ReadAllText((Join-Path $root 'logs\install.log'))
    Assert-True ($log.Contains('Step 1 of 5')) 'Step 1 was not recorded.'
    Assert-True ($log.Contains('Saving Lumi on this computer')) 'Save step was not recorded.'
    Assert-True ($log.Contains('Step 2 of 5')) 'Step 2 was not recorded.'
    Assert-True ($log.Contains('Downloading Ollama')) 'Ollama step was not recorded.'
    Assert-True ($log.Contains('Step 3 of 5')) 'Step 3 was not recorded.'
    Assert-True ($log.Contains('Starting Ollama')) 'Start step was not recorded.'
    Assert-True ($log.Contains('Step 4 of 5')) 'Step 4 was not recorded.'
    Assert-True ($log.Contains('Getting Gemma ready')) 'Model step was not recorded.'
    Assert-True ($log.Contains('Step 5 of 5')) 'Step 5 was not recorded.'
    Assert-True ($log.Contains('Checking that Lumi can talk to Gemma')) 'The model check step was not recorded.'
    Assert-True ($log.Contains('api/show')) 'The model check did not run.'
    $browserStatus = [System.IO.File]::ReadAllText((Join-Path $root 'install-status.json')) | ConvertFrom-Json
    Assert-True ($browserStatus.screen -eq 'complete') 'The browser was not told that setup finished.'
    Assert-True ([int]$browserStatus.step -eq 5) 'The browser was not told the last step.'
    Assert-True ([int]$browserStatus.total -eq 5) 'The browser was not told how many steps there are.'
    Assert-True ($log.Contains('VERYSILENT')) 'Program output was not kept in the log.'
    Assert-True ($log.Contains('pull lumi-ci-tiny')) 'Model download output was not kept in the log.'
    Assert-True ((Get-Content -LiteralPath (Join-Path $ollamaDir 'setup-count.txt') -Raw).Trim() -eq '1') 'Ollama setup did not run once.'
    Assert-True ((Get-Content -LiteralPath (Join-Path $ollamaDir 'pull-count.txt') -Raw).Trim() -eq '1') 'The model was not downloaded once.'
    $started = $false
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline) {
        $marker = Join-Path $ollamaDir 'backend-started.txt'
        if (Test-Path -LiteralPath $marker) {
            $started = ([System.IO.File]::ReadAllText($marker).Contains('moz-extension://*'))
            break
        }
        Start-Sleep -Milliseconds 200
    }
    Assert-True $started 'The background program did not see the Firefox permission.'
    Assert-True (Test-OllamaCorsAllowed -BaseUrl 'http://127.0.0.1:11434') 'Firefox was not allowed to reach the model.'
    $state = Read-LumiJsonFile -Path (Join-Path $root 'install-state.json')
    $cleanupPids.Add([int]$state['backendPid'])

    $ping = Send-NativeMessage -Exe $helperPath -Json '{"action":"getSettings"}'
    Assert-True ($ping.ok -eq $true) 'Helper did not answer.'
    $installStatus = Send-NativeMessage -Exe $helperPath -Json '{"action":"getInstallStatus"}'
    Assert-True ($installStatus.ok -eq $true) 'Helper did not report the installer step.'
    Assert-True ([string]$installStatus.screen -eq 'complete') 'Helper did not tell the browser that setup finished.'
    Assert-True ($ping.shortcut -eq 'Ctrl+Alt+S') 'Helper shortcut is not Ctrl+Alt+S.'
    Assert-True ($ping.mode -eq 'thorough') 'Helper mode is not Thorough.'
    Assert-True ($ping.fallbackMode -eq 'balanced') 'Helper fallback is not Balanced.'
    Assert-True ($ping.settings.collectPersonalData -eq $false) 'Helper reported data collection.'
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $blocked = Send-NativeMessage -Exe $helperPath -Json '{"action":"classify","title":"SECRET-TITLE-DO-NOT-LOG","url":"http://example.test/page","ollamaBaseUrl":"http://example.test:9"}'
    $watch.Stop()
    Assert-True ($blocked.fallback -eq $true -and $blocked.mode -eq 'balanced') 'A non-local model was used.'
    Assert-True ($watch.Elapsed.TotalSeconds -lt 5) 'A non-local model call waited too long.'
    $chatJson = '{"message":{"role":"assistant","content":"close"}}'
    $chatServer = Start-LocalByteServer -Payload ([System.Text.Encoding]::UTF8.GetBytes($chatJson))
    $servers.Add($chatServer)
    $chatUrl = 'http://127.0.0.1:' + $chatServer.Port + '/api/chat'
    $good = Send-NativeMessage -Exe $helperPath -Json ('{"action":"classify","title":"SECRET-TITLE-DO-NOT-LOG","url":"http://127.0.0.1/page","ollamaBaseUrl":"' + $chatUrl + '"}')
    Assert-True ($good.ok -eq $true -and $good.fallback -eq $false -and $good.mode -eq 'thorough' -and $good.decision -eq 'close') 'The model path did not return a Thorough answer.'
    $helperLog = ''
    $helperLogPath = Join-Path $root 'logs\helper.log'
    if (Test-Path -LiteralPath $helperLogPath) { $helperLog = [System.IO.File]::ReadAllText($helperLogPath) }
    Assert-True (-not $helperLog.Contains('SECRET-TITLE-DO-NOT-LOG')) 'The helper stored a page title.'

    $edited = Read-LumiJsonFile -Path (Join-Path $root 'settings.json')
    $edited['mode'] = 'light'
    if ($edited.ContainsKey('closeDistractingTabs')) { $edited.Remove('closeDistractingTabs') | Out-Null }
    Write-LumiJsonFile -Object $edited -Path (Join-Path $root 'settings.json')
    $again = Invoke-LumiChild -InstallerArgs @(
        '-Silent', '-AcceptConsent', '-AllowUnsignedOllamaSetup', '-InstallRoot', $root,
        '-OllamaSetupUrl', $setupUrl, '-OllamaProgramDir', $ollamaDir,
        '-Model', 'lumi-ci-tiny', '-FirefoxExecutable', $common.FirefoxExecutable,
        '-FirefoxProfileRoot', $profile, '-ResultPath', (Join-Path $work 'rerun.json')
    )
    Assert-True ($again.ExitCode -eq 0) ('Running setup again failed: ' + $again.Stdout + $again.Stderr)
    Assert-CleanOutput $again.Stdout
    $rerunSettings = [System.IO.File]::ReadAllText((Join-Path $root 'settings.json')) | ConvertFrom-Json
    Assert-True ($rerunSettings.mode -eq 'light') 'Running setup again replaced a chosen mode.'
    Assert-True ($rerunSettings.closeDistractingTabs -eq $true) 'Running setup again dropped a missing setting.'
    Assert-True ((Get-Content -LiteralPath (Join-Path $ollamaDir 'setup-count.txt') -Raw).Trim() -eq '1') 'Ollama setup ran again.'
    Assert-True ((Get-Content -LiteralPath (Join-Path $ollamaDir 'pull-count.txt') -Raw).Trim() -eq '1') 'The model downloaded again.'
    $rerunLog = [System.IO.File]::ReadAllText((Join-Path $root 'logs\install.log'))
    $lastRun = $rerunLog.Substring($rerunLog.LastIndexOf('RUN BEGIN'))
    Assert-True ($lastRun.Contains('Model is already on this computer')) 'A second run downloaded the model again.'
    Assert-True ($lastRun.Contains('Starting Ollama')) 'A second run did not restart the background program.'
    Assert-True ($lastRun.Contains('api/show')) 'A second run skipped the model check.'
    Assert-True (Test-OllamaCorsAllowed -BaseUrl 'http://127.0.0.1:11434') 'Firefox was not allowed to reach the model after a restart.'
    Assert-True ($lastRun.Contains('Ollama is already on this computer')) 'A second run downloaded Ollama again.'
    $kept = Send-NativeMessage -Exe $helperPath -Json '{"action":"getSettings"}'
    Assert-True ($kept.mode -eq 'light') 'Helper forgot the chosen mode.'
    Assert-True ($kept.shortcut -eq 'Ctrl+Alt+S') 'Helper lost Ctrl+Alt+S.'
    Assert-True ($kept.settings.closeDistractingTabs -eq $true) 'Helper did not fill a missing setting.'

    $layout = Get-LumiLayout
    Assert-Pixel -Path (Join-Path $shots '01-consent.png') -X 8 -Y 8 -Red 30 -Green 34 -Blue 42 -Message 'Consent background'
    Assert-Pixel -Path (Join-Path $shots '01-consent.png') -X 260 -Y 496 -Red 106 -Green 140 -Blue 175 -Message 'Continue button'
    Assert-Pixel -Path (Join-Path $shots '05-complete.png') -X $layout.CharacterX -Y $layout.CharacterY -Red 163 -Green 190 -Blue 140 -Message 'Happy Lumi'
    Assert-Pixel -Path (Join-Path $shots '07-ready.png') -X $layout.CharacterX -Y $layout.CharacterY -Red 106 -Green 140 -Blue 175 -Message 'Ready Lumi'
    Assert-Pixel -Path (Join-Path $shots '02-downloading-ollama.png') -X $layout.CharacterX -Y $layout.CharacterY -Red 163 -Green 190 -Blue 140 -Message 'Working Lumi'
    foreach ($name in @('01-consent.png', '02-downloading-ollama.png', '03-downloading-model.png', '04-starting-backend.png', '05-complete.png', '06-fade.png', '07-ready.png')) {
        $file = Join-Path $shots $name
        Assert-True ((Test-Path -LiteralPath $file) -and ((Get-Item -LiteralPath $file).Length -gt 1500)) ('Screenshot missing: ' + $name)
        Assert-GentleBitmap -Path $file
    }
    Assert-GentleBitmap -Path (Join-Path $unverifiedShots 'error.png')
    Assert-GentleBitmap -Path (Join-Path $modelShots 'error.png')
    Assert-GentleBitmap -Path (Join-Path $unverifiedShots 'error-fade.png')

    $remove = Invoke-LumiChild -InstallerArgs @('-Silent', '-Uninstall', '-RemoveOllama', '-InstallRoot', $root, '-ResultPath', (Join-Path $work 'remove.json'))
    Assert-True ($remove.ExitCode -eq 0) 'Remove failed.'
    Assert-CleanOutput $remove.Stdout
    Assert-True (-not (Test-Path -LiteralPath $root)) 'Lumi files remained.'
    Assert-True (-not (Test-Path -LiteralPath $ollamaDir)) 'Ollama files installed by setup remained.'
    Assert-True (-not (Test-Path -LiteralPath $hostKey)) 'Firefox helper registration remained.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $programs 'Install Lumi.lnk'))) 'Setup shortcut remained.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $programs 'Uninstall Lumi.lnk'))) 'Uninstall shortcut remained.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $programs 'Uninstall Lumi and Ollama.lnk'))) 'The Ollama uninstall shortcut remained.'
    $afterOrigins = [Environment]::GetEnvironmentVariable('OLLAMA_ORIGINS', 'User')
    if ([string]::IsNullOrEmpty($savedOrigins)) { Assert-True ([string]::IsNullOrEmpty($afterOrigins)) 'Firefox permission was not cleared.' }
    else { Assert-True ($afterOrigins -eq $savedOrigins) 'The previous Firefox permission was not restored.' }
    if ($state.ContainsKey('backendPid')) {
        $alive = Get-Process -Id ([int]$state['backendPid']) -ErrorAction SilentlyContinue
        Assert-True (-not $alive) 'The background program remained.'
    }
    $removeAgain = Invoke-LumiChild -InstallerArgs @('-Silent', '-Uninstall', '-InstallRoot', $root)
    Assert-True ($removeAgain.ExitCode -eq 0) 'Remove was not safe to run twice.'

    $logDest = Join-Path $repo 'tests\out\logs'
    New-Item -ItemType Directory -Force -Path $logDest | Out-Null
    foreach ($pair in @(
        @{ Name = 'success.txt'; Text = $run.Stdout },
        @{ Name = 'rerun.txt'; Text = $again.Stdout },
        @{ Name = 'model.txt'; Text = $modelRun.Stdout },
        @{ Name = 'unverified.txt'; Text = $unverified.Stdout }
    )) {
        [System.IO.File]::WriteAllText((Join-Path $logDest $pair.Name), $pair.Text)
    }
    Write-Output 'Installer checks passed.'
} finally {
    Get-Process -Name 'Install-Lumi','Uninstall-Lumi' -ErrorAction SilentlyContinue | ForEach-Object {
        try { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
    foreach ($server in $servers) {
        try { $server.Listener.Stop() } catch {}
        try { $server.PowerShell.Stop() } catch {}
        try { $server.PowerShell.Dispose() } catch {}
        try { $server.Handle.AsyncWaitHandle.Close() } catch {}
    }
    foreach ($processId in $cleanupPids) {
        try { Stop-Process -Id $processId -Force -ErrorAction SilentlyContinue } catch {}
    }
    if ($null -ne $savedHost) {
        try { Register-LumiNativeHost -HostName 'lumi_focus' -ManifestPath $savedHost } catch {}
    } else {
        try { Unregister-LumiNativeHost -HostName 'lumi_focus' } catch {}
    }
    try { Set-UserOllamaOrigins -Value $savedOrigins } catch {
        try { [Environment]::SetEnvironmentVariable('OLLAMA_ORIGINS', $savedOrigins, 'User') } catch {}
    }
    if (Test-Path -LiteralPath $work) {
        try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    }
}

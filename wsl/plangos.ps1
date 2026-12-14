# plangos.ps1 - plangOS's desktop on this Windows PC, as its own WSL distro. Run it, and a desktop window opens.
#   powershell -ExecutionPolicy Bypass -File plangos.ps1            install (first time), then start
#   powershell -ExecutionPolicy Bypass -File plangos.ps1 -Update    new plang, bot and apps; chat, keys and built apps stay
#   powershell -ExecutionPolicy Bypass -File plangos.ps1 -Remove    take the distro and the shortcut away again
# Nothing else on the PC changes. The distro cannot see C: and cannot start Windows programs.
# Beside this script: plangos-wsl.tar.gz (made by build-package.sh).
# A distro is this script's only if WSL has it registered in this script's own folder. Any other distro, also one with
# the same name (WSL ignores case: "plangOS" is "PlangOS"), is never started, changed or removed.
param(
    [string]$Package = '',
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')][string]$Name = 'plang-desktop',
    [switch]$Remove,
    [switch]$Update,
    # -Update with only the files plang changed: the coder's release folder's delta.zip (…\releases\<version>\delta.zip), copied from there
    [string]$RuntimeDelta = ''
)
$ErrorActionPreference = 'Stop'
if (-not $Package) { $Package = Join-Path $PSScriptRoot 'plangos-wsl.tar.gz' }
$home_ = Join-Path $env:LOCALAPPDATA "plang-desktop\$Name"
$location = Join-Path $home_ 'distro'
$done = Join-Path $home_ 'installed'
$ico = Join-Path $home_ 'plangos.ico'
# what the icons and plang:// run: it only starts plangOS and takes no parameters, so nothing in a link reaches anything
$open = Join-Path $home_ 'open.ps1'
$run = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$open`""
$scheme = 'HKCU:\Software\Classes\plang'
# a second install, under another -Name, takes neither the plain name plangOS nor plang://
$main = $Name -eq 'plang-desktop'
$folders = [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs')

$shell = New-Object -ComObject WScript.Shell
# a shortcut or a plang:// handler is ours only if it runs this install's open.ps1
function Test-OurShortcut($path) { (Test-Path -LiteralPath $path) -and $shell.CreateShortcut($path).Arguments -eq $run }
function Test-OurScheme {
    $command = Get-ItemProperty -LiteralPath "$scheme\shell\open\command" -ErrorAction SilentlyContinue
    $command -and $command.'(default)' -eq "powershell.exe $run"
}
# the shortcut of an earlier version of this script
function Remove-OldShortcut {
    $old = Join-Path $folders[1] "$Name.lnk"
    if (Test-Path -LiteralPath $old) {
        $s = $shell.CreateShortcut($old)
        if ($s.Description -eq 'plangOS desktop' -and $s.Arguments -like "*plangos.ps1`" -Name $Name") { Remove-Item -LiteralPath $old }
    }
}

# what WSL has under this name (read from its registry list: nothing is started), or nothing
function Get-Registered {
    Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ItemProperty -LiteralPath $_.PSPath } |
        Where-Object { $_.DistributionName -eq $Name }
}
function Test-Ours($distro) {
    $base = ($distro.BasePath -replace '^\\\\\?\\', '').TrimEnd('\')
    $base -eq [IO.Path]::GetFullPath($location).TrimEnd('\')
}
# vault.txt beside this script (not part of any package): this machine fetches its keys from that vault
function Get-Vault {
    $file = Join-Path $PSScriptRoot 'vault.txt'
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    $vault = (Get-Content -LiteralPath $file -Raw).Trim()
    if ($vault -notmatch '^[0-9a-f]{64}$') { throw "$file does not hold a vault address." }
    $vault
}
function Invoke-Wsl { wsl.exe @args; if ($LASTEXITCODE) { throw "wsl $($args -join ' ') failed ($LASTEXITCODE)" } }

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL is not on this PC. In an administrator PowerShell: wsl --install --no-distribution, restart, then run this again."
}
$distro = Get-Registered
if ($distro -and -not (Test-Ours $distro)) {
    throw "WSL already has a distro called '$($distro.DistributionName)' (in $($distro.BasePath)) that this script did not make. It is left alone. Run again with another name: -Name <name>."
}
if ($Remove) {
    if ($distro) {
        Write-Host "This deletes plangOS ($Name) with its chat, its apps, what it has learned and its key approvals."
        Write-Host 'To get a new version and keep them: -Update.'
        if ((Read-Host 'Type yes to delete') -ne 'yes') { Write-Host 'Nothing was removed.'; return }
        Invoke-Wsl --unregister $Name
    }
    foreach ($folder in $folders) {
        foreach ($file in 'plangOS.lnk', "plangOS ($Name).lnk") {
            $path = Join-Path $folder $file
            if (Test-OurShortcut $path) { Remove-Item -LiteralPath $path }
        }
    }
    Remove-OldShortcut
    if (Test-OurScheme) { Remove-Item -LiteralPath $scheme -Recurse }
    Remove-Item -LiteralPath $done, $open, $ico -ErrorAction SilentlyContinue
    Write-Host "plangOS is removed ($Name)."
    return
}

if ($distro -and -not (Test-Path -LiteralPath $done)) {
    throw "$Name was not set up to the end last time. Remove it and run again: -Remove (with the same -Name)."
}
# nothing to update on a first install
if (-not $distro) { $Update = $false }
if (-not $distro) {
    if (-not (Test-Path -LiteralPath $Package)) { throw "$Package is missing (it belongs next to this script)." }
    Write-Host "Installing plangOS (Debian, then plang). A few minutes."
    New-Item -ItemType Directory -Force -Path $home_ | Out-Null
    # --name and --location need a current WSL: wsl --update
    # wsl's own "Distribution successfully installed, launch it with ..." would read as the person's turn: hidden
    Write-Host 'Getting Debian ...'
    Invoke-Wsl --install -d Debian --name $Name --location $location --no-launch | Out-Null
    Write-Host 'Setting up plangOS. Nothing to do: its window opens by itself when this is done.'
    $distro = Get-Registered
    if (-not $distro -or -not (Test-Ours $distro)) { throw "WSL did not register $Name in $location; nothing more is done." }
    $full = (Resolve-Path -LiteralPath $Package).Path
    $linux = '/mnt/' + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/')
    $vault = Get-Vault
    Invoke-Wsl -d $Name -u root -- bash -c "mkdir -p /tmp/plangos && tar -xzf '$linux' -C /tmp/plangos && bash /tmp/plangos/setup.sh /tmp/plangos $vault"
    # wsl.conf (written by setup.sh: no C:, no Windows programs, systemd) counts from the next start
    Invoke-Wsl --terminate $Name
    Set-Content -LiteralPath $done -Value (Get-Date -Format o)
}

if ($Update) {
    $patchFile = $Package -replace '\.tar\.gz$', '.patch.tar.gz'
    $deltaEnv = ''
    if ($RuntimeDelta) {
        # plang's own changed files come straight from the coder's release folder (a couple of MB), the bot and apps from the
        # small package: no 150 MB package is made or copied for an update
        if (-not (Test-Path -LiteralPath $RuntimeDelta)) { throw "$RuntimeDelta is missing." }
        if (-not (Test-Path -LiteralPath $patchFile)) { throw "$patchFile is missing (the small package belongs next to this script)." }
        $rid = Split-Path -Leaf (Split-Path -Parent (Resolve-Path -LiteralPath $RuntimeDelta).Path)
        if ($rid -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw "the release folder's name ($rid) is not a plain name." }
        $deltaEnv = "RUNTIME_DELTA=/var/tmp/plangos-runtime-delta.zip RUNTIME_ID=$rid "
    }
    elseif (-not (Test-Path -LiteralPath $Package)) { throw "$Package is missing (it belongs next to this script)." }
    $vault = Get-Vault
    Write-Host 'Updating plangOS. Chat, keys and built apps stay.'
    # the distro cannot see C:, so the package is copied into it
    Invoke-Wsl -d $Name -u root -- true
    # plang and .NET are 377 MB of the 425 and change seldom: when the small package (next to the big one) carries the same
    # runtime hash as the machine has, only it is copied
    $patch = $patchFile
    if ($RuntimeDelta) {
        $send = (Resolve-Path -LiteralPath $patch).Path
        Copy-Item -LiteralPath $RuntimeDelta -Destination "\\wsl.localhost\$Name\var\tmp\plangos-runtime-delta.zip" -Force
        Write-Host "Only the files plang changed ($rid) and the small package are copied."
    }
    else {
        $send = (Resolve-Path -LiteralPath $Package).Path
    }
    if (-not $RuntimeDelta -and (Test-Path -LiteralPath $patch)) {
        # no 2>$null on a native command: Windows PowerShell 5.1 ends the script on its stderr when ErrorActionPreference is Stop.
        # The file may not be there (a machine from before this): sh says nothing and the answer is empty
        $before = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $want = ((tar.exe -xzOf $patch ./RUNTIME.sha | Out-String)).Trim()
        $have = ((wsl.exe -d $Name -u root -- sh -c 'cat /opt/plang/RUNTIME.sha 2>/dev/null || true' | Out-String) -replace "`0", '').Trim()
        $ErrorActionPreference = $before
        $global:LASTEXITCODE = 0
        if ($want -and ($want -eq $have)) { $send = (Resolve-Path -LiteralPath $patch).Path; Write-Host "Same plang and .NET as on the machine ($want): only the bot and the apps are copied." }
    }
    Copy-Item -LiteralPath $send -Destination "\\wsl.localhost\$Name\var\tmp\plangos-wsl.tar.gz" -Force
    Invoke-Wsl -d $Name -u root -- bash -c "rm -rf /var/tmp/plangos && mkdir -p /var/tmp/plangos && tar -xzf /var/tmp/plangos-wsl.tar.gz -C /var/tmp/plangos && ${deltaEnv}bash /var/tmp/plangos/setup.sh /var/tmp/plangos $vault && rm -rf /var/tmp/plangos /var/tmp/plangos-wsl.tar.gz"
    # the distro is restarted only when wsl.conf changed (setup.sh leaves a marker): otherwise it keeps running, and plangOS
    # (its service, stopped by setup.sh) is started below. A restart of the distro is seconds the person waits for
    $before = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $restart = ((wsl.exe -d $Name -u root -- sh -c 'if [ -e /var/lib/plangos/restart-wsl ]; then rm -f /var/lib/plangos/restart-wsl; echo yes; fi' | Out-String) -replace "`0", '').Trim()
    $ErrorActionPreference = $before
    $global:LASTEXITCODE = 0
    if ($restart -eq 'yes') { Invoke-Wsl --terminate $Name }
    Remove-Item -LiteralPath $ico -ErrorAction SilentlyContinue
}

# the icon comes out of the package (also on a later run of a newer script over an installed plangOS)
if (-not (Test-Path -LiteralPath $ico) -and (Test-Path -LiteralPath $Package)) { tar.exe -xzf $Package -C $home_ ./plangos.ico }

# the distro runs as long as one program in it does: this one, hidden, until `wsl --terminate`. It also starts plangOS
# (the service), which ended when the person closed its window: starting a service that runs does nothing
# One keep-alive: plang-keepalive is `sleep` under a name of its own (setup.sh links it), so it is told from any other sleep, and
# the check does not find this shell's own text (pgrep -x looks at the process name only). With none running this process becomes it
$inside = "systemctl start plangos || { sleep 3; systemctl start plangos; }; pgrep -x plang-keepalive >/dev/null && exit 0; exec /usr/local/bin/plang-keepalive infinity"
Set-Content -LiteralPath $open -Value "Start-Process -WindowStyle Hidden -FilePath wsl.exe -ArgumentList '-d', '$Name', '-u', 'root', '--exec', '/bin/sh', '-c', '`"$inside`"'"

# icons on the desktop and in the Start menu. Someone else's plangOS.lnk stays as it is
# a second install (another -Name) gets none: two plangOS icons only confuse
foreach ($folder in $(if ($main) { $folders })) {
    $path = Join-Path $folder 'plangOS.lnk'
    if ((Test-Path -LiteralPath $path) -and -not (Test-OurShortcut $path)) { $path = Join-Path $folder "plangOS ($Name).lnk" }
    $s = $shell.CreateShortcut($path)
    $s.TargetPath = 'powershell.exe'
    $s.Arguments = $run
    $s.Description = 'plangOS'
    $s.WindowStyle = 7   # minimised: powershell's window does not flash up
    if (Test-Path -LiteralPath $ico) { $s.IconLocation = "$ico,0" }
    $s.Save()
}
Remove-OldShortcut

# plang:// opens plangOS, for this user. What follows plang:// is not read
if (-not $main) {
} elseif ((Test-Path -LiteralPath 'Registry::HKEY_CLASSES_ROOT\plang') -and -not (Test-OurScheme)) {
    Write-Host 'plang:// already opens another program on this PC: left as it is.'
} else {
    New-Item -Path "$scheme\shell\open\command" -Force | Out-Null
    Set-ItemProperty -LiteralPath $scheme -Name '(default)' -Value 'URL:plang'
    Set-ItemProperty -LiteralPath $scheme -Name 'URL Protocol' -Value ''
    Set-ItemProperty -LiteralPath "$scheme\shell\open\command" -Name '(default)' -Value "powershell.exe $run"
    if (Test-Path -LiteralPath $ico) {
        New-Item -Path "$scheme\DefaultIcon" -Force | Out-Null
        Set-ItemProperty -LiteralPath "$scheme\DefaultIcon" -Name '(default)' -Value "$ico,0"
    }
}

& $open
Write-Host 'plangOS is starting: its desktop window opens by itself. Next time: the plangOS icon on the desktop.'
Write-Host 'To keep it on the taskbar: find plangOS in the Start menu, right-click it, "Pin to taskbar".'

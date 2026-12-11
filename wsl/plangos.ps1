# plangos.ps1 - plangOS's desktop on this Windows PC, as its own WSL distro. Run it, and a desktop window opens.
#   powershell -ExecutionPolicy Bypass -File plangos.ps1            install (first time), then start
#   powershell -ExecutionPolicy Bypass -File plangos.ps1 -Remove    take the distro and the shortcut away again
# Nothing else on the PC changes. The distro cannot see C: and cannot start Windows programs.
# Beside this script: plangos-wsl.tar.gz (made by build-package.sh).
# A distro is this script's only if WSL has it registered in this script's own folder. Any other distro, also one with
# the same name (WSL ignores case: "plangOS" is "PlangOS"), is never started, changed or removed.
param(
    [string]$Package = '',
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')][string]$Name = 'plang-desktop',
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
if (-not $Package) { $Package = Join-Path $PSScriptRoot 'plangos-wsl.tar.gz' }
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) "$Name.lnk"
$home_ = Join-Path $env:LOCALAPPDATA "plang-desktop\$Name"
$location = Join-Path $home_ 'distro'
$done = Join-Path $home_ 'installed'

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
function Invoke-Wsl { wsl.exe @args; if ($LASTEXITCODE) { throw "wsl $($args -join ' ') failed ($LASTEXITCODE)" } }

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL is not on this PC. In an administrator PowerShell: wsl --install --no-distribution, restart, then run this again."
}
$distro = Get-Registered
if ($distro -and -not (Test-Ours $distro)) {
    throw "WSL already has a distro called '$($distro.DistributionName)' (in $($distro.BasePath)) that this script did not make. It is left alone. Run again with another name: -Name <name>."
}
if ($Remove) {
    if ($distro) { Invoke-Wsl --unregister $Name }
    Remove-Item -LiteralPath $shortcut, $done -ErrorAction SilentlyContinue
    Write-Host "plangOS is removed ($Name)."
    return
}

if ($distro -and -not (Test-Path -LiteralPath $done)) {
    throw "$Name was not set up to the end last time. Remove it and run again: -Remove (with the same -Name)."
}
if (-not $distro) {
    if (-not (Test-Path -LiteralPath $Package)) { throw "$Package is missing (it belongs next to this script)." }
    Write-Host "Installing plangOS (Debian, then plang). A few minutes."
    New-Item -ItemType Directory -Force -Path $home_ | Out-Null
    # --name and --location need a current WSL: wsl --update
    Invoke-Wsl --install -d Debian --name $Name --location $location --no-launch
    $distro = Get-Registered
    if (-not $distro -or -not (Test-Ours $distro)) { throw "WSL did not register $Name in $location; nothing more is done." }
    $full = (Resolve-Path -LiteralPath $Package).Path
    $linux = '/mnt/' + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/')
    # vault.txt beside this script (not part of any package): this machine fetches its keys from that vault
    $vault = ''
    $vaultFile = Join-Path $PSScriptRoot 'vault.txt'
    if (Test-Path -LiteralPath $vaultFile) {
        $vault = (Get-Content -LiteralPath $vaultFile -Raw).Trim()
        if ($vault -notmatch '^[0-9a-f]{64}$') { throw "$vaultFile does not hold a vault address." }
    }
    Invoke-Wsl -d $Name -u root -- bash -c "mkdir -p /tmp/plangos && tar -xzf '$linux' -C /tmp/plangos && bash /tmp/plangos/setup.sh /tmp/plangos $vault"
    # wsl.conf (written by setup.sh: no C:, no Windows programs, systemd) counts from the next start
    Invoke-Wsl --terminate $Name
    Set-Content -LiteralPath $done -Value (Get-Date -Format o)

    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    $s.TargetPath = 'powershell.exe'
    $s.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Name $Name"
    $s.Description = 'plangOS desktop'
    $s.Save()
}

# the distro runs as long as one program in it does: this one, hidden, until `wsl --terminate`
Start-Process -WindowStyle Hidden -FilePath wsl.exe -ArgumentList '-d', $Name, '--exec', '/usr/bin/sleep', 'infinity'
Write-Host "plangOS is starting: its desktop window opens by itself (also in the Start menu: $Name)."

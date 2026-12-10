# plangos.ps1 - plangOS's desktop on this Windows PC, as its own WSL distro. Run it, and a desktop window opens.
#   powershell -ExecutionPolicy Bypass -File plangos.ps1            install (first time), then start
#   powershell -ExecutionPolicy Bypass -File plangos.ps1 -Remove    take the distro and the shortcut away again
# Nothing else on the PC changes. The distro cannot see C: and cannot start Windows programs.
# Beside this script: plangos-wsl.tar.gz (made by build-package.sh).
param(
    [string]$Package = '',
    [string]$Name = 'plangOS',
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
if (-not $Package) { $Package = Join-Path $PSScriptRoot 'plangos-wsl.tar.gz' }
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'plangOS.lnk'

function Test-Distro { (wsl.exe --list --quiet) -replace "`0", '' | Where-Object { $_.Trim() -eq $Name } }
function Invoke-Wsl { wsl.exe @args; if ($LASTEXITCODE) { throw "wsl $($args -join ' ') failed ($LASTEXITCODE)" } }

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    throw "WSL is not on this PC. In an administrator PowerShell: wsl --install --no-distribution, restart, then run this again."
}
if ($Remove) {
    if (Test-Distro) { Invoke-Wsl --unregister $Name }
    Remove-Item -LiteralPath $shortcut -ErrorAction SilentlyContinue
    Write-Host "$Name is removed."
    return
}

if (-not (Test-Distro)) {
    if (-not (Test-Path -LiteralPath $Package)) { throw "$Package is missing (it belongs next to this script)." }
    Write-Host "Installing $Name (Debian, then plang). A few minutes."
    # --name needs a current WSL: wsl --update
    Invoke-Wsl --install -d Debian --name $Name --no-launch
    $full = (Resolve-Path -LiteralPath $Package).Path
    $linux = '/mnt/' + $full.Substring(0, 1).ToLower() + $full.Substring(2).Replace('\', '/')
    Invoke-Wsl -d $Name -u root -- bash -c "mkdir -p /tmp/plangos && tar -xzf '$linux' -C /tmp/plangos && bash /tmp/plangos/setup.sh /tmp/plangos"
    # wsl.conf (written by setup.sh: no C:, no Windows programs, systemd) counts from the next start
    Invoke-Wsl --terminate $Name

    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    $s.TargetPath = 'powershell.exe'
    $s.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $s.Description = 'plangOS desktop'
    $s.Save()
}

# the distro runs as long as one program in it does: this one, hidden, until `wsl --terminate`
Start-Process -WindowStyle Hidden -FilePath wsl.exe -ArgumentList '-d', $Name, '--exec', '/usr/bin/sleep', 'infinity'
Write-Host "$Name is starting: its desktop window opens by itself (also in the Start menu: plangOS)."

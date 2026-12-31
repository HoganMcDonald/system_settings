<#
.SYNOPSIS
    One-line installer for the Windows laptop. Paste into PowerShell:

        irm https://raw.githubusercontent.com/HoganMcDonald/system_settings/main/windows/install.ps1 | iex

    To install from another branch, set DOTFILES_BRANCH first and use that branch in the URL:

        $env:DOTFILES_BRANCH='my-branch'; irm https://raw.githubusercontent.com/HoganMcDonald/system_settings/refs/heads/my-branch/windows/install.ps1 | iex

.DESCRIPTION
    1. Elevates itself (UAC prompt) and keeps a copy in %LOCALAPPDATA%\dotfiles-install
    2. Installs WSL; if Windows needs a reboot first, it resumes by itself after you sign in again
    3. Installs Ubuntu 24.04 and creates your Linux user
    4. Asks everything up front: Linux username/password, the Ansible vault password,
       and a GitHub login (gh). Then it runs unattended
    5. Clones the repo to ~/system in Ubuntu and runs bin/bootstrap, which sets up the
       dev environment, writes the Windows configs, and finishes with
       windows/scripts/Setup-Windows.ps1 (apps, kanata, GlazeWM, gaming tweaks)

    Safe to rerun: every step skips work that is already done.
#>

# No param() block and no top-level exit: this file also runs through
# "irm | iex", where both would misbehave or close the user's window.

$ErrorActionPreference = 'Stop'
$DotfilesRepo = 'HoganMcDonald/system_settings'
$DotfilesDistro = 'Ubuntu-24.04'
$DotfilesInstallDir = Join-Path $env:LOCALAPPDATA 'dotfiles-install'
$DotfilesInstaller = Join-Path $DotfilesInstallDir 'install.ps1'
$DotfilesResumeTask = 'dotfiles-install-resume'

function Get-DotfilesBranch {
    param([string[]]$Arguments)
    if ($Arguments -and $Arguments.Count -ge 1 -and $Arguments[0]) { return $Arguments[0] }
    if ($env:DOTFILES_BRANCH) { return $env:DOTFILES_BRANCH }
    return 'main'
}

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Note([string]$Message) { Write-Host "    $Message" }

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Download this script to a file and run that copy elevated. Used when the
# script arrives through "irm | iex", which has no file to elevate or resume.
function Start-FromWeb {
    param([string]$Branch)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Force -Path $DotfilesInstallDir | Out-Null
    $url = "https://raw.githubusercontent.com/$DotfilesRepo/refs/heads/$Branch/windows/install.ps1"
    Write-Step "Downloading the installer ($Branch)"
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $DotfilesInstaller

    $arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$DotfilesInstaller`" `"$Branch`""
    if (Test-Admin) {
        Start-Process powershell.exe -ArgumentList $arguments -NoNewWindow -Wait
    }
    else {
        Write-Note 'Continuing in a new administrator window (accept the UAC prompt).'
        Start-Process powershell.exe -ArgumentList $arguments -Verb RunAs
    }
}

# ------------------------------------------------------------------- WSL --
function Invoke-Native {
    # Run a native command; throw on a non-zero exit code.
    param([string]$Description, [scriptblock]$Command)
    & $Command
    if ($LASTEXITCODE -ne 0) { throw "$Description failed (exit code $LASTEXITCODE)" }
}

function Get-WslDistros {
    $env:WSL_UTF8 = '1'
    $output = & wsl.exe --list --quiet 2>$null
    if ($LASTEXITCODE -ne 0) { return @() }
    return @($output | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ })
}

# Commands passed to WSL must not contain double quotes: Windows PowerShell 5.1
# does not escape them when calling native programs. Use single quotes.

function Invoke-Wsl {
    # Run a bash command in the distro, attached to this console (so prompts and
    # progress show). Do not capture or pipe its output. Throws on failure.
    param([string]$User, [string]$Command)
    & wsl.exe -d $DotfilesDistro -u $User --exec bash -lc $Command
    if ($LASTEXITCODE -ne 0) { throw "Command in WSL failed (exit code $LASTEXITCODE): $Command" }
}

function Test-Wsl {
    # Run a quiet check in the distro; $true when it exits 0.
    param([string]$User, [string]$Command)
    & wsl.exe -d $DotfilesDistro -u $User --exec bash -lc $Command *> $null
    return ($LASTEXITCODE -eq 0)
}

function Send-ToWsl {
    # Pipe text (secrets) into a command in WSL, stripping the CRs Windows adds.
    # Returns $true when the command exits 0.
    param([string]$User, [string]$Text, [string]$Command)
    $OutputEncoding = New-Object System.Text.UTF8Encoding $false
    $Text | & wsl.exe -d $DotfilesDistro -u $User --exec bash -c "tr -d '\r' | { $Command; }" *> $null
    return ($LASTEXITCODE -eq 0)
}

function Register-ResumeTask {
    param([string]$Branch)
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$DotfilesInstaller`" `"$Branch`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskName $DotfilesResumeTask -Action $action -Trigger $trigger `
        -Principal $principal -Force | Out-Null
}

function Unregister-ResumeTask {
    if (Get-ScheduledTask -TaskName $DotfilesResumeTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $DotfilesResumeTask -Confirm:$false
    }
}

# Returns $true when Windows must reboot before WSL can be used.
# WSL 2 needs only the VirtualMachinePlatform feature: current `wsl --install`
# no longer enables Microsoft-Windows-Subsystem-Linux (WSL 1), so requiring it
# made the installer ask for a reboot after every reboot.
function Get-VmPlatformState {
    (Get-WindowsOptionalFeature -Online -FeatureName 'VirtualMachinePlatform').State.ToString()
}

function Test-WslCommand {
    & wsl.exe --version *> $null
    return ($LASTEXITCODE -eq 0)
}

function Install-WslPlatform {
    param([string]$Branch)
    Write-Step 'Checking WSL'
    $marker = Join-Path $env:ProgramData 'dotfiles\wsl-reboot-requested'
    $rebootedOnce = Test-Path $marker

    if ((Get-VmPlatformState) -eq 'Enabled' -and (Test-WslCommand)) {
        Write-Note 'WSL is installed'
        Remove-Item $marker -ErrorAction SilentlyContinue
        & wsl.exe --update *> $null
        return $false
    }

    $needsReboot = $false
    if ((Get-VmPlatformState) -ne 'EnablePending') {
        Write-Note 'Installing WSL'
        & wsl.exe --install --no-distribution | Out-Host
        # 3010 = installed, reboot required
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { throw "wsl --install failed (exit code $LASTEXITCODE)" }
        if ($LASTEXITCODE -eq 3010) { $needsReboot = $true }
    }
    $state = Get-VmPlatformState
    if ($state -ne 'Enabled') { $needsReboot = $true }
    if (-not (Test-WslCommand)) { $needsReboot = $true }

    if (-not $needsReboot) {
        Remove-Item $marker -ErrorAction SilentlyContinue
        return $false
    }

    if ($rebootedOnce) {
        # Never loop: one reboot is all WSL needs. Report what is wrong and carry on;
        # installing Ubuntu will fail with a clearer message if WSL really isn't ready.
        Remove-Item $marker -ErrorAction SilentlyContinue
        Write-Host 'WSL still reports it needs a restart after one restart; continuing anyway.' -ForegroundColor Yellow
        Write-Note "VirtualMachinePlatform: $state"
        Write-Note 'If Ubuntu fails to install: check that SVM Mode is enabled in the BIOS (F2 > Advanced),'
        Write-Note 'then run "wsl --install --no-distribution" by hand and rerun the one-liner.'
        return $false
    }

    New-Item -ItemType Directory -Force -Path (Split-Path $marker) | Out-Null
    Set-Content -Path $marker -Value (Get-Date -Format o)
    Register-ResumeTask -Branch $Branch
    return $true
}

function Install-Distro {
    Write-Step "Installing $DotfilesDistro"
    if ((Get-WslDistros) -contains $DotfilesDistro) {
        Write-Note 'already installed'
        return
    }
    Invoke-Native "wsl --install -d $DotfilesDistro" { wsl.exe --install -d $DotfilesDistro --no-launch }

    # Store-packaged distros register on first launch; register as root so no
    # interactive first-run prompt appears (the user is created below).
    if (-not ((Get-WslDistros) -contains $DotfilesDistro)) {
        $launcher = Get-Command ubuntu2404.exe -ErrorAction SilentlyContinue
        if ($launcher) { Invoke-Native 'Ubuntu first-run setup' { & $launcher.Source install --root } }
    }
    if (-not ((Get-WslDistros) -contains $DotfilesDistro)) {
        throw "$DotfilesDistro did not register. Open 'Ubuntu 24.04' from the Start menu once, then rerun."
    }
}

# --------------------------------------------------------------- prompts --
function Read-Secret([string]$Prompt) {
    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function Read-NewPassword([string]$Prompt) {
    while ($true) {
        $first = Read-Secret $Prompt
        if (-not $first) { Write-Note 'The password cannot be empty.'; continue }
        $second = Read-Secret 'Type it again'
        if ($first -ceq $second) { return $first }
        Write-Note 'The passwords did not match. Try again.'
    }
}

function Get-DefaultLinuxUser {
    $name = ($env:USERNAME.ToLower() -replace '[^a-z0-9_-]', '')
    if ($name -notmatch '^[a-z_]') { $name = "u$name" }
    if ($name.Length -gt 32) { $name = $name.Substring(0, 32) }
    return $name
}

function Get-LinuxUser {
    # The distro's default user, if it is not root.
    $env:WSL_UTF8 = '1'
    $name = (& wsl.exe -d $DotfilesDistro --exec whoami 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and $name -and $name -ne 'root') { return $name }
    return $null
}

function New-LinuxUser {
    Write-Step 'Linux user'
    $existing = Get-LinuxUser
    if ($existing) {
        Write-Note "using existing user '$existing'"
        for ($try = 1; $try -le 3; $try++) {
            $password = Read-Secret "Linux password for '$existing' (for sudo)"
            if (Send-ToWsl -User $existing -Text $password -Command "sudo -S -k -p '' -v") {
                return @{ Name = $existing; Password = $password }
            }
            Write-Note 'That password did not work for sudo.'
        }
        throw "Could not confirm the sudo password for '$existing'."
    }

    $default = Get-DefaultLinuxUser
    do {
        $name = Read-Host "Linux username [$default]"
        if (-not $name) { $name = $default }
        $valid = $name -cmatch '^[a-z_][a-z0-9_-]{0,31}$'
        if (-not $valid) { Write-Note 'Use lowercase letters, digits, - and _ (start with a letter).' }
    } until ($valid)
    $password = Read-NewPassword "New Linux password for '$name' (used for sudo)"

    # | Out-Host: this function returns a value, so command output must not mix in.
    Invoke-Wsl -User root -Command "id -u $name >/dev/null 2>&1 || useradd --create-home --shell /bin/bash --groups sudo,adm $name" | Out-Host
    if (-not (Send-ToWsl -User root -Text "${name}:$password" -Command 'chpasswd')) {
        throw "Could not set the password for '$name'."
    }
    # Make it the default user (keeps any [boot] systemd=true already there).
    Invoke-Wsl -User root -Command "grep -q '^\[user\]' /etc/wsl.conf 2>/dev/null || printf '\n[user]\ndefault=%s\n' $name >> /etc/wsl.conf" | Out-Host
    & wsl.exe --terminate $DotfilesDistro *> $null
    Write-Note "created '$name'"
    return @{ Name = $name; Password = $password }
}

# ---------------------------------------------------------------- setup --
function Install-Prerequisites {
    Write-Step 'Installing base packages in Ubuntu'
    Invoke-Wsl -User root -Command 'export DEBIAN_FRONTEND=noninteractive; apt-get update -qq && apt-get install -y -qq git gh pipx jq python3-apt ca-certificates'
}

function Sync-Repo {
    param([string]$User, [string]$Branch)
    Write-Step "Getting the dotfiles ($Branch)"
    $url = "https://github.com/$DotfilesRepo.git"
    Invoke-Wsl -User $User -Command (
        "if [ -d ~/system/.git ]; then git -C ~/system fetch origin '$Branch' && git -C ~/system checkout '$Branch' && git -C ~/system pull --ff-only origin '$Branch'; " +
        "else git clone --branch '$Branch' $url ~/system; fi")
}

function Set-VaultPassword {
    param([string]$User)
    Write-Step 'Ansible vault password'
    if (Test-Wsl -User $User -Command 'test -s ~/.vault_pass.txt') {
        Write-Note 'already set (~/.vault_pass.txt)'
        return
    }
    $vault = Read-Secret 'Ansible vault password'
    if (-not (Send-ToWsl -User $User -Text $vault -Command 'umask 077; cat > ~/.vault_pass.txt')) {
        throw 'Could not write ~/.vault_pass.txt.'
    }
}

function Connect-GitHub {
    param([string]$User)
    Write-Step 'GitHub login (gh)'
    if (Test-Wsl -User $User -Command 'gh auth status') {
        Write-Note 'already logged in'
        return
    }
    Write-Note 'A one-time code appears below; your browser opens to enter it.'
    Invoke-Wsl -User $User -Command 'GH_BROWSER=/mnt/c/Windows/explorer.exe gh auth login --hostname github.com --git-protocol https --web'
}

function Invoke-Bootstrap {
    param([string]$User, [string]$Password)
    Write-Step 'Running bin/bootstrap (this takes a while)'
    Write-Note 'At the end a second administrator window runs the Windows setup.'
    $passFile = '/tmp/dotfiles-become-pass'
    if (-not (Send-ToWsl -User $User -Text $Password -Command "umask 077; cat > $passFile")) {
        throw 'Could not hand the sudo password to bootstrap.'
    }
    try {
        Invoke-Wsl -User $User -Command "cd ~/system && DOTFILES_BECOME_PASSWORD_FILE=$passFile bin/bootstrap"
    }
    finally {
        Test-Wsl -User $User -Command "rm -f $passFile" | Out-Null
    }
}

function Invoke-Install {
    param([string]$Branch)
    if (-not (Test-Admin)) {
        throw 'Run this from an administrator PowerShell (the web one-liner elevates for you).'
    }
    Unregister-ResumeTask
    Write-Host "Dotfiles installer (branch: $Branch)" -ForegroundColor Green

    if (Install-WslPlatform -Branch $Branch) {
        Write-Host ''
        Write-Host 'Windows needs to restart to finish installing WSL.' -ForegroundColor Yellow
        Write-Host 'After you sign in again, this installer continues by itself.' -ForegroundColor Yellow
        $answer = Read-Host 'Restart now? [Y/n]'
        if ($answer -notmatch '^[nN]') { Restart-Computer -Force }
        return
    }

    Install-Distro
    $linux = New-LinuxUser
    Install-Prerequisites
    Connect-GitHub -User $linux.Name
    Set-VaultPassword -User $linux.Name
    Sync-Repo -User $linux.Name -Branch $Branch
    Invoke-Bootstrap -User $linux.Name -Password $linux.Password

    Write-Host ''
    Write-Host 'Done.' -ForegroundColor Green
    Write-Note 'Sign out and back in, reboot once, and do the manual steps the Windows setup listed.'
    Write-Note 'Open WezTerm (Caps Lock + N) for your Ubuntu shell. Checklist: ~/system/docs/windows-testing.md'
}

# ----------------------------------------------------------------- main --
$DotfilesBranch = Get-DotfilesBranch -Arguments $args
if ([string]::IsNullOrEmpty($PSCommandPath)) {
    # Pasted "irm | iex": fetch a real copy and run that.
    Start-FromWeb -Branch $DotfilesBranch
}
else {
    try {
        Invoke-Install -Branch $DotfilesBranch
    }
    catch {
        Write-Host ''
        Write-Host "Install stopped: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host 'Fix the problem and run the one-liner again; finished steps are skipped.' -ForegroundColor Yellow
    }
    Read-Host 'Press Enter to close' | Out-Null
}

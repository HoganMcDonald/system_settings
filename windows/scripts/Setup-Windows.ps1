#Requires -Version 5.1
<#
.SYNOPSIS
    Windows side of the dotfiles: apps, kanata, GlazeWM at logon, gaming tweaks.

.DESCRIPTION
    Ansible (running in WSL) copies this folder to %LOCALAPPDATA%\dotfiles and
    writes the config files (kanata.kbd, GlazeWM, WezTerm, .wslconfig). This
    script does the parts that need Windows itself:

      1. Install apps with winget (windows\packages.psd1)
      2. Download kanata (hook-based build, no kernel driver)
      3. Register logon tasks for kanata (elevated) and GlazeWM
      4. Registry tweaks: mouse acceleration off, Game Mode on, Game DVR off,
         Office key off, fewer ads; hardware-accelerated GPU scheduling on
      5. Defender exclusion for the WSL virtual disk
      6. Per-game "High performance" GPU preference
      7. Report Secure Boot / TPM / VBS status (Fortnite tournaments need them)

    Safe to rerun. Run elevated; bin/windows-setup in WSL does that for you.

.EXAMPLE
    bin/windows-setup                          # from WSL: everything
    bin/windows-setup -OnlyGamePreferences     # after installing or first launching a game
#>
[CmdletBinding()]
param(
    [switch]$SkipPackages,
    [switch]$SkipTweaks,
    [switch]$SkipDefenderExclusion,
    [switch]$UpdateKanata,
    [switch]$OnlyGamePreferences,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root = Split-Path -Parent $PSScriptRoot          # %LOCALAPPDATA%\dotfiles
$Bin = Join-Path $Root 'bin'
$KanataExe = Join-Path $Bin 'kanata.exe'
$KanataCfg = Join-Path $Root 'kanata\kanata.kbd'
$Problems = New-Object System.Collections.Generic.List[string]

function Write-Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Note([string]$Message) { Write-Host "    $Message" }
function Add-Problem([string]$Message) {
    $Problems.Add($Message)
    Write-Host "    ! $Message" -ForegroundColor Yellow
}

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Set-RegistryValue {
    param(
        [string]$Path,
        [string]$Name,
        $Value,
        [string]$Type = 'DWord'
    )
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# ---------------------------------------------------------------- packages --
function Install-Packages {
    Write-Step 'Installing apps with winget'
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Add-Problem 'winget not found. Update "App Installer" from the Microsoft Store, then rerun.'
        return
    }
    $data = Import-PowerShellDataFile (Join-Path $Root 'packages.psd1')
    foreach ($package in $data.Packages) {
        & winget list --id $package.Id --exact --accept-source-agreements *> $null
        if ($LASTEXITCODE -eq 0) {
            Write-Note "$($package.Name): already installed"
            continue
        }
        $source = if ($package.Source) { $package.Source } else { 'winget' }
        Write-Note "$($package.Name): installing ($($package.Id) from $source)"
        & winget install --id $package.Id --exact --source $source --silent `
            --accept-package-agreements --accept-source-agreements --disable-interactivity
        # -1978335189 = APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE (already current)
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
            Add-Problem "$($package.Name) did not install (winget exit $LASTEXITCODE). Install it from $($package.ManualUrl)"
        }
    }
}

# ------------------------------------------------------------------ kanata --
# Picks the plain Windows build: not the Interception-driver build (a kernel
# driver that anti-cheat can flag), not the cmd-enabled build, not the GUI.
function Select-KanataBinary([string[]]$Names) {
    $plain = @($Names | Where-Object {
            $_ -match '(?i)kanata.*\.exe$' -and $_ -notmatch '(?i)wintercept|interception|cmd_allowed|gui|arm|aarch64'
        })
    $preferred = @($plain | Where-Object { $_ -match '(?i)winiov2' })
    if ($preferred.Count -gt 0) { return $preferred[0] }
    if ($plain.Count -gt 0) { return $plain[0] }
    return $null
}

function Install-Kanata {
    Write-Step 'Installing kanata'
    if ((Test-Path $KanataExe) -and -not $UpdateKanata) {
        Write-Note "already installed ($KanataExe); pass -UpdateKanata to refresh"
        return
    }
    New-Item -ItemType Directory -Force -Path $Bin | Out-Null
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/jtroo/kanata/releases/latest' `
        -Headers @{ 'User-Agent' = 'dotfiles-setup' }
    Write-Note "latest release: $($release.tag_name)"

    $exeName = Select-KanataBinary ($release.assets | ForEach-Object { $_.name })
    $temp = Join-Path $env:TEMP 'dotfiles-kanata'
    Remove-Item -Recurse -Force $temp -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $temp | Out-Null

    if ($exeName) {
        $asset = $release.assets | Where-Object { $_.name -eq $exeName } | Select-Object -First 1
        $downloaded = Join-Path $temp $exeName
        Invoke-WebRequest -UseBasicParsing -Uri $asset.browser_download_url -OutFile $downloaded
    }
    else {
        # Newer releases ship one zip of Windows binaries.
        $zip = $release.assets | Where-Object {
            $_.name -match '(?i)win' -and $_.name -match '\.zip$' -and $_.name -notmatch '(?i)arm|aarch64'
        } | Select-Object -First 1
        if (-not $zip) {
            Add-Problem "No Windows kanata download found in $($release.html_url). Put kanata.exe in $Bin by hand."
            return
        }
        $zipPath = Join-Path $temp $zip.name
        Invoke-WebRequest -UseBasicParsing -Uri $zip.browser_download_url -OutFile $zipPath
        Expand-Archive -Path $zipPath -DestinationPath (Join-Path $temp 'x') -Force
        $files = Get-ChildItem -Recurse -File (Join-Path $temp 'x')
        $exeName = Select-KanataBinary ($files | ForEach-Object { $_.Name })
        if (-not $exeName) {
            Add-Problem "No plain kanata exe inside $($zip.name). Put kanata.exe in $Bin by hand."
            return
        }
        $downloaded = ($files | Where-Object { $_.Name -eq $exeName } | Select-Object -First 1).FullName
    }

    Get-Process kanata* -ErrorAction SilentlyContinue | Stop-Process -Force
    Copy-Item -Force $downloaded $KanataExe
    Write-Note "installed $exeName as $KanataExe"
}

# ------------------------------------------------------------ logon tasks --
function Register-LogonTask {
    param(
        [string]$Name,
        [string]$Execute,
        [string]$Arguments,
        [switch]$Elevated
    )
    $user = "$env:USERDOMAIN\$env:USERNAME"
    $action = if ($Arguments) {
        New-ScheduledTaskAction -Execute $Execute -Argument $Arguments
    }
    else {
        New-ScheduledTaskAction -Execute $Execute
    }
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    $runLevel = if ($Elevated) { 'Highest' } else { 'Limited' }
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel $runLevel
    Register-ScheduledTask -TaskName $Name -TaskPath '\dotfiles\' -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Force | Out-Null
    Write-Note "registered \dotfiles\$Name ($runLevel)"
}

function Find-GlazeWM {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'glzr.io\GlazeWM\glazewm.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\glzr.io\GlazeWM\glazewm.exe')
    )
    foreach ($candidate in $candidates) {
        if (Test-Path $candidate) { return $candidate }
    }
    $found = Get-ChildItem -Path $env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs') `
        -Filter glazewm.exe -Recurse -Depth 4 -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '\\cli\\' } | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

function Register-StartupTasks {
    Write-Step 'Registering logon tasks'
    if (Test-Path $KanataExe) {
        if (-not (Test-Path $KanataCfg)) {
            Add-Problem "$KanataCfg is missing. Run 'bin/bootstrap windows' in WSL first."
        }
        # Elevated so remapping also works in admin windows. conhost --headless
        # hides the console window; --no-wait makes a config error exit (and
        # the task retry) instead of waiting for Enter.
        Register-LogonTask -Name 'kanata' -Elevated `
            -Execute (Join-Path $env:SystemRoot 'System32\conhost.exe') `
            -Arguments "--headless `"$KanataExe`" --cfg `"$KanataCfg`" --no-wait"
    }
    else {
        Add-Problem 'kanata.exe is missing, so it was not added to logon.'
    }

    $glaze = Find-GlazeWM
    if ($glaze) {
        # GlazeWM's manifest asks for uiAccess, which Task Scheduler can't grant when
        # it starts the exe directly (0x800702E4, elevation required). 'start' goes
        # through the shell, which can, and keeps GlazeWM unelevated.
        Register-LogonTask -Name 'glazewm' `
            -Execute (Join-Path $env:SystemRoot 'System32\conhost.exe') `
            -Arguments "--headless cmd.exe /c start `"`" `"$glaze`""
    }
    else {
        Add-Problem 'GlazeWM not found, so it was not added to logon.'
    }
}

function Start-DesktopTools {
    Write-Step 'Starting kanata and GlazeWM'
    Get-Process kanata* -ErrorAction SilentlyContinue | Stop-Process -Force
    foreach ($task in 'kanata', 'glazewm') {
        if (Get-ScheduledTask -TaskPath '\dotfiles\' -TaskName $task -ErrorAction SilentlyContinue) {
            if ($task -eq 'glazewm' -and (Get-Process glazewm -ErrorAction SilentlyContinue)) {
                Write-Note 'GlazeWM already running (it reloads its config with Hyper+F5)'
                continue
            }
            Start-ScheduledTask -TaskPath '\dotfiles\' -TaskName $task
            Write-Note "started $task"
        }
    }
}

# ------------------------------------------------------------------ tweaks --
# The API changes the running taskbar but isn't saved right away; the registry
# value is what Explorer reads when it starts. So set both.
function Set-TaskbarAutoHide {
    Add-Type -Namespace Dotfiles -Name Taskbar -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct AppBarData {
    public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge;
    public int left, top, right, bottom; public IntPtr lParam;
}
[DllImport("shell32.dll")]
public static extern UIntPtr SHAppBarMessage(uint message, ref AppBarData data);
'@ -ErrorAction SilentlyContinue
    $data = New-Object Dotfiles.Taskbar+AppBarData
    $data.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($data)
    $data.lParam = [IntPtr]1    # ABS_AUTOHIDE
    [void][Dotfiles.Taskbar]::SHAppBarMessage(0xA, [ref]$data)    # ABM_SETSTATE

    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3'
    $settings = (Get-ItemProperty $key -ErrorAction SilentlyContinue).Settings
    if ($settings) {
        $settings[8] = $settings[8] -bor 1    # bit 1 = auto-hide
        Set-RegistryValue $key 'Settings' $settings 'Binary'
    }
}

function Set-WindowsTweaks {
    Write-Step 'Applying Windows settings'

    # Raw mouse input: turn off "Enhance pointer precision".
    $mouse = 'HKCU:\Control Panel\Mouse'
    Set-RegistryValue $mouse 'MouseSpeed' '0' 'String'
    Set-RegistryValue $mouse 'MouseThreshold1' '0' 'String'
    Set-RegistryValue $mouse 'MouseThreshold2' '0' 'String'
    Add-Type -Namespace Dotfiles -Name Native -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SystemParametersInfo(uint action, uint param, int[] vparam, uint winIni);
'@ -ErrorAction SilentlyContinue
    # SPI_SETMOUSE (0x4), SPIF_UPDATEINIFILE | SPIF_SENDCHANGE (0x3)
    [void][Dotfiles.Native]::SystemParametersInfo(0x4, 0, [int[]](0, 0, 0), 0x3)
    Write-Note 'mouse acceleration off'

    Set-TaskbarAutoHide
    Write-Note 'taskbar hides until the mouse reaches the bottom edge'

    # {645FF040-...} is the Recycle Bin; 1 = hidden.
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' `
        '{645FF040-5081-101B-9F08-00AA002F954E}' 1
    Write-Note 'Recycle Bin hidden from the desktop'

    # Game Mode on, Game Bar background capture off (NVIDIA App records instead).
    Set-RegistryValue 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
    Set-RegistryValue 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
    Set-RegistryValue 'HKCU:\System\GameConfigStore' 'GameDVR_Enabled' 0
    Set-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR' 'AppCaptureEnabled' 0
    Write-Note 'Game Mode on, Game DVR capture off'

    # Hardware-accelerated GPU scheduling (needs a reboot).
    Set-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2
    Write-Note 'hardware-accelerated GPU scheduling on (after reboot)'

    # The "Office key" (win+ctrl+alt+shift, and +W/+L/+N...) opens Office and
    # LinkedIn. Point its handler at a no-op so Hyper combos stay quiet.
    New-Item -Path 'HKCU:\Software\Classes\ms-officeapp\Shell\Open\Command' -Force -Value 'rundll32' | Out-Null
    Write-Note 'Office key disabled'

    # Fewer ads, suggestions and silently installed apps.
    $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
    foreach ($name in 'SilentInstalledAppsEnabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled',
        'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled',
        'SubscribedContent-353694Enabled', 'SubscribedContent-353696Enabled') {
        Set-RegistryValue $cdm $name 0
    }
    $advanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    Set-RegistryValue $advanced 'Start_IrisRecommendations' 0
    Set-RegistryValue $advanced 'HideFileExt' 0
    Write-Note 'ads and suggestions off, file extensions shown'
}

function Add-WslDefenderExclusion {
    Write-Step 'Excluding the WSL disk from Defender scans'
    $paths = @()
    $wslDir = Join-Path $env:LOCALAPPDATA 'wsl'
    if (Test-Path $wslDir) { $paths += $wslDir }
    $paths += @(Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Packages') -Directory -Filter 'CanonicalGroupLimited*' `
            -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    if ($paths.Count -eq 0) {
        Write-Note 'no WSL disk folder found'
        return
    }
    try {
        Add-MpPreference -ExclusionPath $paths
        $paths | ForEach-Object { Write-Note "excluded $_" }
    }
    catch {
        Add-Problem "Could not add Defender exclusions: $($_.Exception.Message)"
    }
}

# -------------------------------------------------------- game preferences --
function Get-GameExecutables {
    $exes = New-Object System.Collections.Generic.List[string]

    # Epic: every installed game, from the launcher's manifests.
    $manifests = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    Get-ChildItem $manifests -Filter *.item -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $item = Get-Content $_.FullName -Raw | ConvertFrom-Json
            if (-not $item.InstallLocation -or -not $item.LaunchExecutable) { return }
            $launch = Join-Path $item.InstallLocation $item.LaunchExecutable
            if (Test-Path $launch) {
                $exes.Add($launch)
                # Fortnite's launcher starts a separate *-Shipping.exe.
                Get-ChildItem (Split-Path $launch) -Filter '*-Shipping.exe' -ErrorAction SilentlyContinue |
                    ForEach-Object { $exes.Add($_.FullName) }
            }
        }
        catch { }
    }

    # Steam: every fully installed game in every library folder.
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    $libraryFile = if ($steam) { Join-Path $steam 'steamapps\libraryfolders.vdf' }
    if ($libraryFile -and (Test-Path $libraryFile)) {
        $libraries = [regex]::Matches((Get-Content $libraryFile -Raw), '"path"\s+"([^"]+)"') |
            ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
        foreach ($library in $libraries) {
            $manifestFiles = Get-ChildItem (Join-Path $library 'steamapps') -Filter 'appmanifest_*.acf' -ErrorAction SilentlyContinue
            foreach ($file in $manifestFiles) {
                $manifest = Get-Content $file.FullName -Raw
                $state = [int][regex]::Match($manifest, '"StateFlags"\s+"(\d+)"').Groups[1].Value
                $folder = [regex]::Match($manifest, '"installdir"\s+"([^"]+)"').Groups[1].Value
                # StateFlags bit 4 = fully installed.
                if (-not ($state -band 4) -or -not $folder -or $folder -eq 'Steamworks Shared') { continue }
                Get-ChildItem (Join-Path $library "steamapps\common\$folder") -Recurse -Depth 4 -Filter *.exe -ErrorAction SilentlyContinue |
                    Where-Object { $_.FullName -notmatch 'CrashHandler|CrashReport|redist|DXSETUP|dotnet|unins|EasyAntiCheat|BattlEye' } |
                    ForEach-Object { $exes.Add($_.FullName) }
            }
        }
    }

    # Minecraft Java: the launcher downloads its own Java runtime.
    $roots = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Minecraft Launcher\runtime'),
        (Join-Path $env:ProgramFiles 'Minecraft Launcher\runtime'),
        (Join-Path $env:APPDATA '.minecraft\runtime'),
        (Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.4297127D64EC6_8wekyb3d8bbwe\LocalCache\Local\runtime')
    )
    foreach ($root in $roots) {
        if (Test-Path $root) {
            Get-ChildItem $root -Recurse -Filter javaw.exe -ErrorAction SilentlyContinue |
                ForEach-Object { $exes.Add($_.FullName) }
        }
    }
    return $exes | Sort-Object -Unique
}

function Set-GamePreferences {
    Write-Step 'Setting games to the NVIDIA GPU (Settings > Display > Graphics)'
    $key = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
    $exes = @(Get-GameExecutables)
    if ($exes.Count -eq 0) {
        Write-Note 'no games found yet; rerun with -OnlyGamePreferences after installing and launching them'
        return
    }
    foreach ($exe in $exes) {
        Set-RegistryValue $key $exe 'GpuPreference=2;' 'String'
        Write-Note "high performance: $exe"
    }
}

# ---------------------------------------------------------------- security --
function Show-SecurityStatus {
    Write-Step 'Anti-cheat requirements (Fortnite tournaments need Secure Boot, TPM and IOMMU)'
    try { $secureBoot = Confirm-SecureBootUEFI } catch { $secureBoot = $null }
    $tpm = $null
    try { $tpm = Get-Tpm } catch { }
    $guard = $null
    try {
        $guard = Get-CimInstance -Namespace 'root\Microsoft\Windows\DeviceGuard' -ClassName Win32_DeviceGuard
    }
    catch { }

    $sbText = switch ($secureBoot) { $true { 'on' } $false { 'OFF - turn it on in the BIOS' } default { 'unknown' } }
    Write-Note "Secure Boot: $sbText"
    if ($tpm) {
        Write-Note ("TPM: present={0} ready={1}" -f $tpm.TpmPresent, $tpm.TpmReady)
    }
    else {
        Write-Note 'TPM: unknown'
    }
    if ($guard) {
        $dma = $guard.AvailableSecurityProperties -contains 3
        $vbs = $guard.VirtualizationBasedSecurityStatus -eq 2
        Write-Note "DMA protection (IOMMU) available: $dma"
        Write-Note "Virtualization-based security running: $vbs"
    }
}

function Show-ManualSteps {
    Write-Step 'Manual steps (once)'
    Write-Note '1. G-Helper: tick "Run on Startup" (Hyper+P and Hyper+O need it running); battery limit 80%; Turbo when plugged in, Silent on battery;'
    Write-Note '   GPU mode Standard when plugged in, Optimized otherwise. The G533QS has no MUX'
    Write-Note '   switch, so there is no Ultimate mode; if G-Helper shows one, use it for gaming.'
    Write-Note '2. Remove Armoury Crate with ASUS''s "Armoury Crate Uninstall Tool" (it conflicts with'
    Write-Note '   G-Helper). Keep the "ASUS System Control Interface" driver.'
    Write-Note '3. Settings > System > Notifications > Turn on do not disturb automatically >'
    Write-Note '   "When playing a game".'
    Write-Note '4. Sign out and back in (mouse settings), and reboot once (GPU scheduling).'
    Write-Note '5. After installing or first launching a game: bin/windows-setup -OnlyGamePreferences'
}

# -------------------------------------------------------------------- main --
try {
    if (-not (Test-Admin)) {
        throw 'Run this elevated (bin/windows-setup in WSL does that).'
    }

    if ($OnlyGamePreferences) {
        Set-GamePreferences
    }
    else {
        if (-not $SkipPackages) { Install-Packages }
        Install-Kanata
        Register-StartupTasks
        if (-not $SkipTweaks) { Set-WindowsTweaks }
        if (-not $SkipDefenderExclusion) { Add-WslDefenderExclusion }
        Set-GamePreferences
        Start-DesktopTools
        Show-SecurityStatus
        Show-ManualSteps
    }
}
catch {
    Add-Problem $_.Exception.Message
}

Write-Host ''
if ($Problems.Count -gt 0) {
    Write-Host 'Finished with problems:' -ForegroundColor Yellow
    $Problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}
else {
    Write-Host 'Finished.' -ForegroundColor Green
}
if (-not $NoPause) { Read-Host 'Press Enter to close' | Out-Null }
if ($Problems.Count -gt 0) { exit 1 }

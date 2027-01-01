<#
.SYNOPSIS
    Sets the desktop wallpaper for the current user. Run by the windows_desktop
    role from WSL (not elevated). Prints "changed" or "unchanged".
.PARAMETER Path
    Windows path of the image.
.PARAMETER Style
    Fill, Fit, Stretch, Center, Tile or Span.
.PARAMETER Force
    Re-apply even if Windows already points at this path (the image changed).
#>
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [ValidateSet('Fill', 'Fit', 'Stretch', 'Center', 'Tile', 'Span')][string]$Style = 'Fill',
    [switch]$Force,
    [switch]$NoForce
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Path)) { throw "Wallpaper not found: $Path" }

# WallpaperStyle / TileWallpaper values Windows uses for each style.
$styles = @{
    Fill    = @('10', '0')
    Fit     = @('6', '0')
    Stretch = @('2', '0')
    Center  = @('0', '0')
    Tile    = @('0', '1')
    Span    = @('22', '0')
}
$want = $styles[$Style]
$key = 'HKCU:\Control Panel\Desktop'
$current = Get-ItemProperty -Path $key

if (-not $Force -and $current.Wallpaper -eq $Path -and
    $current.WallpaperStyle -eq $want[0] -and $current.TileWallpaper -eq $want[1]) {
    Write-Output 'unchanged'
    return
}

Set-ItemProperty -Path $key -Name WallpaperStyle -Value $want[0]
Set-ItemProperty -Path $key -Name TileWallpaper -Value $want[1]

Add-Type -Namespace Dotfiles -Name Wallpaper -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool SystemParametersInfo(int uiAction, int uiParam, string pvParam, int fWinIni);
'@
# SPI_SETDESKWALLPAPER = 0x14; SPIF_UPDATEINIFILE | SPIF_SENDCHANGE = 0x3
if (-not [Dotfiles.Wallpaper]::SystemParametersInfo(0x14, 0, $Path, 0x3)) {
    throw "Windows refused the wallpaper (error $([Runtime.InteropServices.Marshal]::GetLastWin32Error()))."
}
Write-Output 'changed'

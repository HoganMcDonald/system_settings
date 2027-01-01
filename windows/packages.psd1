# Windows apps installed by Setup-Windows.ps1 with winget.
# Id is the winget package id. Source is optional: 'winget' (default) or
# 'msstore' for apps only in the Microsoft Store. ManualUrl is printed if winget cannot install it.
@{
    Packages = @(
        # Games and chat
        @{ Name = 'Steam';               Id = 'Valve.Steam';                  ManualUrl = 'https://store.steampowered.com/about/' }
        @{ Name = 'Epic Games Launcher'; Id = 'EpicGames.EpicGamesLauncher';  ManualUrl = 'https://store.epicgames.com/download' }
        @{ Name = 'Minecraft Launcher';  Id = 'Mojang.MinecraftLauncher';     ManualUrl = 'https://www.minecraft.net/download' }
        @{ Name = 'Discord';             Id = 'Discord.Discord';              ManualUrl = 'https://discord.com/download' }

        # Laptop and GPU
        @{ Name = 'NVIDIA App';          Id = 'XP8CLZL93F5Z4P'; Source = 'msstore'; ManualUrl = 'https://www.nvidia.com/en-us/software/nvidia-app/' }
        @{ Name = 'G-Helper';            Id = 'seerge.g-helper';              ManualUrl = 'https://github.com/seerge/g-helper/releases' }
        @{ Name = 'HWiNFO';              Id = 'REALiX.HWiNFO';                ManualUrl = 'https://www.hwinfo.com/download/' }

        # Desktop (kanata is downloaded from GitHub separately)
        @{ Name = 'GlazeWM';             Id = 'glzr-io.glazewm';              ManualUrl = 'https://github.com/glzr-io/glazewm/releases' }
        @{ Name = 'Zebar';               Id = 'glzr-io.zebar';                ManualUrl = 'https://github.com/glzr-io/zebar/releases' }
        @{ Name = 'WezTerm';             Id = 'wez.wezterm';                  ManualUrl = 'https://wezterm.org/install/windows.html' }
        @{ Name = 'JetBrains Mono Nerd Font'; Id = 'DEVCOM.JetBrainsMonoNerdFont'; ManualUrl = 'https://www.nerdfonts.com/font-downloads' }
        @{ Name = '7-Zip';               Id = '7zip.7zip';                    ManualUrl = 'https://www.7-zip.org/' }
    )
}

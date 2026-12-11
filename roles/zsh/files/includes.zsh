# ASDF
# . $HOME/.asdf/asdf.sh
# . $HOME/.asdf/completions/asdf.bash

# java
# . ~/.asdf/plugins/java/set-java-home.zsh
#
# Single-user Nix (Linux/WSL); devbox needs nix on PATH.
if [[ -e "$HOME/.nix-profile/etc/profile.d/nix.sh" ]]; then
  source "$HOME/.nix-profile/etc/profile.d/nix.sh"
fi

if command -v devbox &>/dev/null; then
  eval "$(devbox global shellenv)"
fi

if command -v direnv &>/dev/null; then
  eval "$(direnv hook zsh)"
fi

if command -v zoxide &>/dev/null; then
  eval "$(zoxide init zsh)"
  alias cd='z'
  alias cdi='zi'
fi

if command -v atuin &>/dev/null; then
  export ATUIN_TMUX_POPUP=true
  eval "$(atuin init zsh)"
fi

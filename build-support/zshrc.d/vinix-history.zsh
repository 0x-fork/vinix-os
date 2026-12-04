# Set defaults for accounts without personal Zsh startup files.
# Save each command as it runs so open terminals retain history across reboot.
if [[ -n "$HOME" && ! -v HISTFILE ]]; then
    HISTFILE="$HOME/.zsh_history"
    HISTSIZE=10000
    SAVEHIST=10000
    setopt hist_ignore_dups share_history
fi

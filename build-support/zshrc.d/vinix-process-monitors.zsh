# Zsh calls this only after command lookup fails, so installed monitors run normally.
if (( ! $+functions[command_not_found_handler] )); then
    command_not_found_handler() {
        print -ru2 -- "zsh: command not found: $1"

        local package
        case "$1" in
            top) package=procps-ng ;;
            htop) package=htop ;;
            *) return 127 ;;
        esac

        if whence -p btop >/dev/null; then
            print -ru2 -- 'Run btop (preinstalled on Vinix).'
        fi
        if whence -p pkg >/dev/null; then
            if (( EUID == 0 )); then
                print -ru2 -- "Install $1 with pkg install $package"
            elif whence -p sudo >/dev/null; then
                print -ru2 -- "Install $1 with sudo pkg install $package"
            else
                print -ru2 -- "As root, install $1 with pkg install $package"
            fi
        fi
        return 127
    }
fi

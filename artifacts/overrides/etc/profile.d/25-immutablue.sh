#!/bin/bash
# This profile script is part of immutablue
# - https://gitlab.com/immutablue/immutablue

# Bash only: profile.d is also read by POSIX sh logins (FreeBSD's /bin/sh,
# dash), which cannot parse the rest of this file.
[ -n "${BASH_VERSION:-}" ] || return 0

# Set ulimits
if [[ "$(whoami)" != "root" ]]
then
    _ulimit_nofile="$(immutablue-settings .immutablue.profile.ulimit_nofile 2>/dev/null)"
    if [[ -z "${_ulimit_nofile}" ]] || [[ "${_ulimit_nofile}" == "null" ]]; then
        _ulimit_nofile=524288
    fi
    ulimit -n "${_ulimit_nofile}"
    unset _ulimit_nofile
fi


# Make sure this is bash
if [[ "${BASH_VERSION-}" != "" ]]
then

    if [[ -f /usr/bin/fzf-git ]] && [[ "$(immutablue-settings .immutablue.profile.enable_sourcing_fzf_git)" == "true" ]]
    then 
        source /usr/bin/fzf-git
    fi
    
    if [[ -d /home/linuxbrew/.linuxbrew/etc/bash_completion.d/ ]] && [[ "$(immutablue-settings .immutablue.profile.enable_brew_bash_completions)" == "true" ]]
    then
        for f in /home/linuxbrew/.linuxbrew/etc/bash_completion.d/*
        do
            # Skip completions known to have side effects at source time
            case "${f##*/}" in
                just) continue ;;
            esac
            # Check if readable
            if [[ -r "${f}" ]]
            then
                source "${f}"
            fi
        done
        unset f

        # Prevent duplicate sourcing by linuxbrew-bash-completion.sh
        export BREW_BASH_COMPLETION=1
    fi

    # Completions for Immutablue's own commands. Sourced here rather than left
    # to bash-completion's loader, which may not be installed and on FreeBSD
    # looks under /usr/local. The files only define functions, so this is cheap.
    if [[ $- == *i* ]] && [[ "$(immutablue-settings .immutablue.profile.enable_immutablue_bash_completions 2>/dev/null)" != "false" ]]
    then
        for f in /usr/share/bash-completion/completions/{immutablue,immutablue-*,kuberblue}
        do
            if [[ -r "${f}" ]]
            then
                source "${f}"
            fi
        done
        unset f
    fi

    # starship prompt by default
    type starship &>/dev/null
    if [[ $? -eq 0 ]]
    then
        if [[ "$(immutablue-settings .immutablue.profile.enable_starship)" == "true" ]]
        then
            eval "$(starship init bash)"
        fi
    fi


    IMMUTABLUE_BASH_COMPLETION=1
    export IMMUTABLUE_BASH_COMPLETION
fi


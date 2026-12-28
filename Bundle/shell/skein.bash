# What a Skein terminal adds to bash. It tells the app which commands ran, shows the output from before a restart and
# types the command that a tab starts with. A bash from version 5 on also tells which line you are typing and which
# completions it knows for it. The bash that comes with macOS is older and cannot tell what is on its line.
#
# The app starts bash with this as its init file, so the files of a login shell come first.

[[ ! -r /etc/profile ]] || builtin source /etc/profile
for _skein_file in ~/.bash_profile ~/.bash_login ~/.profile; do
    if [[ -r "$_skein_file" ]]; then
        builtin source "$_skein_file"
        break
    fi
done
builtin unset _skein_file

# These are for zsh. One that is started in this shell has to find the user's own files.
if [[ -n "${TERMINAL_USER_ZDOTDIR+set}" ]]; then
    export ZDOTDIR="$TERMINAL_USER_ZDOTDIR"
    builtin unset TERMINAL_USER_ZDOTDIR
else
    builtin unset ZDOTDIR
fi

_skein_port="${TERMINAL_HOOK_URL##*:}"
_skein_settings="$TERMINAL_SHELL_SETTINGS"
_skein_ssh=1
_skein_command=""
_skein_started=""
# The hooks below change this so that they see every command.
_skein_history_control="${HISTCONTROL-}"
# Not for the shells that are started in this one.
_skein_output="$TERMINAL_OUTPUT"
_skein_start="$TERMINAL_COMMAND"
if [[ -n "$TERMINAL_FILE" ]]; then
    _skein_editor="${VISUAL:-${EDITOR:-vim}}"
    _skein_program="${_skein_editor%% *}"
    case "${_skein_program##*/}" in
        vi | vim | nvim | nano | emacs | less | micro) ;;
        *) TERMINAL_LINE= ;;
    esac
    builtin printf -v _skein_start '%s %s%q' "$_skein_editor" "${TERMINAL_LINE:++$TERMINAL_LINE }" "$TERMINAL_FILE"
    builtin unset _skein_editor _skein_program
fi
builtin unset TERMINAL_OUTPUT TERMINAL_COMMAND TERMINAL_FILE TERMINAL_LINE

if [[ -x "$TERMINAL_SK" ]] && ! builtin type sk >/dev/null 2>&1; then PATH="$PATH:${TERMINAL_SK%/*}"; fi

claude() {
    if [[ -d "$TERMINAL_CLAUDE_PLUGIN" ]]; then
        command claude --plugin-dir "$TERMINAL_CLAUDE_PLUGIN" "$@"
    else
        command claude "$@"
    fi
}

if builtin type -P codex >/dev/null; then
    # The server that Codex keeps in the background has the environment of the terminal that started it, so the hooks
    # of every other terminal would report to that one.
    codex() {
        local hooks="${CODEX_HOME:-$HOME/.codex}/hooks.json"
        if [[ -r "$hooks" && "$(<"$hooks")" == *TERMINAL_SK* && " $* " != *" --remote"* &&
            "$(command codex --help 2>/dev/null)" == *--no-daemon* ]]; then
            command codex --no-daemon "$@"
        else
            command codex "$@"
        fi
    }
fi

# Other computers rarely know the terminal type "xterm-ghostty", and programs there would refuse to start.
if [[ "$(builtin type -t ssh)" == file ]]; then
    ssh() {
        if (( _skein_ssh )) && [[ "$TERM" == xterm-ghostty ]]; then
            TERM=xterm-256color command ssh "$@"
        else
            command ssh "$@"
        fi
    }
fi

# Writes fields as a request to the app, separated by zero bytes.
_skein_write() {
    # In bytes, as the length has to be.
    local LC_ALL=C field
    local -i length=$(( $# - 1 ))
    for field in "$@"; do length+=${#field}; done
    builtin printf 'POST /shell HTTP/1.1\r\nx-terminal-pane: %s\r\nx-terminal-token: %s\r\n' \
        "$TERMINAL_PANE" "$TERMINAL_HOOK_TOKEN"
    builtin printf 'content-length: %d\r\n\r\n%s' "$length" "$1"
    builtin shift
    for field in "$@"; do builtin printf '\0%s' "$field"; done
}

# Sends fields to the app without waiting for the answer. The errors go away around the brackets, not behind them: now
# and then macOS refuses a new process its own group, and bash says so before it looks at what stands behind them.
_skein_send() {
    {
        (
            builtin trap '' PIPE
            exec 9<>"/dev/tcp/127.0.0.1/$_skein_port" || exit 0
            _skein_write "$@" >&9
        )
    } 2>/dev/null
    return 0
}

# Whether the user keeps a command out of the history.
_skein_is_hidden() {
    case "$_skein_history_control" in
        *ignorespace* | *ignoreboth*) [[ "$1" != [[:space:]]* ]] || return 0 ;;
    esac
    local patterns="${HISTIGNORE-}:" pattern
    while [[ -n "$patterns" ]]; do
        pattern="${patterns%%:*}"
        patterns="${patterns#*:}"
        # shellcheck disable=SC2053
        [[ -z "$pattern" || "$1" != $pattern ]] || return 0
    done
    return 1
}

_skein_command_starts() {
    _skein_command="$1" _skein_started=$SECONDS
    # With a pattern, a command that bash leaves out arrives here as the one before it.
    if _skein_is_hidden "$1" || [[ -n "${HISTIGNORE-}" && "$(_skein_history_number)" == "$_skein_number" ]]; then
        _skein_command=
    fi
    # Only a newer bash could tell what its prompt looks like.
    _skein_send started "$_skein_command" ""
}

_skein_history_number() {
    local HISTTIMEFORMAT="" number
    builtin read -r number _ <<<"$(builtin history 1)"
    builtin printf '%s' "$number"
}

_skein_prompts() {
    local -i code=$?
    [[ ! -r "$_skein_settings" ]] || builtin source "$_skein_settings"
    if [[ -n "$_skein_started" ]]; then
        _skein_send finished "$code" $(( SECONDS - _skein_started )) "$PWD" "$_skein_command"
        _skein_command="" _skein_started=""
    fi
    _skein_number="$(_skein_history_number)"
    # Where programs and the SSH keys are. The app itself starts without what the user has set in the shell.
    [[ -n "${_skein_is_ready-}" ]] || _skein_send shell "$PATH" "$HISTFILE" "${SSH_AUTH_SOCK-}"
    if (( _skein_edits )); then _skein_line_starts; else _skein_send waiting; fi
}

# Runs after everything else that changes the prompt.
_skein_prompt_ends() {
    if [[ -z "${_skein_is_ready-}" ]]; then
        _skein_is_ready=1
        _skein_first_prompt
    fi
    # bash-preexec waits for one command after its own last step. That was this function.
    __bp_interactive_mode
}

# What the terminal showed before the restart.
_skein_show_output() {
    if [[ -n "$_skein_output" && -r "$_skein_output" ]]; then
        builtin printf '%s\n' "$(<"$_skein_output")"
        command rm -f -- "$_skein_output"
    fi
    _skein_output=""
}

_skein_first_prompt() {
    [[ -n "$_skein_start" ]] || return 0
    # The terminal answers this question with a key once bash reads the line. The key takes the command from
    # the history and runs it, so it stands behind the prompt like one that was typed.
    _skein_saved_control="${HISTCONTROL-}"
    HISTCONTROL=ignoredups
    builtin history -s "$_skein_start"
    local map
    for map in emacs vi-insert; do
        builtin bind -m "$map" '"\e[83;76~": previous-history'
        builtin bind -m "$map" '"\e[0n": "\e[83;76~\C-m"'
    done
    PS1="$PS1"'\[\e[5n\]'
    preexec_functions+=(_skein_first_command)
}

_skein_first_command() {
    HISTCONTROL="$_skein_saved_control"
    PS1="${PS1//'\[\e[5n\]'/}"
    builtin bind -m emacs -r '\e[0n'
    builtin bind -m vi-insert -r '\e[0n'
    local -a kept
    local name
    for name in "${preexec_functions[@]}"; do [[ "$name" == _skein_first_command ]] || kept+=("$name"); done
    preexec_functions=("${kept[@]}")
    builtin unset _skein_start _skein_saved_control
}

# The line, for a bash that gives it away.
_skein_edits=0
if (( BASH_VERSINFO[0] >= 5 )); then
    _skein_edits=1
    _skein_folder="${BASH_SOURCE[0]%/*}"
    # What the settings file can turn off.
    _skein_menu=1 _skein_typing=1 _skein_questions=1
    _skein_line_id=0 _skein_line="" _skein_cursor=0 _skein_asked="" _skein_tab_keys=""

    _skein_line_starts() {
        _skein_line="" _skein_cursor=0 _skein_asked=""
        (( ++_skein_line_id ))
        # One that the user has set.
        _skein_interrupt_trap="$(builtin trap -p INT)"
        _skein_bind
        local keys="emacs" comments="off"
        if builtin shopt -qo vi; then keys="vi"; fi
        if builtin shopt -q interactive_comments; then comments="on"; fi
        _skein_send prompt "$_skein_line_id" "$keys" "$comments" bash
    }

    # Says whether the line got longer or shorter.
    _skein_read_line() {
        [[ "$READLINE_LINE" != "$_skein_line" || "$READLINE_POINT" != "$_skein_cursor" ]] || return 1
        local -i length=${#_skein_line}
        _skein_line="$READLINE_LINE" _skein_cursor=$READLINE_POINT
        (( ++_skein_line_id ))
        (( ${#_skein_line} != length ))
    }

    # Tells the line and reads what the app wants to do with it.
    _skein_tell() {
        _skein_changes=()
        local connection text
        { exec {connection}<>"/dev/tcp/127.0.0.1/$_skein_port"; } 2>/dev/null || return 0
        _skein_write line "$_skein_line_id" "$_skein_cursor" "$_skein_line" 2>/dev/null 1>&"$connection"
        while IFS= builtin read -r -t 1 -u "$connection" text; do [[ "$text" != $'\r' ]] || break; done
        while IFS= builtin read -r -d '' -t 1 -u "$connection" text; do _skein_changes+=("$text"); done
        exec {connection}>&-
    }

    # The app presses a key that no keyboard has when it wants to know the line, or to change it. The answer holds
    # the changes: the action, the number of the line it is about, the start and the end of the part to replace, and
    # a text.
    _skein_sync() {
        local -i is_typed=0
        _skein_then ""
        while true; do
            if _skein_read_line; then is_typed=1; fi
            _skein_tell
            (( ${#_skein_changes[@]} >= 5 )) || break
            while (( ${#_skein_changes[@]} >= 5 )); do
                _skein_change "${_skein_changes[@]:0:5}" || return 0
                _skein_changes=("${_skein_changes[@]:5}")
            done
        done
        if (( is_typed && _skein_menu && _skein_typing )); then _skein_ask_typed; fi
        return 0
    }

    _skein_change() {
        case "$1" in
            replace)
                # The line changed in the meantime.
                [[ "$2" == "$_skein_line_id" ]] || return 0
                READLINE_LINE="${_skein_line:0:$3}$5${_skein_line:$4}"
                READLINE_POINT=$(( $3 + ${#5} )) ;;
            set)
                [[ "$2" == 0 || "$2" == "$_skein_line_id" ]] || return 0
                READLINE_LINE="$5" READLINE_POINT=${#5}
                # A whole command from the app needs no completions.
                _skein_asked="$5" ;;
            ask) _skein_ask_app "$5" ;;
            run)
                READLINE_LINE="$5" READLINE_POINT=${#5}
                _skein_then accept-line
                return 1 ;;
        esac
        return 0
    }

    # Asks for completions again when a new word begins. While a word gets longer the app only narrows the menu down.
    _skein_ask_typed() {
        local before="${_skein_line:0:_skein_cursor}" after="${_skein_line:_skein_cursor}"
        local word="${before##*[[:space:]/=:,@]}"
        local start="${before%"$word"}"
        if [[ -n "$after" && "$after" != [[:space:]]* ]] || [[ "$before" =~ ^[[:space:]]*# ]] ||
            [[ -z "${start//[[:space:]]/}" && ${#word} -lt 2 ]]; then
            _skein_asked=""
            return 0
        fi
        if [[ -n "$_skein_asked" && "$before" == "$_skein_asked"* &&
            "${before#"$_skein_asked"}" != *[[:space:]/=:,@]* ]]; then
            return 0
        fi
        _skein_ask typed
    }

    # A copy of this shell computes them, so that a slow one never stops the typing. Started in a substitution, bash
    # does not report it as a job. With brackets instead, bash loses a Control-C that comes while it waits for them.
    _skein_ask() {
        _skein_asked="${_skein_line:0:_skein_cursor}"
        : "$(
            (
                builtin unset READLINE_LINE READLINE_POINT
                builtin source "$_skein_folder/matches.bash" "$_skein_line_id" "$1" "$_skein_cursor" "$_skein_line"
            ) >/dev/null 2>&1 </dev/null &
        )"
    }

    # Lets the app ask a command line agent, about a line like "# find large files" or about the last command. The app
    # starts the agent itself and needs the variables that the agent would have here, such as the one with its key.
    _skein_ask_app() {
        local -a exported=()
        local name question="$_skein_line"
        while IFS= builtin read -r name; do exported+=("$name" "${!name-}"); done < <(builtin compgen -e)
        [[ ! "$question" =~ ^[[:space:]]*#+[[:space:]]* ]] || question="${question:${#BASH_REMATCH[0]}}"
        _skein_send ask "$_skein_line_id" "$1" "$question" "${exported[@]}"
    }

    # Tab opens the app's menu where it would complete in bash.
    _skein_tab() {
        _skein_sync
        if (( _skein_questions )) && [[ "$_skein_line" =~ ^[[:space:]]*#+[[:space:]]*[^[:space:]] ]]; then
            _skein_ask_app question
        elif (( _skein_menu )) && [[ "${_skein_line:0:_skein_cursor}" == *[![:space:]]* ]]; then
            _skein_ask tab
        else
            _skein_then complete
        fi
    }

    # Runs a function of the app from a key, and passes Control-C on only after it. A copy of this shell that gets it
    # right as it starts tries forever to give back a terminal that is not its own, and this shell waits for it.
    _skein_run() {
        _skein_is_interrupted=0
        builtin trap '_skein_is_interrupted=1' INT
        "$1"
        builtin trap - INT
        builtin eval "$_skein_interrupt_trap"
        if (( _skein_is_interrupted )); then
            builtin kill -INT "$$"
            # bash gives up the line before the next command, so there has to be one.
            builtin :
        fi
    }

    # What the line editor does after a function of the app, which cannot do it by itself: each key of the app goes on
    # with one more, and that one is bound anew.
    _skein_then() {
        [[ "$1" != "${_skein_next-unset}" ]] || return 0
        _skein_next="$1"
        local map
        for map in emacs vi-insert vi-command; do
            if [[ -n "$1" ]]; then
                builtin bind -m "$map" '"\e[83;78~": '"$1"
            else
                builtin bind -m "$map" '"\e[83;78~": ""'
            fi
        done
    }

    # A function that the user has bound to Tab stays there.
    _skein_bind() {
        local map
        if [[ -z "${_skein_is_bound-}" ]]; then
            _skein_is_bound=1
            _skein_then ""
            for map in emacs vi-insert vi-command; do
                builtin bind -m "$map" -x '"\e[83;77~": _skein_run _skein_sync'
                builtin bind -m "$map" -x '"\e[83;79~": _skein_run _skein_tab'
                builtin bind -m "$map" '"\e[24;16~": "\e[83;77~\e[83;78~"'
            done
            for map in emacs vi-insert; do
                [[ $'\n'"$(builtin bind -m "$map" -p)" != *$'\n"\\C-i": complete\n'* ]] || _skein_tab_keys+=" $map"
            done
        fi
        local wanted=complete
        if (( _skein_menu || _skein_questions )); then wanted='"\e[83;79~\e[83;78~"'; fi
        [[ "$wanted" != "${_skein_tab_action-complete}" ]] || return 0
        _skein_tab_action="$wanted"
        for map in $_skein_tab_keys; do builtin bind -m "$map" '"\C-i": '"$wanted"; done
    }
fi

[[ -z "${GHOSTTY_RESOURCES_DIR-}" ]] || builtin source "$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"
if [[ -n "${_ghostty_integration_loaded:-}" ]]; then
    preexec_functions+=(_skein_command_starts)
    # The first one before Ghostty marks the start of the prompt, as it clears everything after it for a new size.
    precmd_functions=(_skein_show_output "${precmd_functions[@]}" _skein_prompts)
    PROMPT_COMMAND+=$'\n_skein_prompt_ends'
    # Lets a click in the line move the cursor. The terminal has to hear that with the start of the prompt, which its
    # own hook marks. A second mark could end up in the next row, behind something that was typed in between.
    _skein_hook="$(builtin declare -f _ghostty_precmd)"
    builtin eval "${_skein_hook/133;A/133;A;cl=line}"
    builtin unset _skein_hook
fi

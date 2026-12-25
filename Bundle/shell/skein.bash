# What a Skein terminal adds to bash. It tells the app which commands ran, shows the output from before a restart and
# types the command that a tab starts with. The line editor of the bash that comes with macOS cannot tell what is on
# its line, so completions and questions are only in skein.zsh.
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

# Sends fields to the app, separated by zero bytes, without waiting for the answer.
_skein_send() {
    # In bytes, as the length has to be.
    local LC_ALL=C field
    local -i length=$(( $# - 1 ))
    for field in "$@"; do length+=${#field}; done
    (
        builtin trap '' PIPE
        exec 9<>"/dev/tcp/127.0.0.1/$_skein_port" || exit 0
        {
            builtin printf 'POST /shell HTTP/1.1\r\nx-terminal-pane: %s\r\nx-terminal-token: %s\r\n' \
                "$TERMINAL_PANE" "$TERMINAL_HOOK_TOKEN"
            builtin printf 'content-length: %d\r\n\r\n%s' "$length" "$1"
            builtin shift
            for field in "$@"; do builtin printf '\0%s' "$field"; done
        } >&9
    ) 2>/dev/null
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
    _skein_send waiting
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

_skein_first_prompt() {
    # Where the command line agents are. The app itself starts without the PATH of the shell.
    _skein_send shell "$PATH" "$HISTFILE"
    if [[ -r "$_skein_output" ]]; then
        builtin printf '%s\n' "$(<"$_skein_output")"
        command rm -f -- "$_skein_output"
    fi
    builtin unset _skein_output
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

[[ -z "${GHOSTTY_RESOURCES_DIR-}" ]] || builtin source "$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"
if [[ -n "${_ghostty_integration_loaded:-}" ]]; then
    preexec_functions+=(_skein_command_starts)
    precmd_functions+=(_skein_prompts)
    PROMPT_COMMAND+=$'\n_skein_prompt_ends'
fi

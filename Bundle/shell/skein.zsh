# What a Skein terminal adds to the line editor of zsh. It tells the app which line you are typing, which
# completions zsh knows for it and which commands ran, and it takes a chosen completion back into the line.
#
# The app sources it right before the first prompt, after the user's own files.

[[ -o interactive && -n "$TERMINAL_PANE" && -n "$TERMINAL_HOOK_TOKEN" && -n "$TERMINAL_HOOK_URL" ]] || return 0
(( ! ${+_skein_port} )) || return 0
zmodload zsh/net/tcp zsh/datetime zsh/zpty zsh/zle zsh/complete 2>/dev/null || return 0
autoload -Uz add-zsh-hook add-zle-hook-widget

typeset -g _skein_port="${TERMINAL_HOOK_URL##*:}"
typeset -g _skein_settings="${${(%):-%x}:A:h}/settings.zsh"
[[ -z "$TERMINAL_SHELL_SETTINGS" ]] || _skein_settings="$TERMINAL_SHELL_SETTINGS"
# What the settings file can turn off.
typeset -g _skein_menu=1 _skein_typing=1 _skein_ghost=1 _skein_ssh=1 _skein_questions=1

# Sends fields to the app, separated by zero bytes. It does not wait for the answer, so it costs no time.
function _skein_send {
    emulate -L zsh
    setopt nomultibyte localtraps
    trap '' PIPE
    local REPLY body="${(pj:\0:)@}"
    ztcp 127.0.0.1 $_skein_port 2>/dev/null || return 0
    local -i connection=$REPLY
    print -rnu $connection -- "POST /shell HTTP/1.1"$'\r\n'"x-terminal-pane: $TERMINAL_PANE"$'\r\n'\
"x-terminal-token: $TERMINAL_HOOK_TOKEN"$'\r\n'"content-length: $#body"$'\r\n\r\n'"$body" 2>/dev/null
    ztcp -c $connection 2>/dev/null
    return 0
}

# MARK: - The line

typeset -gi _skein_line_id=0
typeset -g _skein_line= _skein_cursor= _skein_asked=
# Whether the app does not know the line yet, and whether that one is longer or shorter than what it knows.
typeset -gi _skein_is_untold=0 _skein_is_typed=0

function _skein_line_started {
    [[ ! -r "$_skein_settings" ]] || builtin source -- "$_skein_settings"
    _skein_line= _skein_cursor=0 _skein_asked= _skein_is_untold=0 _skein_is_typed=0
    _skein_take_tab
    (( ++_skein_line_id ))
    local keys=emacs
    [[ "$(bindkey -lL main)" != *' viins main' ]] || keys=vi
    _skein_send prompt $_skein_line_id $keys $options[interactivecomments]
}

function _skein_line_changed {
    if [[ "$BUFFER" != "$_skein_line" || "$CURSOR" != "$_skein_cursor" ]]; then
        (( $#BUFFER == $#_skein_line )) || _skein_is_typed=1
        _skein_line="$BUFFER" _skein_cursor=$CURSOR _skein_is_untold=1
        _skein_suggest
    fi
    # The rest of a paste can still be on its way.
    (( _skein_is_untold && ! PENDING && ! KEYS_QUEUED_COUNT )) || return 0
    local is_typed=$_skein_is_typed
    _skein_is_untold=0 _skein_is_typed=0
    (( ++_skein_line_id ))
    _skein_send line $_skein_line_id $CURSOR "$BUFFER"
    if (( _skein_menu && _skein_typing && is_typed )); then _skein_ask_typed; fi
    return 0
}

# The bracketed-paste-magic of zsh, which oh-my-zsh uses, shows a paste and then waits for the next key before anyone
# else hears of the new line. This runs right before that.
function _skein_line_pasted {
    local text="${PASTED//$'\r'/$'\n'}"
    _skein_line="$LBUFFER$text$RBUFFER" _skein_cursor=$(( $#LBUFFER + $#text )) _skein_is_untold=0
    (( ++_skein_line_id ))
    _skein_send line $_skein_line_id $_skein_cursor "$_skein_line"
    return 0
}

function _skein_line_finished {
    POSTDISPLAY=
    zpty -d _skein_completion 2>/dev/null
    _skein_send accepted
}

# Asks for completions again when a new word begins. While a word gets longer the app only narrows the menu down.
function _skein_ask_typed {
    setopt localoptions extendedglob
    local word="${LBUFFER##*[[:space:]/=:,@]}" start
    start="${LBUFFER%"$word"}"
    if [[ -n "$RBUFFER" && "$RBUFFER" != [[:space:]]* ]] || [[ "$CONTEXT" != start || "$LBUFFER" == [[:space:]]#'#'* ]] ||
        [[ -z "${start//[[:space:]]/}" && $#word -lt 2 ]]; then
        _skein_asked=
        zpty -d _skein_completion 2>/dev/null
        return 0
    fi
    if [[ -n "$_skein_asked" && "$LBUFFER" == "$_skein_asked"* && "${LBUFFER#"$_skein_asked"}" != *[[:space:]/=:,@]* ]]; then
        return 0
    fi
    _skein_asked="$LBUFFER"
    _skein_ask typed
}

# MARK: - Completions

# Computes them in a copy of this shell, with the same functions, options and folder, so that a slow one never
# stops the typing.
function _skein_ask {
    (( $+functions[_main_complete] )) || return 1
    zpty -d _skein_completion 2>/dev/null
    # Only a subshell of the copy knows that the line editor of this shell is not its own.
    zpty _skein_completion "( _skein_copy $_skein_line_id $1 )" 2>/dev/null
}

function _skein_copy {
    typeset -g _skein_copy_id=$1 _skein_copy_reason=$2 _skein_copy_line="$_skein_line"
    typeset -gi _skein_copy_cursor=$_skein_cursor
    typeset -ga _skein_found=()
    # How many there are, and how many of them are no files.
    typeset -gi _skein_count=0 _skein_words=0
    precmd_functions=() preexec_functions=() chpwd_functions=() zshexit_functions=()
    PS1= RPS1= PS2=
    local hook
    for hook in line-init line-pre-redraw line-finish keymap-select history-line-set isearch-update isearch-exit; do
        zle -D zle-$hook 2>/dev/null
    done
    # Every match on its own, with what it is.
    zstyle ':completion:*' list-grouped false
    zstyle ':completion:*' verbose yes
    zstyle ':completion:*:descriptions' format '%d'
    zstyle ':completion:*' list-separator '--'
    # Some completions, such as the one of git, show rare commands only if no common one fits. The menu can hold
    # all of them. An order that hides something stays as it is.
    function zstyle {
        builtin zstyle "$@"
        local -i result=$?
        if [[ "$1" == -a && "$3" == tag-order && $result -eq 0 && "${(P)4}" != *'!'* ]]; then
            set -A "$4"
            return 1
        fi
        return $result
    }
    # Those of zsh are for the compiler and know nothing about "swift build". The app reads the help.
    unset '_comps[swift]'
    zle -C _skein_list complete-word _skein_complete
    zle -N zle-line-init _skein_copy_run
    local text=
    vared text
    builtin exit
}

function _skein_copy_run {
    BUFFER="$_skein_copy_line"
    CURSOR=$_skein_copy_cursor
    zle _skein_list 2>/dev/null
    if (( ! _skein_count )); then
        # Nothing starts like the word, so the app gets everything in this place and looks for a similar one.
        local word="${LBUFFER##*[[:space:]/=:,@]}"
        if [[ -n "$word" && "$word" != -* && "${LBUFFER%"$word"}" == *[^[:space:]]* ]]; then
            typeset -gi _skein_dropped=$#word
            LBUFFER="${LBUFFER%"$word"}"
            zle _skein_list 2>/dev/null
        fi
    fi
    # The app can read the help of a program that zsh knows nothing about.
    local -a parts=("${(@z)${LBUFFER##*[|;&(]}}")
    local program="${parts[1]}"
    if (( _skein_words || $+_comps[$program] || $+builtins[$program] || $+aliases[$program] )) ||
        [[ "$LBUFFER" != *"$program"[[:space:]]* ]] ||
        # A function may only add something to the program of the same name.
        [[ -n "$functions[$program]" && "$functions[$program]" != *"command $program "* ]]; then
        program=
    fi
    local -a message=(matches $_skein_copy_id $_skein_copy_reason $_skein_copy_cursor "$_skein_copy_line"
        "${program:+$commands[$program]}" "${_skein_found[@]}")
    if [[ -x "$TERMINAL_SK" ]] && { (( ! _skein_words )) || [[ "$parts[1]" == (npm|pnpm|yarn|bun) ]]; }; then
        # Some programs can tell their completions themselves, and sk asks those. It also knows what scripts run.
        print -rn -- "${(pj:\0:)message}"$'\0' | TERMINAL_ALIAS="$aliases[$parts[1]]" "$TERMINAL_SK" shell >/dev/null 2>&1
    else
        _skein_send "${message[@]}"
    fi
    builtin exit
}

typeset -gi _skein_dropped=0

function _skein_complete {
    unset 'compstate[vared]'
    functions[compadd]=$functions[_skein_compadd]
    _main_complete
    unfunction compadd 2>/dev/null
    compstate[insert]= compstate[list]=
}

# Stands in for the builtin that hands completions to zsh, and notes them down instead.
function _skein_compadd {
    setopt localoptions extendedglob
    local -a own=("$@")
    local -i index=1 is_quoted=0 is_file=0 is_hidden=0 has_tail=0
    local display= tail= before= hidden_before= hidden_after= folder= title= flags= value=
    while (( index <= $#own )); do
        value="$own[index]"
        if [[ "$value" == (-|--) || "$value" != -* ]]; then break; fi
        flags="${value#-}"
        while [[ -n "$flags" ]]; do
            local flag="$flags[1]"
            flags="$flags[2,-1]"
            case "$flag" in
                (O|A|D) builtin compadd "$@"; return ;;
                (Q) is_quoted=1 ;;
                (f) is_file=1 ;;
                (n) is_hidden=1 ;;
                (P|S|p|s|i|I|W|d|J|V|X|x|r|R|M|F|E)
                    if [[ -z "$flags" ]]; then (( ++index )); flags="$own[index]"; fi
                    case "$flag" in
                        (P) before="$flags" ;;
                        (S) tail="$flags" has_tail=1 ;;
                        (p) hidden_before="$flags" ;;
                        (s) hidden_after="$flags" ;;
                        (W) folder="$flags" ;;
                        (d) display="$flags" ;;
                        (X) title="$flags" ;;
                    esac
                    flags= ;;
                (o)
                    if [[ -z "$flags" && "$own[index+1]" == (match|nosort|numeric|reverse)* ]]; then (( ++index )); fi
                    flags= ;;
            esac
        done
        (( ++index ))
    done

    local -a words labels
    if [[ "$display" == \(* ]]; then
        labels=("${(@Q)${(z)${${display#\(}%\)}}}")
    elif [[ -n "$display" ]]; then
        labels=("${(@P)display}")
    fi
    builtin compadd -A words -D labels "$@"
    local -i result=$?
    (( $#words && ! is_hidden )) || return result
    # Without any match of its own zsh would start over with looser rules and find everything again.
    builtin compadd -U -Q -- "match $_skein_count"
    (( _skein_count < 2000 )) || return 0

    local -i place=0
    local word label note text end kind file
    local -a found=()
    for word in "${(@)words[1,2000 - _skein_count]}"; do
        (( ++place ))
        label="$word" note= kind=
        if (( is_quoted )) && [[ "$word" == *\\* ]]; then label="${(Q)word}"; fi
        if (( $#labels )); then
            note="$labels[place]"
            if [[ "$note" == "$word"[[:space:]]##--[[:space:]]* ]]; then note="${note#*[[:space:]]--[[:space:]]}"
            elif [[ "$note" == "$word"[[:space:]]# ]]; then note=
            elif [[ "$note" == "$word"* ]]; then note="${${note#"$word"}##[[:space:]:-]#}"
            fi
        fi
        text="$word"
        if (( ! is_quoted )) && [[ -z "$compstate[quote]" ]]; then text="${(q)word}"; fi
        end=' '
        if (( has_tail )); then end="$tail"; fi
        if (( is_file )); then
            kind=file
            file="${folder:+$folder/}${(Q)word}"
            if [[ -z "$folder" ]]; then file="$hidden_before$word"; fi
            if [[ -d "$file" || ( "$file" == \~* && -d ${~file} ) ]]; then
                kind=folder end=/
                [[ "$text" != */ ]] || end=
            fi
        fi
        found+=("$before$hidden_before$text$hidden_after" "$label" "${note//[[:cntrl:]]/ }" "$kind" "$end")
    done
    (( _skein_count += place ))
    (( is_file )) || (( _skein_words += place ))
    _skein_found+=($'\1' "${title//\%[[:alpha:]\{\}]/}" $(( $#PREFIX + _skein_dropped )) $#SUFFIX $place "${found[@]}")
    return 0
}

# MARK: - Tab

typeset -g _skein_tab_widget=

# Tab opens the app's menu where it would open the one of zsh. Any other widget on Tab stays what it is.
function _skein_take_tab {
    local bound="${"$(bindkey '^I')"##* }"
    if (( _skein_menu || _skein_questions )); then
        case "$bound" in
            (skein-tab) ;;
            (expand-or-complete|expand-or-complete-with-dots|expand-or-complete-prefix|complete-word|menu-complete|menu-expand-or-complete|fzf-completion)
                _skein_tab_widget="$bound"
                bindkey '^I' skein-tab ;;
        esac
    elif [[ "$bound" == skein-tab ]]; then
        bindkey '^I' "${_skein_tab_widget:-expand-or-complete}"
    fi
}

# Lets the app ask a command line agent, about a line like "# find large files" or about the last command. The app
# starts the agent itself and needs the variables that the agent would have here, such as the one with its key.
function _skein_ask_app {
    setopt localoptions extendedglob
    local -a exported
    local name
    for name in ${(k)parameters[(R)*export*]}; do exported+=("$name" "${(P)name}"); done
    _skein_send ask $_skein_line_id "$1" "${${BUFFER##[[:space:]]#\##}##[[:space:]]#}" "${exported[@]}"
}

function skein-tab {
    setopt localoptions extendedglob
    if (( _skein_questions )) && [[ "$BUFFER" == [[:space:]]#'#'##[[:space:]]#[^[:space:]]* ]]; then
        _skein_ask_app question
    elif (( ! _skein_menu )) || [[ -z "${LBUFFER//[[:space:]]/}" || "$CONTEXT" != start || "$LBUFFER" == *"${FZF_COMPLETION_TRIGGER-**}" ]]; then
        zle "${_skein_tab_widget:-expand-or-complete}"
    else
        _skein_asked="$LBUFFER"
        _skein_ask tab || zle "${_skein_tab_widget:-expand-or-complete}"
    fi
}

# MARK: - From the app

# The app types a key that no keyboard has, and then what to do: the action, the number of the line it is about and
# texts in which every byte is written as \xNN.
function skein-receive {
    local message
    zle .bracketed-paste message
    local -a parts=("${(@s: :)message}")
    local text="${(g::)parts[3]}"
    case "$parts[1]" in
        (replace)
            # The line changed in the meantime.
            (( parts[2] == _skein_line_id )) || return 0
            local -i from=$parts[4] to=$parts[5]
            BUFFER="${BUFFER[1,from]}$text${BUFFER[to+1,-1]}"
            CURSOR=$(( from + $#text )) ;;
        (set)
            (( ! parts[2] || parts[2] == _skein_line_id )) || return 0
            BUFFER="$text" CURSOR=$#text
            # A whole command from the app needs no completions.
            _skein_asked="$text" ;;
        (ask) _skein_ask_app "$text" ;;
        (run)
            BUFFER="$text" CURSOR=$#text
            zle accept-line ;;
    esac
}

# MARK: - The rest of a line from the history, in gray

function _skein_suggest {
    setopt localoptions extendedglob
    # The user has a plugin for it.
    (( ! $+functions[_zsh_autosuggest_fetch] )) || return 0
    region_highlight=("${(@)region_highlight:#*memo=skein}")
    POSTDISPLAY=
    (( _skein_ghost && CURSOR == $#BUFFER && $#BUFFER > 1 )) && [[ "$CONTEXT" == start ]] || return 0
    local found="${history[(r)${(b)BUFFER}*]}"
    [[ -n "$found" && "$found" != "$BUFFER" ]] || return 0
    POSTDISPLAY="${found#"$BUFFER"}"
    region_highlight+=("$#BUFFER $(( $#BUFFER + $#POSTDISPLAY )) fg=8 memo=skein")
}

function _skein_accept_or {
    if [[ -n "$POSTDISPLAY" && $CURSOR -eq $#BUFFER ]] && (( ! $+functions[_zsh_autosuggest_fetch] )); then
        BUFFER+="$POSTDISPLAY"
        POSTDISPLAY=
        CURSOR=$#BUFFER
    else
        zle "$1"
    fi
}

function skein-right { _skein_accept_or forward-char }
function skein-end { _skein_accept_or end-of-line }

# MARK: - Commands

typeset -g _skein_command= _skein_started=

function _skein_command_starts {
    _skein_command="$1" _skein_started=$EPOCHREALTIME
    # What stays out of the history of zsh stays out of the app's too.
    if [[ -o hist_ignore_space && "$1" == [[:space:]]* ]] || [[ -n "$HISTORY_IGNORE" && "$1" == ${~HISTORY_IGNORE} ]]; then
        _skein_command=
    fi
    _skein_send started "$_skein_command" "${${(%%)PS1}##*$'\n'}"
}

function _skein_command_ended {
    local -i code=$?
    if [[ -n "$_skein_started" ]]; then
        _skein_send finished $code $(( EPOCHREALTIME - _skein_started )) "$PWD" "$_skein_command"
        _skein_started= _skein_command=
    fi
}

# Lets a click in the line move the cursor. The terminal has to hear that with the start of the prompt, which its own
# hook marks. A second mark could end up in the next row, behind something that was typed in between.
function _skein_take_clicks {
    setopt local_options no_aliases
    functions[_ghostty_precmd]="${functions[_ghostty_precmd]/133;A/133;A;cl=line}"
}

# MARK: - Setup

function _skein_setup {
    zle -N skein-tab
    zle -N skein-receive
    local map key
    for map in emacs viins vicmd; do bindkey -M $map '\e[83;75~' skein-receive; done
    if (( ! $+functions[_zsh_autosuggest_fetch] )); then
        zle -N skein-right
        zle -N skein-end
        for map in emacs viins; do
            for key in '^[[C' '^[OC' '^F'; do
                [[ "$(bindkey -M $map $key)" != *' '(forward-char|vi-forward-char) ]] || bindkey -M $map $key skein-right
            done
            for key in '^[[F' '^[OF' '^E'; do
                [[ "$(bindkey -M $map $key)" != *' '(end-of-line|vi-end-of-line) ]] || bindkey -M $map $key skein-end
            done
        done
    fi
    add-zle-hook-widget line-init _skein_line_started
    add-zle-hook-widget line-pre-redraw _skein_line_changed
    add-zle-hook-widget line-finish _skein_line_finished
    local -a paste_hooks
    zstyle -a :bracketed-paste-magic paste-finish paste_hooks
    zstyle :bracketed-paste-magic paste-finish $paste_hooks _skein_line_pasted
    add-zsh-hook preexec _skein_command_starts
    add-zsh-hook precmd _skein_command_ended
    # Without a .zshrc, as on a new Mac, nobody has loaded the completions of zsh.
    if (( ! $+functions[compdef] )); then
        autoload -Uz compinit
        compinit -i -d "${_skein_settings:h}/zcompdump"
    fi
    # Where programs and the SSH keys are. The app itself starts without what the user has set in the shell.
    _skein_send shell "$PATH" "$HISTFILE" "${SSH_AUTH_SOCK-}"
    if (( $+functions[_ghostty_precmd] )); then
        _skein_take_clicks
        # The first prompt is already marked.
        builtin print -n -- $'\e]133;A;cl=line\a'
    fi
}

# Other computers rarely know the terminal type "xterm-ghostty", and programs there would refuse to start.
if (( ! $+functions[ssh] && ! $+aliases[ssh] )); then
    function ssh {
        if (( _skein_ssh )) && [[ "$TERM" == xterm-ghostty ]]; then
            TERM=xterm-256color command ssh "$@"
        else
            command ssh "$@"
        fi
    }
fi

_skein_setup

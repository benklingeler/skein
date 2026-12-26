# Finds the completions for one line and sends them to the app. skein.bash loads it in a copy of the shell, which has
# the completions, functions and aliases of the user, and gives it the number of the line, the reason, the place of the
# cursor and the line.

set +o errexit +o nounset
trap - DEBUG
IFS=$' \t\n'

_line_id=$1 _reason=$2 _cursor=$3 _line="$4"
_before="${_line:0:_cursor}"

# MARK: - Words

# Splits the last command before the cursor like bash does for a completion: at spaces, and at the signs in
# COMP_WORDBREAKS, which are words of their own. The last word is the one at the cursor, perhaps an empty one.
_words=() _command_line="" _open="" _is_command=1
_split() {
    local text="$1" word="" character is_sign=0
    local -i place=0
    _words=() _command_line="" _open=""
    while (( place < ${#text} )); do
        character="${text:place:1}"
        (( ++place ))
        _command_line+="$character"
        if [[ -n "$_open" ]]; then
            word+="$character"
            if [[ "$character" == "$_open" ]]; then
                _open=""
            elif [[ "$character" == \\ && "$_open" == \" ]]; then
                word+="${text:place:1}" _command_line+="${text:place:1}"
                (( ++place ))
            fi
            continue
        fi
        case "$character" in
            \\)
                (( ! is_sign )) || { _words+=("$word"); word="" is_sign=0; }
                word+="$character${text:place:1}" _command_line+="${text:place:1}"
                (( ++place )) ;;
            [[:blank:]])
                if [[ -n "$word" ]]; then _words+=("$word"); fi
                word="" is_sign=0
                (( ${#_words[@]} )) || _command_line="" ;;
            '|' | ';' | '&' | '(' | $'\n')
                word="" is_sign=0 _words=() _command_line="" ;;
            '=' | ':' | '>' | '<' | '@')
                if [[ "$COMP_WORDBREAKS" == *"$character"* ]]; then
                    if (( ! is_sign )) && [[ -n "$word" ]]; then _words+=("$word"); word=""; fi
                    is_sign=1
                fi
                word+="$character" ;;
            *)
                if (( is_sign )); then _words+=("$word"); word="" is_sign=0; fi
                word+="$character"
                case "$character" in \' | \") _open="$character" ;; esac ;;
        esac
    done
    # The cursor stands behind a sign, so the next word begins there.
    if (( is_sign )); then _words+=("$word"); word=""; fi
    _words+=("$word")
}

_split "$_before"
# The command behind "sudo" and variables is the one to complete.
while (( ${#_words[@]} > 1 )); do
    if [[ "${_words[0]}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && "${_words[1]}" == '=' ]]; then
        (( ${#_words[@]} > 3 )) || break
        _words=("${_words[@]:3}")
    elif [[ "${_words[0]}" == @(sudo|command|builtin|exec|nohup|time) && "${_words[1]}" != -* ]]; then
        _words=("${_words[@]:1}")
    else
        break
    fi
done
if (( ${#_words[@]} > 1 )); then
    _is_command=0
    # An alias stands for its text.
    _alias="${BASH_ALIASES[${_words[0]}]-}"
    if [[ -n "$_alias" ]]; then
        builtin read -r -a _alias <<<"$_alias"
        _command_line="${_alias[*]}${_command_line#"${_words[0]}"}"
        _words=("${_alias[@]}" "${_words[@]:1}")
    fi
fi

# MARK: - Completions

_options="" _found=() _titles=()

# Stands in for the builtin, which only works while the line editor completes.
compopt() {
    while (( $# )); do
        case "$1" in
            -o) _options+=" $2 "; shift ;;
            +o) _options="${_options// $2 /}"; shift ;;
        esac
        shift
    done
}

# Takes the lines of a command.
_collect() {
    local -a lines
    builtin mapfile -t lines < <("$@" 2>/dev/null | LC_ALL=C sort -u)
    _found+=("${lines[@]}")
}

_collect_files() {
    _options+=" filenames "
    local word="$1" kind=-f
    if [[ -z "$_open" ]]; then word="${word//\\/}"; fi
    if [[ "$2" == folders ]]; then kind=-d; fi
    _collect compgen "$kind" -- "$word"
    # Hidden files only when the word asks for them.
    if [[ "${word##*/}" != .* ]]; then
        local -a shown=()
        local file
        for file in "${_found[@]}"; do [[ "${file##*/}" == .* ]] || shown+=("$file"); done
        _found=("${shown[@]}")
    fi
}

_has_completions=0 _query=""

# Homebrew brings files with the completions of many programs, but only the package bash-completion loads them.
_load_completions() {
    local name="$1" root folder file
    [[ "$name" =~ ^[A-Za-z0-9_.+-]+$ ]] || return
    for root in "${HOMEBREW_PREFIX:-/opt/homebrew}" /usr/local; do
        for folder in "$root/share/bash-completion/completions" "$root/etc/bash_completion.d"; do
            for file in "$folder/$name" "$folder/$name.bash" "$folder/$name-completion.bash"; do
                [[ -r "$file" ]] || continue
                # These need more of the package. They only ask the program, and so does sk.
                if command grep -q '__complete' "$file"; then
                    _query=cobra
                    return
                fi
                builtin source "$file" >/dev/null 2>&1 </dev/null
                if builtin complete -p -- "$name" >/dev/null 2>&1; then return; fi
            done
        done
        # Some have the name of a whole package.
        file="$(command grep -lE "^[[:space:]]*complete .*[\"' ]$name[\"']?\$" "$folder"/* 2>/dev/null | command head -n 1)"
        if [[ -n "$file" ]]; then
            builtin source "$file" >/dev/null 2>&1 </dev/null
            return
        fi
    done
}

_complete_word() {
    local word="$1" name="${_words[0]}" text="" next function="" program="" previous
    local -i last=$(( ${#_words[@]} - 1 )) status
    local -a spec=() rest=()
    _options="" _found=()
    if (( _is_command )); then
        if [[ "$word" == */* ]]; then _collect_files "$word"; else _collect compgen -c -- "$word"; fi
        return
    fi
    if [[ "$word" =~ ^(.*\$)([A-Za-z_][A-Za-z0-9_]*)?$ && "$_open" != "'" ]]; then
        local start="${BASH_REMATCH[1]}" variable="${BASH_REMATCH[2]}"
        _collect compgen -v -P "$start" -- "$variable"
        # Names with an underscore are mostly those of functions, also of this file.
        if [[ "$variable" != _* ]]; then
            for name in "${_found[@]}"; do [[ "$name" == "$start"_* ]] || rest+=("$name"); done
            _found=("${rest[@]}")
        fi
        return
    fi
    previous="${_words[last - 1]}"
    if [[ "$previous" == '>' || "$previous" == '<' || "$previous" == '>>' ]]; then
        _collect_files "$word"
        return
    fi
    for next in "$name" "${name##*/}"; do
        text="$(builtin complete -p -- "$next" 2>/dev/null)" && break
    done
    if [[ -z "$text" ]]; then
        # A package such as bash-completion loads those of a program when they are needed.
        text="$(builtin complete -p -D 2>/dev/null)"
        if [[ "$text" =~ \ -F\ ([^ ]+) ]]; then
            COMP_WORDS=("${_words[@]}") COMP_CWORD=$last COMP_LINE="$_command_line" COMP_POINT=${#_command_line}
            "${BASH_REMATCH[1]}" "$name" "$word" "$previous" >/dev/null 2>&1
            text="$(builtin complete -p -- "${name##*/}" 2>/dev/null)"
        fi
    fi
    if [[ -z "$text" ]]; then
        _load_completions "${name##*/}"
        text="$(builtin complete -p -- "${name##*/}" 2>/dev/null)"
    fi
    if [[ -n "$text" ]]; then
        _has_completions=1
        builtin eval "spec=($text)"
        spec=("${spec[@]:1}")
        while (( ${#spec[@]} > 1 )); do
            case "${spec[0]}" in
                -F) function="${spec[1]}"; spec=("${spec[@]:2}") ;;
                -C) program="${spec[1]}"; spec=("${spec[@]:2}") ;;
                -o) _options+=" ${spec[1]} "; spec=("${spec[@]:2}") ;;
                -[AGWXPS]) rest+=("${spec[@]:0:2}"); spec=("${spec[@]:2}") ;;
                -*) rest+=("${spec[0]}"); spec=("${spec[@]:1}") ;;
                *) break ;;
            esac
        done
        COMP_WORDS=("${_words[@]}") COMP_CWORD=$last COMP_LINE="$_command_line" COMP_POINT=${#_command_line}
        COMP_WORDS[last]="$word"
        COMP_TYPE=9 COMP_KEY=9 COMPREPLY=()
        if [[ -n "$function" ]]; then
            "$function" "$name" "$word" "$previous" >/dev/null 2>&1 </dev/null
            _found+=("${COMPREPLY[@]}")
        fi
        if [[ -n "$program" ]]; then
            export COMP_LINE COMP_POINT COMP_TYPE COMP_KEY
            _collect eval "$program \"\$name\" \"\$word\" \"\$previous\""
        fi
        if (( ${#rest[@]} )); then _collect compgen "${rest[@]}" -- "$word"; fi
        case "$_options" in *" plusdirs "*) _collect_files "$word" folders ;; esac
        if (( ${#_found[@]} )); then return; fi
        case "$_options" in
            *" dirnames "*) _collect_files "$word" folders ;;
            *default*) _collect_files "$word" ;;
        esac
    else
        case "$name" in
            cd | pushd | rmdir) _collect_files "$word" folders ;;
            kill) if [[ "$word" == -* ]]; then _collect compgen -A signal -P - -- "${word#-}"; fi ;;
            *) _collect_files "$word" ;;
        esac
    fi
}

_word="${_words[${#_words[@]} - 1]}"
# Behind an open quote everything stands as it is.
if [[ -n "$_open" ]]; then _word="${_word#*"$_open"}"; fi
_complete_word "$_word"
if (( ${#_found[@]} == 0 )) && [[ -n "$_word" && "$_word" != -* ]] && (( ! _is_command )); then
    # Nothing starts like the word, so the app gets everything in this place and looks for a similar one.
    _complete_word "${_word%"${_word##*/}"}"
fi

# MARK: - The message

_fields=() _count=0
for _text in "${_found[@]:0:2000}"; do
    [[ -n "$_text" ]] || continue
    _label="$_text" _kind="" _end=" "
    case "$_options" in *" nospace "*) _end="" ;; esac
    case "$_options" in
        *" filenames "*)
            _label="${_text%/}" _label="${_label##*/}" _kind=file
            _file="$_text"
            if [[ "$_file" == "~"/* ]]; then _file="$HOME${_file:1}"; fi
            if [[ -d "$_file" ]]; then _kind=folder _end=/ _text="${_text%/}"; fi
            if [[ -z "$_open" ]]; then
                if [[ "$_text" == "~"/* ]]; then
                    builtin printf -v _text '~/%q' "${_text:2}"
                else
                    builtin printf -v _text '%q' "$_text"
                fi
            fi ;;
    esac
    if [[ -n "$_open" && "$_end" == " " ]]; then _end="$_open "; fi
    _fields+=("$_text" "$_label" "" "$_kind" "$_end")
    (( ++_count ))
done
# The app can read the help of a program that bash knows nothing about.
_program=""
if (( ! _is_command && ! _has_completions )); then
    case "$(builtin type -t -- "${_words[0]}")" in
        file) _program="$(builtin type -P -- "${_words[0]}")" ;;
        function)
            # It may only add something to the program of the same name.
            if [[ "$(builtin declare -f -- "${_words[0]}")" == *"command ${_words[0]} "* ]]; then
                _program="$(builtin type -P -- "${_words[0]}")"
            fi ;;
    esac
fi
_message=(matches "$_line_id" "$_reason" "$_cursor" "$_line" "$_program"
    $'\1' "" "${#_word}" 0 "$_count" "${_fields[@]}")
if (( ! _is_command )) && [[ -x "$TERMINAL_SK" ]] &&
    [[ $_count == 0 || "$_options" == *" filenames "* || "${_words[0]}" == @(npm|pnpm|yarn|bun) ]]; then
    # Some programs can tell their completions themselves, and sk asks those. It also knows what scripts run.
    builtin printf '%s\0' "${_message[@]}" |
        TERMINAL_ALIAS="${_alias[*]}" TERMINAL_QUERY="$_query" "$TERMINAL_SK" shell
else
    _skein_send "${_message[@]}"
fi

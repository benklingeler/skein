# What a Skein terminal adds to fish. It tells the app which line you are typing, which completions fish knows for it
# and which commands ran, and it takes a chosen completion back into the line. The rest of a line from the history, in
# gray, is part of fish itself.
#
# The app names this file when it starts fish, which reads it right after the user's own files.

# These are for zsh. One that is started in this shell has to find the user's own files.
if set -q TERMINAL_USER_ZDOTDIR
    set -gx ZDOTDIR "$TERMINAL_USER_ZDOTDIR"
    set -e TERMINAL_USER_ZDOTDIR
else
    set -e ZDOTDIR
end

# Not for the shells that are started in this one.
set -g _skein_output "$TERMINAL_OUTPUT"
set -g _skein_start "$TERMINAL_COMMAND"
if test -n "$TERMINAL_FILE"
    set -l editor vim
    set -q EDITOR; and test -n "$EDITOR"; and set editor "$EDITOR"
    set -q VISUAL; and test -n "$VISUAL"; and set editor "$VISUAL"
    set -l program (string split -m1 ' ' -- $editor)[1]
    contains (path basename -- $program) vi vim nvim nano emacs less micro; or set TERMINAL_LINE
    test -z "$TERMINAL_LINE"; or set editor "$editor +$TERMINAL_LINE"
    set _skein_start "$editor "(string escape -- $TERMINAL_FILE)
end
set -e TERMINAL_OUTPUT TERMINAL_COMMAND TERMINAL_FILE TERMINAL_LINE

function claude --wraps claude --description 'Claude Code with the plugin of Skein'
    if test -d "$TERMINAL_CLAUDE_PLUGIN"
        command claude --plugin-dir "$TERMINAL_CLAUDE_PLUGIN" $argv
    else
        command claude $argv
    end
end

if command -q codex
    # The server that Codex keeps in the background has the environment of the terminal that started it, so the hooks
    # of every other terminal would report to that one.
    function codex --wraps codex --description 'Codex with a server of its own'
        set -l home "$CODEX_HOME"
        test -n "$home"; or set home ~/.codex
        if test -r "$home/hooks.json"; and string match -q '*TERMINAL_SK*' <"$home/hooks.json"
            and not string match -q -- '--remote*' $argv
            and command codex --help 2>/dev/null | string match -q '*--no-daemon*'
            command codex --no-daemon $argv
        else
            command codex $argv
        end
    end
end

set -g _skein_ssh 1
# Other computers rarely know the terminal type "xterm-ghostty", and programs there would refuse to start.
if not functions -q ssh
    function ssh --wraps ssh --description 'ssh with a terminal type that other computers know'
        if test "$_skein_ssh" = 1 -a "$TERM" = xterm-ghostty
            TERM=xterm-256color command ssh $argv
        else
            command ssh $argv
        end
    end
end

test -x "$TERMINAL_SK"; and set -q TERMINAL_PANE TERMINAL_HOOK_TOKEN TERMINAL_HOOK_URL; or return 0
type -q sk; or set -gx PATH $PATH (path dirname -- $TERMINAL_SK)

set -g _skein_matches (status dirname)/matches.fish
# What the settings file can turn off.
set -g _skein_menu 1
set -g _skein_typing 1
set -g _skein_questions 1

set -g _skein_line_id 0
set -g _skein_line ''
set -g _skein_cursor 0
set -g _skein_asked ''
set -g _skein_command ''

# Sends fields to the app, each with a zero byte behind it, and prints the answer.
function _skein_send
    string join0 -- $argv | $TERMINAL_SK shell 2>/dev/null
end

# MARK: - The line

function _skein_uses_vi
    string match -qr 'vi|hybrid' -- "$fish_key_bindings"
end

function _skein_prompts --on-event fish_prompt
    if test -r "$TERMINAL_SHELL_SETTINGS"
        while read -l setting
            set setting (string split = -- $setting)
            test (count $setting) = 2; and set -g $setting[1] $setting[2]
        end <$TERMINAL_SHELL_SETTINGS
    end
    functions -q _skein_first_prompt; and _skein_first_prompt
    set _skein_line ''
    set _skein_cursor 0
    set _skein_asked ''
    set _skein_line_id (math $_skein_line_id + 1)
    _skein_bind
    set -l keys emacs
    _skein_uses_vi; and set keys vi
    _skein_send prompt $_skein_line_id $keys on fish
end

# Reads the line. Says whether it got longer or shorter.
function _skein_read_line
    set -l line "$(commandline)"
    set -l cursor (commandline -C)
    # Control-C can empty the line without a new prompt, and can end the function that would do this later.
    test -n "$line"; or set _skein_asked ''
    test "$line" != "$_skein_line" -o "$cursor" != "$_skein_cursor"; or return 1
    set -l length (string length -- "$_skein_line")
    set _skein_line "$line"
    set _skein_cursor $cursor
    set _skein_line_id (math $_skein_line_id + 1)
    test (string length -- "$line") != "$length"
end

function _skein_before_cursor
    string sub -l $_skein_cursor -- "$_skein_line"
end

# The app presses a key that no keyboard has when it wants to know the line, or to change it. The answer holds the
# changes: the action, the number of the line it is about, the start and the end of the part to replace, and a text.
function skein-sync
    set -l is_typed 0
    while true
        _skein_read_line; and set is_typed 1
        set -l changes (string join0 -- line $_skein_line_id $_skein_cursor "$_skein_line" |
            $TERMINAL_SK shell 2>/dev/null | string split0)
        set -q changes[5]; or break
        while set -q changes[5]
            _skein_change $changes[1..5]; or return 0
            set -e changes[1..5]
        end
    end
    test $is_typed$_skein_menu$_skein_typing = 111; and _skein_ask_typed
    return 0
end

function _skein_change --argument-names action line from to text
    switch $action
        case replace
            # The line changed in the meantime.
            test "$line" = "$_skein_line_id"; or return 0
            set -l start "$(string sub -l $from -- "$_skein_line")"
            set -l rest "$(string sub -s (math $to + 1) -- "$_skein_line")"
            commandline -r -- "$start$text$rest"
            commandline -C (math $from + (string length -- "$text"))
        case set
            test "$line" = 0 -o "$line" = "$_skein_line_id"; or return 0
            commandline -r -- "$text"
            commandline -C (string length -- "$text")
            # A whole command from the app needs no completions.
            set _skein_asked "$text"
        case ask
            _skein_ask_app $text
        case run
            commandline -r -- "$text"
            commandline -f execute
            return 1
    end
    return 0
end

# MARK: - Completions

# Asks for completions again when a new word begins. While a word gets longer the app only narrows the menu down.
function _skein_ask_typed
    set -l before "$(_skein_before_cursor)"
    set -l after "$(string sub -s (math $_skein_cursor + 1) -- "$_skein_line")"
    set -l word "$(string replace -r '(?s).*[\s/=:,@]' '' -- "$before")"
    set -l start "$(string sub -l (math $_skein_cursor - (string length -- "$word")) -- "$before")"
    if string match -qr '^\S' -- "$after"; or string match -qr '^\s*#' -- "$before"
        or begin
            not string match -qr '\S' -- "$start"; and test (string length -- "$word") -lt 2
        end
        set _skein_asked ''
        return
    end
    if test -n "$_skein_asked"
        set -l length (string length -- "$_skein_asked")
        if test "$(string sub -l $length -- "$before")" = "$_skein_asked"
            and not string sub -s (math $length + 1) -- "$before" | string match -qr '[\s/=:,@]'
            return
        end
    end
    _skein_ask typed
end

# Prints the rules for the completions of a program that only this shell has, and the functions they need.
function _skein_known_about --argument-names program
    set -l rules (complete -- $program 2>/dev/null)
    if _skein_has_completion_file $program
        # The other fish reads the file itself. Rules from there would count twice.
        set -l name (string escape --style=regex -- (string escape -- $program))
        set rules (string match -r -- "^complete (?:-\S+ )*$name(?: .*)?\$" $_skein_own_rules)
    end
    # fish prints the newest rule first, and some programs depend on the order.
    test (count $rules) -gt 0; and set rules $rules[-1..1]

    set -l names (functions --all --names)
    set -l folders $fish_function_path $fish_complete_path embedded:
    set -l found
    set -l open
    functions -q -- $program; and set open $program
    set -a open (string match -ar '[\w.-]+' -- $rules | sort -u)
    while set -q open[1]
        set -l bodies
        for name in $open
            contains -- $name $names; and not contains -- $name $found; or continue
            set -l file "$(functions --details -- $name)"
            # The other fish finds those in files too. The program itself can be one that this shell has changed.
            if test "$name" != "$program"
                for folder in $folders
                    string match -q -- "$folder*" "$file"; and set file ''; and break
                end
                test -n "$file"; or continue
            end
            set -a found $name
            set -a bodies (functions --no-details -- $name)
        end
        string join \n -- $bodies
        set open (string match -ar '[\w.-]+' -- $bodies | sort -u)
    end
    string join \n -- $rules
end

function _skein_has_completion_file --argument-names program
    for folder in $fish_complete_path
        test -r "$folder/$program.fish"; and return 0
    end
    # Newer versions of fish carry theirs in the program.
    status list-files "completions/$program.fish" 2>/dev/null | string match -q '*'
end

# Another fish computes them, in the same folder and without the user's startup files, so that a slow one never stops
# the typing. It gets the functions and the completions that only this shell knows.
function _skein_ask --argument-names reason
    set _skein_asked "$(_skein_before_cursor)"
    set -l program (commandline -xpc)[1]
    set -l known
    if test -z "$program"
        set -l word (commandline -ct)
        for name in (functions -n | string split ,)
            if test -n "$word"; and string match -q -- (string escape --style=glob -- $word 2>/dev/null; or echo $word)'*' $name
                set -a known "function "(string escape -- $name)"; end"
            end
        end
    else
        set known (_skein_known_about $program)
    end
    set -l fish (status fish-path)
    $fish --no-config $_skein_matches $_skein_line_id $reason $_skein_cursor "$_skein_line" \
        "$(string join \n -- $fish_complete_path)" "$(string join \n -- $fish_function_path)" \
        "$(string join \n -- $known)" >/dev/null 2>&1 </dev/null &
    disown $last_pid 2>/dev/null
end

# MARK: - Tab

# Tab opens the app's menu where it would open the one of fish. A key that the user has bound stays what it is.
function _skein_bind
    set -l mode default
    if _skein_uses_vi
        set mode insert
        bind -M default ctrl-alt-shift-super-f12 skein-sync
    end
    bind -M $mode ctrl-alt-shift-super-f12 skein-sync
    set -l bound (bind --user -M $mode tab 2>/dev/null)
    if string match -q '*skein-tab' -- "$bound"
        test "$_skein_menu$_skein_questions" != 00; or bind --erase -M $mode tab
    else if test -z "$bound" -a "$_skein_menu$_skein_questions" != 00
        bind -M $mode tab skein-tab
    end
end

# Lets the app ask a command line agent, about a line like "# find large files" or about the last command. The app
# starts the agent itself and needs the variables that the agent would have here, such as the one with its key.
function _skein_ask_app --argument-names kind
    set -l exported
    for name in (set --names --export)
        set -a exported $name "$$name"
    end
    set -l question "$(string replace -r '^\s*#+\s*' '' -- "$_skein_line")"
    _skein_send ask $_skein_line_id $kind "$question" $exported
end

function skein-tab
    if commandline --paging-mode
        commandline -f complete
        return
    end
    skein-sync
    if test "$_skein_questions" = 1; and string match -qr '^\s*#+\s*\S' -- "$_skein_line"
        _skein_ask_app question
    else if test "$_skein_menu" = 1; and string match -qr '\S' -- "$(_skein_before_cursor)"
        _skein_ask tab
    else
        commandline -f complete
    end
end

# MARK: - Commands

function _skein_command_starts --on-event fish_preexec
    set _skein_command "$argv[1]"
    # What stays out of the history of fish stays out of the app's too.
    if string match -qr '^\s' -- "$_skein_command"; or test -n "$fish_private_mode"
        or begin
            functions -q fish_should_add_to_history; and not fish_should_add_to_history "$_skein_command"
        end
        set _skein_command ''
    end
    _skein_send started "$_skein_command" ''
end

function _skein_command_ended --on-event fish_postexec
    set -l code $status
    _skein_send finished $code (math "$CMD_DURATION / 1000") "$PWD" "$_skein_command"
    set _skein_command ''
end

function _skein_first_prompt
    functions -e _skein_first_prompt
    # From the startup files of the user, before fish loads others.
    set -g _skein_own_rules (complete)
    # Where programs and the SSH keys are. The app itself starts without what the user has set in the shell.
    set -l data "$XDG_DATA_HOME"
    test -n "$data"; or set data ~/.local/share
    set -l session "$fish_history"
    test -n "$session"; or set session fish
    _skein_send shell "$PATH" "$data/fish/"$session"_history" "$SSH_AUTH_SOCK"
    # What the terminal showed before the restart.
    if test -r "$_skein_output"
        command cat -- "$_skein_output"
        echo
        command rm -f -- "$_skein_output"
    end
    if test -n "$_skein_start"
        # Typed at the prompt, so it lands in the history like any other.
        commandline -r -- "$_skein_start"
        commandline -f execute
    end
    set -e _skein_output _skein_start
end

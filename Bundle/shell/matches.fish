# Finds the completions for one line and sends them to the app. skein.fish starts it in a fish of its own.

set -l id $argv[1]
set -l reason $argv[2]
set -l cursor $argv[3]
set -l line "$argv[4]"
set -g fish_complete_path (string split -n \n -- $argv[5])
set -g fish_function_path (string split -n \n -- $argv[6])
test -z "$argv[7]"; or eval "$argv[7]" 2>/dev/null

set -l before "$(string sub -l $cursor -- "$line")"
set -l dropped 0
set -l matches (complete --escape --do-complete="$before" 2>/dev/null)
if not set -q matches[1]
    # Nothing starts like the word, so the app gets everything in this place and looks for a similar one.
    set -l word "$(string replace -r '(?s).*[\s/=:,@]' '' -- "$before")"
    set dropped (string length -- "$word")
    set before "$(string sub -l (math $cursor - $dropped) -- "$before")"
    if test $dropped -gt 0; and not string match -q -- '-*' "$word"; and string match -qr '\S' -- "$before"
        set matches (complete --escape --do-complete="$before" 2>/dev/null)
    end
end

set -l token "$(commandline --current-token --cut-at-cursor --input="$before")"
set -l length (math (string length -- "$token") + $dropped)
set -l program (commandline --current-process --cut-at-cursor --tokens-expanded --input="$before")[1]

set -l found
set -l count 0
set -l has_words 0
for match in $matches[1..2000]
    set -l parts (string split -m1 \t -- $match)
    set -l text $parts[1]
    set -l plain (string unescape -- $text)
    set -l note "$parts[2]"
    set -l label "$plain"
    set -l kind ''
    set -l end ' '
    # In a word such as --output=folder/ the path stands behind the sign.
    set -l file (string replace -r '^-[^=]*=' '' -- "$plain" | string replace -r '^~(?=/|$)' $HOME)
    if string match -q '*/' -- "$text"
        set kind folder
        set text (string sub -e -1 -- $text)
        set label (path basename -- (string trim -r -c / -- $plain))
        set note ''
        set end /
    else if string match -q '*=' -- "$text"
        set end ''
    else if test -z "$note" -a -e "$file"
        set kind file
        set label (path basename -- $plain)
    end
    test -z "$kind"; and set has_words 1
    set -a found "$text" "$label" "$note" "$kind" "$end"
    set count (math $count + 1)
end

# The app can read the help of a program that fish knows nothing about. Of claude, fish only knows the first level.
if test -z "$program"; or builtin -q -- $program
    set program
else if functions -q -- $program; and not functions -- $program | string match -q -- "*command $program *"
    # A function may only add something to the program of the same name.
    set program
else if test "$program" != claude -o $has_words = 1; and complete -- $program 2>/dev/null | string match -q '*'
    set program
end

# Some programs can tell their completions themselves, and sk asks those where fish has none.
string join0 -- matches $id $reason $cursor "$line" "$(command -s -- $program)" \
    \x01 '' $length 0 $count $found | $TERMINAL_SK shell

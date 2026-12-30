#!/bin/bash
# Tests the `spotifly` command of a built app from outside, which the unit tests can't do:
#   test-cli.sh path/to/Spotifly.app
# Under a home folder of its own, so it reaches no Spotifly that runs and plays nothing.
app=$(cd "${1:?usage: test-cli.sh <app>}" && pwd) || exit 64
failures=0
work=$(mktemp -d) || exit 1
home=$(mktemp -d /tmp/spotifly.XXXXXX) || exit 1 # Short, as a socket's path may have 103 bytes.
trap 'rm -rf "$work" "$home"' EXIT
cd "$work" || exit 1
export CFFIXED_USER_HOME="$work"

check() { # check <what> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}

mkdir "a bin"
ln -s "$app/Contents/Resources/spotifly" "a bin/first"
ln -s "$work/a bin/first" "a bin/spotifly"
ln -s "$app/Contents/MacOS/Spotifly" executable
PATH="$work/a bin:$PATH"

check "help" 0 "$(spotifly --help >help; echo $?)"
check "help names the exit codes" 1 "$(grep -c 'Exit codes' help)"
check "no arguments show the help" 0 "$(spotifly | cmp - help; echo $?)"
check "-h shows the help" 0 "$(spotifly -h | cmp - help; echo $?)"
check "version" "spotifly $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") ($(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"))" "$(spotifly --version)"
check "unknown command" "64 spotifly: Not a command: typo. See spotifly --help" "$(spotifly typo 2>error; echo "$? $(cat error)")"
check "unknown option" 64 "$(spotifly status --typo 2>/dev/null; echo $?)"
check "a dash that is no option" 3 "$(spotifly volume -10 2>/dev/null; echo $?)"
check "not running" "3 spotifly: Spotifly is not running" "$(spotifly status 2>error; echo "$? $(cat error)")"
check "JSON on one line" '{"error":{"code":"not_running","message":"Spotifly is not running"},"ok":false,"schema":1}' "$(spotifly status --json)"
check "a link to the executable" 64 "$(./executable status 2>/dev/null; echo $?)"

# As an agent's sandbox does. The socket is what a Spotifly that quit leaves behind. Without `open`, a
# tool that gets this wrong does not start the app.
sandboxed() {
    CFFIXED_USER_HOME="$home" sandbox-exec -p '(version 1)(allow default)(deny network-outbound)
        (deny process-exec (literal "/usr/bin/open"))' spotifly "$@"
}
mkdir -p "$home/Library/Application Support/Spotifly"
/usr/bin/python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' \
    "$home/Library/Application Support/Spotifly/control.sock"
forbidden="1 spotifly: The sandbox this command runs in does not let it reach Spotifly. Run it outside the sandbox"
check "in a sandbox" "$forbidden" "$(sandboxed status 2>error; echo "$? $(cat error)")"
check "in a sandbox, a command that starts the app" "$forbidden" "$(sandboxed search a 2>error; echo "$? $(cat error)")"
check "in a sandbox, as JSON" 1 "$(sandboxed status --json | grep -c '"code":"sandboxed"')"

[ $failures = 0 ] && echo "All passed." || { echo "$failures failed."; exit 1; }

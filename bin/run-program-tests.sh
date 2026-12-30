#!/usr/bin/env bash

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh. Each program in program-tests/
# is copied to a temporary folder and built there, then run with a stand-in for
# the caller on the other end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)
programs_dir=$(mktemp -d)
events_dir=$(mktemp -d)
cp -R program-tests/. "${programs_dir}"

# Runs a program, records each line it sends, and answers each one with the given reply.
# $1: program folder, $2: reply to each call
run_program() {
    rm -f -- "${work_dir}"/*
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "$1" > "${work_dir}/output" 2>&1 &
    program=$!

    # bin/run-program.sh always opens the calls pipe. The replies pipe is opened for reading
    # and writing, so a program that never opens it doesn't leave the caller waiting.
    (
        exec 3< "${work_dir}/calls" 4<> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            # An event can hold a backslash, which echo in some shells would turn into a character.
            printf "%s\n" "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$2" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller reads until the program and the script have closed the calls pipe,
    # so it has every event a fast program sent before it ended.
    wait "${caller}" 2> /dev/null
}

# Builds a program, and records every event the build sends in build-events.
# $1: program folder
build_program() {
    if [ -p "${events_dir}/build-calls" ]; then rm "${events_dir}/build-calls"; fi
    mkfifo "${events_dir}/build-calls"
    cat "${events_dir}/build-calls" > "${events_dir}/build-events" &
    reader=$!
    # The build opens the pipe more than once, so this end stays open until it has finished, as the caller's does.
    exec 7> "${events_dir}/build-calls"
    INTEROP_CALLS="${events_dir}/build-calls" bin/build-program.sh "$1" > "${events_dir}/build-output" 2>&1
    build_exit_code=$?
    exec 7>&-
    wait "${reader}"
}

check() {
    if [[ "$2" != "$3" ]]; then
        printf "%s: expected '%s', got '%s'\n" "$1" "$3" "$2"
        exit_code=1
    fi
}

echo "maze: building"
bin/build-program.sh "${programs_dir}/maze" > "${work_dir}/build-output" 2>&1
check "maze: build exit code" "$?" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""

echo "maze: comparing the calls to expected_calls.txt"
run_program "${programs_dir}/maze" 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program "${programs_dir}/maze" 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.structured_errors programs.executed_lines programs.stdout_per_line,@line_started 3,program_started 0,move 3,"
check "maze, failed call: exit code" "${program_exit_code}" 1

echo "maze: a done reply ends the program"
run_program "${programs_dir}/maze" 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.structured_errors programs.executed_lines programs.stdout_per_line,@line_started 3,program_started 0,move 3,"
check "maze, done: exit code" "${program_exit_code}" 0

echo "does-not-compile: the compiler's error and exit code come back from the build"
bin/build-program.sh "${programs_dir}/does-not-compile" > "${work_dir}/build-output" 2>&1
check "does-not-compile: build exit code" "$?" 1
grep -q "main.swift:2:[0-9]*: error" "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no compile error for line 2"
    cat "${work_dir}/build-output"
    exit_code=1
}

echo "does-not-compile: a program that was never built doesn't run"
run_program "${programs_dir}/does-not-compile" 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
check "does-not-compile: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test tests.task_ids programs.stdout programs.structured_errors,"

echo "two-compile-errors: the build sends one event for each error"
build_program "${programs_dir}/two-compile-errors"
check "two-compile-errors: build exit code" "${build_exit_code}" 1
diff "${events_dir}/build-events" program-tests/two-compile-errors/expected_events.txt || exit_code=1

echo "fatal-error: the run sends the fatal error and the places in main.swift on the stack"
build_program "${programs_dir}/fatal-error"
check "fatal-error: build exit code" "${build_exit_code}" 0
run_program "${programs_dir}/fatal-error" 'ok'
# Swift's trap ends the program with SIGTRAP (133) on some machines and SIGILL (132) on others.
case "${program_exit_code}" in
    132 | 133) ;;
    *) check "fatal-error: exit code" "${program_exit_code}" "132 or 133" ;;
esac
# The stack trace in raw changes from run to run and from machine to machine, so it is left out.
sed -E 's/\traw\t.*$//' "${work_dir}/received" | diff - program-tests/fatal-error/expected_calls.txt || exit_code=1

echo "lines: comparing the lines, changes and calls to expected_calls.txt"
bin/build-program.sh "${programs_dir}/lines" > "${work_dir}/build-output" 2>&1
check "lines: build exit code" "$?" 0
run_program "${programs_dir}/lines" 'ok\ttrue'
diff "${work_dir}/received" program-tests/lines/expected_calls.txt || exit_code=1
check "lines: exit code" "${program_exit_code}" 0

echo "long-loop: the runner stops sending lines after 10,000"
bin/build-program.sh "${programs_dir}/long-loop" > "${work_dir}/build-output" 2>&1
check "long-loop: build exit code" "$?" 0
run_program "${programs_dir}/long-loop" 'ok'
check "long-loop: lines" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "long-loop: stop" "$(grep '^@lines_stopped' "${work_dir}/received")" "$(printf '@lines_stopped\t3')"
check "long-loop: print" "$(tail -n 1 "${work_dir}/received")" "$(printf '@stdout_written\t5\t499999500000\\n')"

echo "prints: comparing the prints and calls to expected_calls.txt"
bin/build-program.sh "${programs_dir}/prints" > "${work_dir}/build-output" 2>&1
check "prints: build exit code" "$?" 0
run_program "${programs_dir}/prints" 'ok'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: exit code" "${program_exit_code}" 0
check "prints: output" "$(cat "${work_dir}/output")" ""

echo "own-print: a program's own print still gets its calls, and what it prints goes to stdout"
bin/build-program.sh "${programs_dir}/own-print" > "${work_dir}/build-output" 2>&1
check "own-print: build exit code" "$?" 0
run_program "${programs_dir}/own-print" 'ok'
check "own-print: output" "$(cat "${work_dir}/output")" "mine: hi"

echo "warning: the build shows the warnings for the student's own code"
bin/build-program.sh "${programs_dir}/warning" > "${work_dir}/build-output" 2>&1
check "warning: build exit code" "$?" 0
check "warning: features" "$(tr '\n' ' ' < "${programs_dir}/warning/program.features")" "programs.executed_lines programs.stdout_per_line "
check "warning: unreachable code" "$(grep -c "^main.swift:4:5: warning: code after 'return' will never be executed" "${work_dir}/build-output")" 1
check "warning: unused value" "$(grep -c "^main.swift:2:9: warning: initialization of immutable value 'unused' was never used" "${work_dir}/build-output")" 1
check "warning: inserted calls" "$(grep -c '__w' "${work_dir}/build-output")" 0

rm -r -- "${work_dir}" "${programs_dir}" "${events_dir}"
exit "${exit_code}"

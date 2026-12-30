#!/usr/bin/env bash

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
# $1: path to the folder that holds the program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.
# If the program stops with a fatal error, the script also sends an error_raised event to the caller,
# then an error_frame_added event for each place in main.swift on the stack.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if (( "$#" != 1 )); then
    printf 'Usage: %s path/to/program/folder/\n' "$0" >&2
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
# The build lists the features it added, one on each line, in program.features.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    {
        printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors'
        if [[ -f "$1/program.features" ]]; then
            while IFS= read -r feature; do printf '\t%s' "${feature}"; done < "$1/program.features"
        fi
        printf '\n'
    } >&9
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

if [[ ! -x program ]]; then
    echo "This folder has no built program. Run bin/build-program.sh on it first." >&2
    exit 1
fi

# The program's error output goes through a file, so a fatal error and its stack can be read from it.
# Only the end of a long error output is kept. When the caller stops the program with TERM,
# this script and the tail outlive it, so what the program wrote still reaches the error output.
# The braces keep bash's own report of a program that a signal ended, such as "Trace/breakpoint trap", out of the error output.
error_output=$(mktemp)
trap true TERM
{ ./program 2> >(trap '' TERM; exec tail -c 1048576 > "${error_output}"); } 2> /dev/null
exit_code=$?
wait $!
cat "${error_output}" >&2

if (( exit_code != 0 && exit_code != 143 )) && [[ -n "${INTEROP_CALLS:-}" ]]; then
    awk -v mode=runtime -v program="${PWD}/program" -f "${runner_dir}/bin/program_errors.awk" "${error_output}" >&9
fi
rm "${error_output}"
exit "${exit_code}"

#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder, so that bin/run-program.sh can run it.

# Arguments:
# $1: path to the folder that holds the program, with main.swift as its entry file

# Output:
# Writes the program to the file named program inside the program's folder.
# The output, error output and exit code are the compiler's.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if (( "$#" != 1 )); then
    printf 'Usage: %s path/to/program/folder/\n' "$0" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

# -wmo compiles every file in one compiler process, which takes about half the
# time of the default of one process per file.
# -g keeps the line tables, so bin/run-program.sh can find the lines of a crash's stack.
compiler_output=$(mktemp)
swiftc -wmo -g -module-name Program -o program ./*.swift 2> "${compiler_output}"
exit_code=$?
cat "${compiler_output}" >&2

if (( exit_code != 0 )) && [[ -n "${INTEROP_CALLS:-}" ]]; then
    # swiftc can name a file by its full path, which the caller doesn't need.
    sed "s|$(pwd -P)/||g" "${compiler_output}" | awk -v mode=compile -f "${runner_dir}/bin/program_errors.awk" > "${INTEROP_CALLS}"
fi
rm "${compiler_output}"
exit "${exit_code}"

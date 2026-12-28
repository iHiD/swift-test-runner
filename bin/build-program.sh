#!/usr/bin/env bash

# Synopsis:
# Build the program in a folder, so that bin/run-program.sh can run it.

# Arguments:
# $1: path to the folder that holds the program, with main.swift as its entry file

# Output:
# Writes the program to the file named program inside the program's folder,
# and lists the features the build adds to the runner's in program.features.
# The output, error output and exit code are the compiler's.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if (( "$#" != 1 )); then
    printf 'Usage: %s path/to/program/folder/\n' "$0" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

: > program.features

# The student's own code is built first, so the compiler's errors and warnings describe it.
# -wmo compiles every file in one compiler process, which takes about half the
# time of the default of one process per file.
swiftc -wmo -module-name Program -o program ./*.swift || exit

# Then the program is built again with print functions that send each print with its line.
# If that build fails, for example because the student's code defines its own print,
# the program built from the student's code is kept, and prints go to stdout.
mkdir -p .worlds
if swiftc -wmo -module-name Program -o .worlds/program ./*.swift \
    "${runner_dir}/program-support/WorldsStdout.swift" > /dev/null 2>&1; then
    mv .worlds/program program
    printf 'programs.stdout_per_line\n' >> program.features
fi

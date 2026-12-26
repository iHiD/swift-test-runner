#!/usr/bin/env bash

# Synopsis:
# Build and run the program in a folder once.

# Arguments:
# $1: path to the folder that holds the program, with main.swift as its entry file

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.
# If the program doesn't compile, the error output and exit code are the compiler's.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if (( "$#" != 1 )); then
    printf 'Usage: %s path/to/program/folder/\n' "$0" >&2
    exit 1
fi

input_dir="${1%/}"

# Build in a folder of our own, so nothing is written to the program's folder.
build_dir=$(mktemp -d) || exit 1

# -wmo compiles every file in one compiler process, which takes about half the
# time of the default of one process per file.
(cd "${input_dir}" && swiftc -wmo -module-name Program -o "${build_dir}/program" ./*.swift)
exit_code=$?

if (( exit_code == 0 )); then
    (cd "${input_dir}" && "${build_dir}/program")
    exit_code=$?
fi

rm -r -- "${build_dir}"
exit "${exit_code}"

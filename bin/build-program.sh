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

# -wmo compiles every file in one compiler process, which takes about half the
# time of the default of one process per file.

# The program is built first with print functions that send each print with its line,
# so a program that builds takes one full compile.
# They are in the WorldsStdout module, which bin/prepare-programs.sh compiled from
# program-support/WorldsStdout.swift when the image was built.
mkdir -p .worlds
lib_dir="${runner_dir}/program-support/lib"
if swiftc -wmo -module-name Program -o .worlds/program ./*.swift \
    -I "${lib_dir}" -L "${lib_dir}" -lWorldsStdout -Xfrontend -import-module -Xfrontend WorldsStdout \
    > /dev/null 2>&1; then
    # The compiler then checks the student's code alone, so its errors and warnings describe that code.
    # -emit-sil runs every check that a build runs, and stops before it generates code.
    swiftc -wmo -emit-sil -module-name Program -o /dev/null ./*.swift || exit
    mv .worlds/program program
    printf 'programs.stdout_per_line\n' >> program.features
    exit 0
fi

# If that build fails, the program is built from the student's code, and prints go to stdout.
exec swiftc -wmo -module-name Program -o program ./*.swift

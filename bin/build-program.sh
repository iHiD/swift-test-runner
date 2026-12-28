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

if [[ ! -f main.swift ]]; then
    exit 0
fi

# Then the program is built again from a copy of main.swift that bin/WorldsTrace has written,
# with calls that send each line and the variables it sets. Every line stays where it was.
# Only main.swift can hold top-level code, so the copy keeps that name in .worlds/.
# If the copy doesn't build, the program built from the student's code is kept, and runs without lines.
mkdir -p .worlds
other_files=()
for file in ./*.swift; do
    [[ "${file}" == ./main.swift ]] || other_files+=("${file}")
done
if "${runner_dir}/bin/WorldsTrace" main.swift > .worlds/main.swift 2> /dev/null \
    && swiftc -wmo -module-name Program -o .worlds/program .worlds/main.swift "${other_files[@]}" \
        "${runner_dir}/program-support/WorldsTrace.swift" > /dev/null 2>&1; then
    mv .worlds/program program
    printf 'programs.executed_lines\n' >> program.features
fi

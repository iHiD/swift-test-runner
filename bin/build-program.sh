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

# The traced copy is built first, so a program that builds takes one full compile.
# bin/WorldsTrace writes a copy of main.swift with calls that send each line and the variables it sets,
# and every line stays where it was. Only main.swift can hold top-level code, so the copy keeps that name in .worlds/.
# The copy links the WorldsTrace module, which bin/prepare-programs.sh compiled from
# program-support/WorldsTrace.swift when the image was built.
mkdir -p .worlds
other_files=()
for file in ./*.swift; do
    [[ "${file}" == ./main.swift ]] || other_files+=("${file}")
done
lib_dir="${runner_dir}/program-support/lib"
if [[ -f main.swift ]] && "${runner_dir}/bin/WorldsTrace" main.swift > .worlds/main.swift 2> /dev/null \
    && swiftc -wmo -module-name Program -o .worlds/program .worlds/main.swift "${other_files[@]}" \
        -I "${lib_dir}" -L "${lib_dir}" -lWorldsTrace -Xfrontend -import-module -Xfrontend WorldsTrace \
        > /dev/null 2>&1; then
    # The copy's errors and warnings would name the inserted calls, so the compiler then checks the student's own code.
    # -emit-sil runs every check that a build runs, and stops before it generates code.
    swiftc -wmo -emit-sil -module-name Program -o /dev/null ./*.swift || exit
    mv .worlds/program program
    printf 'programs.executed_lines\n' >> program.features
    exit 0
fi

# If the copy doesn't build, the program is built from the student's code, and runs without lines.
exec swiftc -wmo -module-name Program -o program ./*.swift

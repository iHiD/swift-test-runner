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
    printf '@launched\ttests.results_per_test\ttests.task_ids\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")

cd "$1" || exit 1

: > program.features

# -wmo compiles every file in one compiler process, which takes about half the
# time of the default of one process per file.
# -g keeps the line tables, so bin/run-program.sh can find the lines of a crash's stack.

# Runs the compiler on the student's own files, and shows its errors and warnings.
# If it fails, each error is also sent to the caller as an event.
# $@: the compiler's arguments
check_student_code() {
    local compiler_output exit_code
    compiler_output=$(mktemp)
    swiftc "$@" 2> "${compiler_output}"
    exit_code=$?
    cat "${compiler_output}" >&2
    if (( exit_code != 0 )) && [[ -n "${INTEROP_CALLS:-}" ]]; then
        # swiftc can name a file by its full path, which the caller doesn't need.
        sed "s|$(pwd -P)/||g" "${compiler_output}" | awk -v mode=compile -f "${runner_dir}/bin/program_errors.awk" > "${INTEROP_CALLS}"
    fi
    rm "${compiler_output}"
    return "${exit_code}"
}

# bin/WorldsTrace writes a copy of main.swift with calls that send each line and the variables it sets,
# and every line stays where it was. Only main.swift can hold top-level code, so the copy keeps that name in .worlds/.
mkdir -p .worlds
other_files=()
for file in ./*.swift; do
    [[ "${file}" == ./main.swift ]] || other_files+=("${file}")
done
traced=false
if [[ -f main.swift ]] && "${runner_dir}/bin/WorldsTrace" main.swift > .worlds/main.swift 2> /dev/null; then
    traced=true
fi

# Builds the program into .worlds/program from the main file given and the student's other files,
# with the runner's modules named. bin/prepare-programs.sh compiled each module from program-support/
# when the image was built: WorldsTrace receives the traced copy's calls, and WorldsStdout has print functions
# that send each print with its line.
# $1: the main file, $2...: the modules
lib_dir="${runner_dir}/program-support/lib"
build_with() {
    local main=$1 module
    shift
    local module_flags=()
    for module in "$@"; do
        module_flags+=(-l"${module}" -Xfrontend -import-module -Xfrontend "${module}")
    done
    swiftc -wmo -g -module-name Program -o .worlds/program "${main}" "${other_files[@]}" \
        -I "${lib_dir}" -L "${lib_dir}" "${module_flags[@]}" > /dev/null 2>&1
}

# The traced copy is built first with both modules, so a program that builds takes one full compile.
# The copy's errors and warnings would name the inserted calls, so the compiler then checks the student's own code.
# -emit-sil runs every check that a build runs, and stops before it generates code.
if [[ "${traced}" == true ]] && build_with .worlds/main.swift WorldsTrace WorldsStdout; then
    check_student_code -wmo -emit-sil -module-name Program -o /dev/null ./*.swift || exit
    mv .worlds/program program
    printf 'programs.executed_lines\nprograms.stdout_per_line\n' >> program.features
    exit 0
fi

# If that build fails, the student's code is built alone, so the compiler's errors describe it.
check_student_code -wmo -g -module-name Program -o program ./*.swift || exit

# If the student's code builds, for example with its own print, each feature is tried alone.
# If neither builds, the program built from the student's code is kept.
if [[ "${traced}" == true ]] && build_with .worlds/main.swift WorldsTrace; then
    printf 'programs.executed_lines\n' >> program.features
elif [[ -f main.swift ]] && build_with ./main.swift WorldsStdout; then
    printf 'programs.stdout_per_line\n' >> program.features
else
    exit 0
fi
mv .worlds/program program

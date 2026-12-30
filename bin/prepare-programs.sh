#!/usr/bin/env bash

# Synopsis:
# Get the image ready to build students' programs quickly. The Dockerfile runs this once.

# Output:
# Compiles each file in program-support/ into a module of the same name in program-support/lib/,
# such as WorldsTrace.swift into WorldsTrace.swiftmodule and libWorldsTrace.a.
# bin/build-program.sh then links the module into a program, so each build compiles only the student's files.
# It then builds a small program with bin/build-program.sh, which fills the compiler's module cache.
# Without the cache, the first compile in each new container builds the Glibc module again, which takes about 0.3 seconds.

# Example:
# ./bin/prepare-programs.sh

set -euo pipefail

runner_dir=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")
lib_dir="${runner_dir}/program-support/lib"
mkdir -p "${lib_dir}"

for file in "${runner_dir}"/program-support/*.swift; do
    module=$(basename "${file}" .swift)
    swiftc -O -parse-as-library -emit-library -static -emit-module \
        -module-name "${module}" -emit-module-path "${lib_dir}/${module}.swiftmodule" \
        -o "${lib_dir}/lib${module}.a" "${file}"
done

warm_up=$(mktemp -d)
cat > "${warm_up}/main.swift" <<'SWIFT'
#if canImport(Glibc)
import Glibc
#endif
let greeting = "hello"
print(greeting)
SWIFT
"${runner_dir}/bin/build-program.sh" "${warm_up}" > /dev/null
rm -r "${warm_up}"

#!/bin/sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.u as the file that defines `main`

# Output:
# Nothing if the program compiles.
# Otherwise UCM's error on the error output, with the line of the code it is about, and exit code 1.
# The built program is left in the folder as build/program.uc.
# If it sends each print with its line, build/features names programs.stdout_per_line for bin/run-program.sh.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

worlds_dir=$(cd "$(dirname "$0")/worlds" && pwd) || exit 1

cd "$1" || exit 1
mkdir -p build || exit 1
rm -f build/program.uc build/plain.uc build/traced.uc build/printed.uc build/build.output.md build/fallback.output.md build/features

if [ ! -f main.u ]; then
    echo "$1 has no main.u." >&2
    exit 1
fi

# UCM writes to the codebase it works on, so it gets a copy, as it does in bin/run.sh.
codebase=$(mktemp -d) || exit 1
trap 'rm -rf "${codebase}"' EXIT
cp -a /opt/test-runner/tmp/testRunner/.unison "${codebase}"/ || exit 1

# Every other .u file in the folder is a library of the program.
# UCM loads them as one file, so the order of the files doesn't matter.
: > build/library.u
libraries=""
for file in *.u; do
    if [ -f "${file}" ] && [ "${file}" != main.u ]; then
        cat "${file}" >> build/library.u
        echo >> build/library.u
        libraries="${libraries} ${file}"
    fi
done

# Unison gives a function no way to learn the line it was called from.
# A library that needs the line can put preprocess.awk in the folder.
# It gets the libraries and main.u, and prints the main.u to build in its place.
# shellcheck disable=SC2086
if [ -f preprocess.awk ] && awk -f preprocess.awk -- ${libraries} main.u > build/main.u && ! cmp -s main.u build/main.u; then
    preprocessed=true
else
    preprocessed=false
    cp main.u build/main.u
fi

# A copy in which each print sends its text with its line, built from the copy above.
# bin/worlds/stdout.awk explains how.
# The Dockerfile adds bin/worlds to the image's codebase, so the copy only calls it.
awk -f "${worlds_dir}/stdout.awk" build/main.u > build/printed.u

# Loads the libraries, then main.u as it was written, so UCM's errors show the program's own text.
load_program() {
    if [ -n "${libraries}" ]; then
        echo 'scratch/main> load build/library.u'
        echo 'scratch/main> add'
    fi
    echo 'scratch/main> load main.u'
}

# Each compile takes UCM a while, so the build compiles only the copy with every feature.
# It goes in a block of its own, so the output shows whether main.u loaded.
{
    echo '```ucm'
    load_program
    echo '```'
    echo
    echo '```ucm'
    echo 'scratch/main> move.namespace lib.runner.lib.worlds lib.worlds'
    echo 'scratch/main> load build/printed.u'
    echo 'scratch/main> add'
    echo 'scratch/main> compile main build/printed'
    echo '```'
} > build/build.md

ucm transcript.fork build/build.md --codebase "${codebase}" > build/build.log 2>&1
output=build/build.output.md

# If main.u loads but the copy doesn't compile, a second transcript builds main.u, then the copy made by preprocess.awk.
if [ ! -f build/printed.uc ] && grep -q '^scratch/main> load build/printed.u' "${output}" 2> /dev/null; then
    {
        echo '```ucm'
        load_program
        echo 'scratch/main> add'
        echo 'scratch/main> compile main build/plain'
        if [ "${preprocessed}" = true ]; then
            echo 'scratch/main> load build/main.u'
            echo 'scratch/main> update'
            echo 'scratch/main> compile main build/traced'
        fi
        echo '```'
    } > build/fallback.md
    ucm transcript.fork build/fallback.md --codebase "${codebase}" >> build/build.log 2>&1
    output=build/fallback.output.md
fi

if [ -f build/printed.uc ]; then
    mv build/printed.uc build/program.uc
    printf '\tprograms.stdout_per_line' > build/features
elif [ -f build/traced.uc ]; then
    mv build/traced.uc build/program.uc
    rm build/plain.uc
elif [ -f build/plain.uc ]; then
    mv build/plain.uc build/program.uc
elif [ -f "${output}" ]; then
    awk 'found && !/^```/ { print } /^The transcript failed due to an error/ { found = 1 }' "${output}" >&2
    exit 1
else
    cat build/build.log >&2
    exit 1
fi

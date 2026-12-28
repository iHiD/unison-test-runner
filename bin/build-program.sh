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
rm -f build/program.uc build/plain.uc build/traced.uc build/printed.uc build/build.output.md build/features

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

{
    echo '```ucm'
    if [ -n "${libraries}" ]; then
        echo 'scratch/main> load build/library.u'
        echo 'scratch/main> add'
    fi
    echo 'scratch/main> load main.u'
    echo 'scratch/main> add'
    echo 'scratch/main> compile main build/plain'
    # Unison gives a function no way to learn the line it was called from.
    # A library that needs the line can put preprocess.awk in the folder.
    # It gets the libraries and main.u, and prints the main.u to build in its place.
    # main.u is built first as it was written, so UCM's errors show the program's own text.
    # shellcheck disable=SC2086
    if [ -f preprocess.awk ] && awk -f preprocess.awk -- ${libraries} main.u > build/main.u && ! cmp -s main.u build/main.u; then
        echo 'scratch/main> load build/main.u'
        echo 'scratch/main> update'
        echo 'scratch/main> compile main build/traced'
    else
        cp main.u build/main.u
    fi
    # A copy in which each print sends its text with its line, built from the copy above.
    # bin/worlds/stdout.awk explains how.
    awk -f "${worlds_dir}/stdout.awk" build/main.u > build/printed.u
    cat "${worlds_dir}/events.u" "${worlds_dir}/stdout.u" > build/worlds.u
    echo 'scratch/main> load build/worlds.u'
    echo 'scratch/main> add'
    echo 'scratch/main> load build/printed.u'
    echo 'scratch/main> update'
    echo 'scratch/main> compile main build/printed'
    echo '```'
} > build/build.md

ucm transcript.fork build/build.md --codebase "${codebase}" > build/build.log 2>&1

# If a changed main.u doesn't compile, the program built from the code before that change is used.
if [ -f build/printed.uc ]; then
    mv build/printed.uc build/program.uc
    rm -f build/plain.uc build/traced.uc
    printf '\tprograms.stdout_per_line' > build/features
elif [ -f build/traced.uc ]; then
    mv build/traced.uc build/program.uc
    rm build/plain.uc
elif [ -f build/plain.uc ]; then
    mv build/plain.uc build/program.uc
elif [ -f build/build.output.md ]; then
    awk 'found && !/^```/ { print } /^The transcript failed due to an error/ { found = 1 }' build/build.output.md >&2
    exit 1
else
    cat build/build.log >&2
    exit 1
fi

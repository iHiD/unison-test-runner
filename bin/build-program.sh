#!/bin/sh

# Synopsis:
# Build the program in a folder once, so bin/run-program.sh can run it any number of times.

# Arguments:
# $1: path to the folder that holds the program, with main.u as the file that defines `main`

# Output:
# Nothing if the program compiles.
# Otherwise UCM's error on the error output, with the line of the code it is about, and exit code 1.
# The error also goes down the calls pipe as @error_raised.
# The built program is left in the folder as build/program.uc.
# build/features names the features of that build for bin/run-program.sh,
# because a build that falls back to an earlier copy of main.u has fewer.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/" >&2
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' > "${INTEROP_CALLS}"
fi

worlds_dir=$(cd "$(dirname "$0")/worlds" && pwd) || exit 1

cd "$1" || exit 1
mkdir -p build || exit 1
rm -f build/program.uc build/plain.uc build/traced.uc build/printed.uc build/lines.uc build/build.output.md build/fallback.output.md build/names.tsv build/features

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

# The Dockerfile adds bin/worlds to the image's codebase, so the copies below only call it.
# Worlds.main runs main, and sends the failure that ends it as @error_raised.
# Each copy brings its own Worlds.main, for the main in that copy.
entry() {
    printf '\nWorlds.main : %s{IO} ()\nWorlds.main = do Worlds.run main\n' "'"
}

# A copy in which each print sends its text with its line, built from the copy above.
# bin/worlds/stdout.awk explains how.
awk -f "${worlds_dir}/stdout.awk" build/main.u > build/printed.u

# A copy that also sends each line it runs and each variable it sets.
# bin/worlds/lines.awk explains how.
if awk -f "${worlds_dir}/lines.awk" build/printed.u > build/lines.u 2> build/lines.log; then
    lines=true
    entry >> build/lines.u
else
    lines=false
fi
entry >> build/printed.u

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
output=build/build.output.md
if [ "${lines}" = true ]; then
    {
        echo '```ucm'
        load_program
        echo '```'
        echo
        echo '```ucm'
        echo 'scratch/main> move.namespace lib.runner.lib.worlds lib.worlds'
        echo 'scratch/main> load build/lines.u'
        echo 'scratch/main> add'
        echo 'scratch/main> compile Worlds.main build/lines'
        # A compiled program shows a constructor by its hash, so the build looks up the hash of each of the program's own.
        # bin/worlds/install.sh looks up base's.
        # A name that UCM doesn't know stops the transcript here, after the program is built.
        awk -f "${worlds_dir}/constructors.awk" main.u | sed 's/^/scratch\/main> names /'
        echo '```'
    } > build/build.md
    ucm transcript.fork build/build.md --codebase "${codebase}" > build/build.log 2>&1
fi

# If lines.awk couldn't make the copy, or main.u loads but the copy doesn't compile,
# a second transcript builds main.u, then each copy before the last, and the build uses the last that compiles.
if [ "${lines}" = false ] || { [ ! -f build/lines.uc ] && grep -q '^scratch/main> load build/lines.u' "${output}" 2> /dev/null; }; then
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
        echo 'scratch/main> move.namespace lib.runner.lib.worlds lib.worlds'
        echo 'scratch/main> load build/printed.u'
        echo 'scratch/main> update'
        echo 'scratch/main> compile Worlds.main build/printed'
        echo '```'
    } > build/fallback.md
    ucm transcript.fork build/fallback.md --codebase "${codebase}" >> build/build.log 2>&1
    output=build/fallback.output.md
fi

if [ -f build/lines.uc ]; then
    mv build/lines.uc build/program.uc
    printf '\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line' > build/features
    cp /opt/test-runner/tmp/names.tsv build/names.tsv
    awk -f "${worlds_dir}/names.awk" build/build.output.md >> build/names.tsv
elif [ -f build/printed.uc ]; then
    mv build/printed.uc build/program.uc
    rm -f build/plain.uc build/traced.uc
    printf '\tprograms.structured_errors\tprograms.stdout_per_line' > build/features
elif [ -f build/traced.uc ]; then
    mv build/traced.uc build/program.uc
    rm build/plain.uc
elif [ -f build/plain.uc ]; then
    mv build/plain.uc build/program.uc
elif [ -f "${output}" ]; then
    awk 'found && !/^```/ { print } /^The transcript failed due to an error/ { found = 1 }' "${output}" > build/error.txt
    cat build/error.txt >&2
    if [ -n "${INTEROP_CALLS:-}" ]; then
        # An interactive UCM shows the code that the error is about in colour, which gives the error's columns.
        {
            if [ -n "${libraries}" ]; then
                echo 'load build/library.u'
                echo 'add'
            fi
            echo 'load main.u'
        } | UNISON_LSP_ENABLED=false ucm --codebase "${codebase}" > build/coloured.txt 2>&1
        awk -f "${worlds_dir}/compile-error.awk" build/error.txt build/coloured.txt >> "${INTEROP_CALLS}"
    fi
    exit 1
else
    cat build/build.log >&2
    exit 1
fi

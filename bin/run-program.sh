#!/bin/sh

# Synopsis:
# Run the program in a folder once, after bin/build-program.sh has built it.

# Arguments:
# $1: path to the folder that holds the program

# Environment:
# INTEROP_CALLS and INTEROP_REPLIES are the paths of two named pipes, set by the caller.
# The program inherits them, and its library uses them to talk to the caller.

# Output:
# The program's output, error output and exit code.

# Example:
# INTEROP_CALLS=/tmp/calls INTEROP_REPLIES=/tmp/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/" >&2
    exit 1
fi

cd "$1" || exit 1

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
# bin/build-program.sh leaves the features that only some builds have in build/features.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf '@launched\ttests.results_per_test\tprograms.stdout%s\n' "$(cat build/features 2> /dev/null)" >&9
fi

if [ ! -f build/program.uc ]; then
    echo "$1 has no built program. Run bin/build-program.sh first." >&2
    exit 1
fi

# A Unison program has no way to end with an exit code.
# A program that sends its failure as @error_raised writes to this file, and the script then exits with 1.
WORLDS_FAILED=$(mktemp) || exit 1
export WORLDS_FAILED
ucm run.compiled build/program.uc
exit_code=$?
if [ "${exit_code}" -eq 0 ] && [ -s "${WORLDS_FAILED}" ]; then
    exit_code=1
fi
rm "${WORLDS_FAILED}"
exit "${exit_code}"

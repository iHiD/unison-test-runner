#!/bin/sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

cd "$(dirname "$0")/.." || exit 1

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
    build_exit_code=$?
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    rm -f "${work_dir}/calls" "${work_dir}/replies"
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # The caller holds both pipes open for reading and writing, so no open waits for the program.
    (
        exec 3<> "${work_dir}/calls" 4<> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            [ "${call}" = "end of calls" ] && break
            printf '%s\n' "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller reads what the program sent before this line, then stops.
    echo "end of calls" > "${work_dir}/calls"
    wait "${caller}"
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: one build, then three runs of it"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
# The runs below would fail if they built the program again.
rm "${work_dir}/program/main.u"

echo "maze: comparing the calls to expected_calls.txt"
run_program 'ok\ttrue'
diff "${work_dir}/received" program-tests/maze/expected_calls.txt || exit_code=1
check "maze: exit code" "${program_exit_code}" 0
check "maze: output" "$(cat "${work_dir}/output")" "Finished"

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines,program_started 0,@line_started 3,move 3,"
check "maze, failed call: output" "$(cat "${work_dir}/output")" ""

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines,program_started 0,@line_started 3,move 3,"
check "maze, done: exit code" "${program_exit_code}" 0
check "maze, done: output" "$(cat "${work_dir}/output")" ""

echo "lines: comparing the start of the calls to expected_calls.txt"
build_program program-tests/lines
check "lines: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
head -n "$(wc -l < program-tests/lines/expected_calls.txt)" "${work_dir}/received" | diff - program-tests/lines/expected_calls.txt || exit_code=1
check "lines: lines sent" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "lines: last call" "$(tail -n 1 "${work_dir}/received")" "$(printf '@lines_stopped\t16')"
check "lines: output" "$(cat "${work_dir}/output")" "Finished"

echo "own-worlds: a program that the line tracer can't build runs without it"
build_program program-tests/own-worlds
check "own-worlds: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "own-worlds: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout,program_started 0,move 5,"
check "own-worlds: output" "$(cat "${work_dir}/output")" "3"

echo "does-not-compile: UCM's error comes back from the build"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q '^ *4 | *printLine 42$' "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no error for line 4"
    cat "${work_dir}/build-output"
    exit_code=1
}

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

rm -r "${work_dir}"
exit ${exit_code}

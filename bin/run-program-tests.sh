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
# What the build sends on the calls pipe goes to a file.
# $1: program folder
build_program() {
    rm -rf "${work_dir}/program"
    cp -r "$1" "${work_dir}/program"
    : > "${work_dir}/build-calls"
    INTEROP_CALLS="${work_dir}/build-calls" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2>&1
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
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a failed call stops the program"
run_program 'error\tYou walked into a wall'
check "maze, failed call: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,program_started 0,@line_started 3,move 3,"
check "maze, failed call: output" "$(cat "${work_dir}/output")" ""

echo "maze: a done reply ends the program"
run_program 'done'
check "maze, done: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.executed_lines programs.structured_errors programs.stdout_per_line,program_started 0,@line_started 3,move 3,"
check "maze, done: exit code" "${program_exit_code}" 0
check "maze, done: output" "$(cat "${work_dir}/output")" ""

echo "lines: comparing the start of the calls to expected_calls.txt"
build_program program-tests/lines
check "lines: build exit code" "${build_exit_code}" 0
run_program 'ok\ttrue'
head -n "$(wc -l < program-tests/lines/expected_calls.txt)" "${work_dir}/received" | diff - program-tests/lines/expected_calls.txt || exit_code=1
check "lines: lines sent" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "lines: last calls" "$(tail -n 2 "${work_dir}/received" | tr '\n\t' ',|')" '@lines_stopped|16,@stdout_written|28|Finished\n,'
check "lines: output" "$(cat "${work_dir}/output")" ""

echo "own-worlds: a program that the line tracer can't build runs without it"
build_program program-tests/own-worlds
check "own-worlds: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "own-worlds: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout programs.structured_errors programs.stdout_per_line,program_started 0,move 5,@stdout_written 6 3\n,"
check "own-worlds: output" "$(cat "${work_dir}/output")" ""

echo "prints: comparing the calls to expected_calls.txt"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
run_program 'ok'
grep -v '^@line_started\|^@variable_changed' "${work_dir}/received" | diff - program-tests/prints/expected_calls.txt || exit_code=1
check "prints: output" "$(cat "${work_dir}/output")" "straight to stdout"

echo "own-run: a program that the error catcher can't build runs without it"
build_program program-tests/own-run
check "own-run: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "own-run: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout,program_started 0,move 5,"
check "own-run: output" "$(cat "${work_dir}/output")" "3"

echo "own-print: a program that the print tracer can't build runs without it"
build_program program-tests/own-print
check "own-print: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "own-print: calls" "$(tr '\n\t' ', ' < "${work_dir}/received")" "@launched tests.results_per_test programs.stdout,program_started 0,move 5,"
check "own-print: output" "$(cat "${work_dir}/output")" "3"

echo "does-not-compile: UCM's error comes back from the build"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
grep -q '^ *4 | *printLine 42$' "${work_dir}/build-output" || {
    echo "does-not-compile: the build's output has no error for line 4"
    cat "${work_dir}/build-output"
    exit_code=1
}
check "does-not-compile: error sent" "$(sed -n 2p "${work_dir}/build-calls" | cut -f 1-9)" "$(printf '@error_raised\tcompile\t4\t\tThe 1st argument to `printLine` has type: Nat but I expected: Text\tstart_column\t3\tend_column\t12')"

echo "does-not-compile: a program that wasn't built doesn't run"
run_program 'ok'
check "does-not-compile: exit code" "${program_exit_code}" 1
grep -q "Run bin/build-program.sh first" "${work_dir}/output" || {
    echo "does-not-compile: the output doesn't say that the program wasn't built"
    exit_code=1
}

echo "syntax-error: a parse error is sent with the kind syntax"
build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
check "syntax-error: error sent" "$(sed -n 2p "${work_dir}/build-calls" | cut -f 1-9)" "$(printf '@error_raised\tsyntax\t4\t\tI was surprised to find a = here.\tstart_column\t7\tend_column\t8')"

echo "runtime-error: the failure that ends the program is sent"
build_program program-tests/runtime-error
check "runtime-error: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "runtime-error: calls" "$(tr '\n\t' ',|' < "${work_dir}/received")" "@launched|tests.results_per_test|programs.stdout|programs.executed_lines|programs.structured_errors|programs.stdout_per_line,program_started|0,@line_started|3,move|3,@line_started|4,@stdout_written|4|before\\n,@line_started|5,@variable_changed|5|n|0,@line_started|6,@error_raised|runtime|6|ArithmeticFailure|divide by zero,"
check "runtime-error: exit code" "${program_exit_code}" 1
check "runtime-error: output" "$(cat "${work_dir}/output")" ""

rm -r "${work_dir}"
exit ${exit_code}

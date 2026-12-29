#!/bin/sh

# Synopsis:
# Add the library in bin/worlds to the image's codebase, so bin/build-program.sh doesn't load it for every build.
# The Dockerfile runs it.

# The library goes in lib.runner.lib.worlds, where UCM doesn't look for the names in a program,
# so main.u loads as it would without the library.
# Before the build loads a copy that calls it, such as Worlds.send, it moves the library to lib.worlds.

set -e

codebase=/opt/test-runner/tmp/testRunner
cd "$(dirname "$0")"

cat ./*.u > /tmp/worlds.u
printf 'load /tmp/worlds.u\nadd\nmove.namespace Worlds lib.runner.lib.worlds.Worlds\n' | UNISON_LSP_ENABLED=false ucm --codebase "${codebase}" > /dev/null

# An interactive UCM carries on after an error, so this transcript fails the image's build if the library wasn't added.
printf '```ucm\nscratch/main> view lib.runner.lib.worlds.Worlds.send\n```\n' > /tmp/worlds.md
ucm transcript.fork /tmp/worlds.md --codebase "${codebase}" > /dev/null

rm /tmp/worlds.u /tmp/worlds.md /tmp/worlds.output.md

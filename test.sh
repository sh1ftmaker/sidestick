#!/bin/zsh
# Runs the tests. With only the Command Line Tools installed, Swift Testing has to be pointed out to the compiler.
cd "${0:A:h}"
d=/Library/Developer/CommandLineTools/Library/Developer
if [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
  exec swift test --disable-xctest -Xswiftc -F$d/Frameworks -Xlinker -F$d/Frameworks \
    -Xlinker -rpath -Xlinker $d/Frameworks -Xlinker -rpath -Xlinker $d/usr/lib "$@"
fi
exec swift test "$@"

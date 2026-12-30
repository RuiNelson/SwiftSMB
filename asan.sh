#!/bin/zsh

# Runs the test suite under AddressSanitizer (macOS).
#
# SwiftPM does not link the ASan runtime into the dynamic `libsmb2` product, so pass it to the linker explicitly.
# Exit tests run in a child process that loads the ASan runtime too late to intercept its calls, and ASan would abort it
# before the test starts. `verify_interceptors=0` lets it run; the main test process is checked as usual.
# Extra arguments are forwarded to `swift test`, for example `zsh asan.sh --filter SMBNotify`.

set -e

runtime=$(xcrun clang -print-file-name=libclang_rt.asan_osx_dynamic.dylib)
export ASAN_OPTIONS="verify_interceptors=0${ASAN_OPTIONS:+:$ASAN_OPTIONS}"
swift test --sanitize=address -Xlinker "$runtime" -Xlinker -rpath -Xlinker "${runtime:h}" "$@"

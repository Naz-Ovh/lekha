# Lekha build and gate recipes.
# All build outputs live under build/ and temporary tool/test binaries under build/tmp/.
# just check / just test / just check-cross discover every package
# under cmd/, src/ and tools/ through tools/gate. Only the onaz and
# lekha collections are used.

# Build the embedded dictionary blob into build/dict.bin
dict:
    mkdir -p build/tmp && odin run tools/dictc -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/tmp/dictc

# Type-check every package in the collection (host OS only)
check: dict
    mkdir -p build/tmp && odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/tmp/gate -- check

# Type-check every package for Linux arm64
check-cross: dict
    mkdir -p build/tmp && odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/tmp/gate -- check-cross

# Run every package's tests (only packages with *_test.odin)
test: dict
    mkdir -p build/tmp && odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/tmp/gate -- test

# Build the lekha binary into build/lekha
build: dict
    mkdir -p build && odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/lekha

# Build the release lekha binary into build/lekha
release: dict
    mkdir -p build && odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -o:speed -lto:thin -min-link-libs -out:build/lekha

# Build and run the latency, allocation, startup, and RSS benchmark
bench: dict
    mkdir -p build/tmp && odin run tools/bench -collection:onaz=vendor/onaz/lib -collection:lekha=src -o:speed -out:build/tmp/bench

# Build release packages (.deb, .rpm, .pkg.tar.zst, install.sh) into build/pkg/
pack: release
    mkdir -p build/tmp && odin run tools/pack -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:build/tmp/pack

# Alias for pack: build release packages into build/pkg/
package: pack

# Verify VERSION is valid SemVer and >= highest git tag
check-version:
    ./scripts/check-version.sh

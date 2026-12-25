# Lekha build and gate recipes.
# just check / just test / just check-cross discover every package
# under cmd/, src/ and tools/ through tools/gate. Only the onaz and
# lekha collections are used.

# Build the embedded dictionary blob into build/dict.bin
dict:
    odin run tools/dictc -collection:onaz=vendor/onaz/lib -collection:lekha=src

# Type-check every package in the collection (host OS only)
check: dict
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- check

# Type-check every package for Linux arm64
check-cross:
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- check-cross

# Run every package's tests (only packages with *_test.odin)
test: dict
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- test

# Build the lekha binary into the repo root
build: dict
    odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:lekha

# Build the release lekha binary into the repo root
release: dict
    odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -o:speed -lto:thin -min-link-libs -out:lekha

# Build and run the latency, allocation, startup, and RSS benchmark
bench: dict
    odin run tools/bench -collection:onaz=vendor/onaz/lib -collection:lekha=src -o:speed

# Build release packages (.deb, .rpm, .pkg.tar.zst, install.sh) into build/pkg/
pack: release
    odin run tools/pack -collection:onaz=vendor/onaz/lib -collection:lekha=src

# Alias for pack: build release packages into build/pkg/
package: pack

# Verify VERSION is valid SemVer and >= highest git tag
check-version:
    ./scripts/check-version.sh

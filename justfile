# Lekha build and gate recipes.
# just check / just test / just check-cross discover every package
# under cmd/, src/ and tools/ through tools/gate. Only the onaz and
# lekha collections are used.

# Type-check every package in the collection (host OS only)
check:
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- check

# Type-check every package for Linux arm64
check-cross:
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- check-cross

# Run every package's tests (only packages with *_test.odin)
test:
    odin run tools/gate -collection:onaz=vendor/onaz/lib -collection:lekha=src -- test

# Build the lekha binary into the repo root
build:
    odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -out:lekha

# Build the release lekha binary into the repo root
release:
    odin build cmd/lekha -collection:onaz=vendor/onaz/lib -collection:lekha=src -o:speed -lto:thin -min-link-libs -out:lekha

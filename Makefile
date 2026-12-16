.PHONY: build test release
build:
	sh Scripts/build.sh

test:
	swift test

# A signed zip for other people, for the Homebrew formula. See Scripts/release.sh.
release:
	sh Scripts/release.sh

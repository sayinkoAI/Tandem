.PHONY: build test
build:
	sh Scripts/build.sh

test:
	swift test

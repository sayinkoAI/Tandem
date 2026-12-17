.PHONY: build install test release
build:
	sh Scripts/build.sh

install: build
	rm -rf /Applications/Tandem.app
	ditto build/Tandem.app /Applications/Tandem.app
	rm -rf build/Tandem.app build/tandem
	printf 'Installed /Applications/Tandem.app\n'

test:
	swift test

# A signed zip for other people, for the Homebrew formula. See Scripts/release.sh.
release:
	sh Scripts/release.sh

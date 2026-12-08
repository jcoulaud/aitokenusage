.PHONY: build test live-test bench app release run format lint clean

build:
	swift build

test:
	swift test

live-test:
	AITU_LIVE=1 swift test --filter LiveTests

bench:
	bash -o pipefail -c 'AITU_BENCH=1 swift test --filter BenchTests | grep BENCH'

app:
	scripts/bundle.sh release

release:
	scripts/start-release.sh $(VERSION)

run:
	scripts/bundle.sh debug
	-pkill -x AITokenUsage
	open ".build/AI Token Usage.app"

format:
	swift format --in-place --recursive Package.swift Sources Tests

lint:
	swift format lint --strict --recursive Package.swift Sources Tests

clean:
	swift package clean

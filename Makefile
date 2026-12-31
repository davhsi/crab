.PHONY: models build run cli test clean

# Download the default TinyASR pack (en/es/it/pt + VAD + paragraph model) into ./models
models:
	bash scripts/fetch-models.sh

# Build dist/Crab.app (also rebuilds the Rust library and fetches models if needed)
build:
	bash scripts/bundle.sh release

# Build and launch the menu-bar app
run: build
	open dist/Crab.app

# Example headless use of the same pipeline:
#   make cli WAV=/path/to/16k.wav
cli:
	cd macos && swift run Crab --transcribe "$(WAV)" --language en --cleanup polish --models ../models

clean:
	rm -rf macos/.build dist

# Rebuild after changing vendor/tinyasr sources
rebuild-rust:
	REBUILD_TINYASR=1 bash scripts/bundle.sh release

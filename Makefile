.PHONY: all macos ios clean test-monitor

all: macos ios

macos:
	@echo "==> Building macOS Companion..."
	cd macos && swift build -c release

ios:
	@echo "==> Building iOS Tweak..."
	cd ios && make package

clean:
	@echo "==> Cleaning..."
	cd macos && rm -rf .build
	cd ios && make clean

test-monitor:
	python3 scripts/mock_mesh.py listen

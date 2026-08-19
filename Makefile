.PHONY: all macos ios android clean test-monitor

all: macos ios android

macos:
	@echo "==> Building macOS Companion..."
	cd macos && swift build -c release

ios:
	@echo "==> Building iOS Tweak..."
	cd ios && make package

android:
	@echo "==> Building Android TV Companion APK..."
	cd android && ./gradlew assembleDebug

clean:
	@echo "==> Cleaning..."
	cd macos && rm -rf .build
	cd ios && make clean
	cd android && ./gradlew clean

test-monitor:
	python3 scripts/mock_mesh.py listen

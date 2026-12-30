PAREO_APP := /Applications/Pareo.app

.PHONY: build bundle release

build:
	swift build

bundle:
	./scripts/build-native.sh

ifeq ($(shell uname -s),Darwin)
release: bundle
	@bash scripts/release.sh "$(PAREO_APP)"
else
release:
	@echo "安装 Pareo.app 需要 macOS" >&2
	@exit 1
endif

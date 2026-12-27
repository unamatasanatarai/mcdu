.DEFAULT_GOAL := help
.PHONY: help build debug run kill test coverage dmg revoke clean

APP_NAME  ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$APP_NAME"')
APP_DISPLAY_NAME ?= $(shell bash -c 'source ./scripts/config.sh && echo "$${APP_DISPLAY_NAME:-$$APP_NAME}"')
BUNDLE_ID ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$BUNDLE_ID"')
APP_BUNDLE := build/$(APP_NAME).app
RELEASE_ARCHS ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$RELEASE_ARCHS"')

## help: Display this help message
help:
	@echo "Usage: make [target]"
	@echo ""
	@echo "Targets:"
	@awk '/^##/ { printf "  \033[36m%-20s\033[0m %s\n", substr($$2, 1, length($$2)-1), substr($$0, index($$0, $$3)) }' $(MAKEFILE_LIST)

## build: Compile universal application bundle (.app), incrementing BUILD_NUMBER, and verify both slices
build:
	@ARCHS="$(RELEASE_ARCHS)" ./scripts/build.sh
	@info="$$(lipo -info "$(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)")"; echo "$$info"; \
		for a in $(RELEASE_ARCHS); do case "$$info" in *"$$a"*) ;; *) echo "Error: missing $$a slice" >&2; exit 1;; esac; done

## debug: Fast single-architecture debug build (-Onone)
debug:
	@DEBUG=1 ./scripts/build.sh

## run: Kill running app, rebuild (debug), and launch application
run: kill debug
	@echo "==> Launching $(APP_DISPLAY_NAME).app..."
	@open "$(APP_BUNDLE)"

## kill: Terminate running application instances
kill:
	@echo "==> Terminating running $(APP_NAME) instances..."
	@pkill -x "$(APP_NAME)" 2>/dev/null || true
	@pkill -x "$(APP_DISPLAY_NAME)" 2>/dev/null || true
	@pkill -f "$(APP_BUNDLE)" 2>/dev/null || true
	@sleep 0.2

## test: Run native Swift unit test suite
test:
	@./scripts/test.sh

## coverage: Run tests with coverage instrumentation (build/coverage/export.json)
coverage:
	@./scripts/coverage.sh

## dmg: Build styled DMG distribution package
dmg:
	@./scripts/build_dmg.sh

## revoke: Reset permissions and clear macOS caches
revoke:
	@echo "==> Revoking macOS permissions for $(BUNDLE_ID) and resetting caches..."
	@tccutil reset All "$(BUNDLE_ID)" 2>/dev/null || true
	@touch "$(APP_BUNDLE)" 2>/dev/null || true
	@/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$(APP_BUNDLE)" 2>/dev/null || true
	@qlmanage -r 2>/dev/null || true
	@qlmanage -r cache 2>/dev/null || true
	@killall Dock 2>/dev/null || true
	@echo "✅ Revoke and cache reset complete."

## clean: Remove build artifacts and temporary files
clean:
	@echo "==> Cleaning build artifacts..."
	@rm -rf build .build /tmp/RunSwiftTests*
	@echo "✅ Clean complete."

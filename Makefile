.DEFAULT_GOAL := help
.PHONY: help build run kill test coverage crap crap-baseline dmg release revoke clean

APP_NAME  ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$APP_NAME"')
APP_DISPLAY_NAME ?= $(shell bash -c 'source ./scripts/config.sh && echo "$${APP_DISPLAY_NAME:-$$APP_NAME}"')
BUNDLE_ID ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$BUNDLE_ID"')
APP_BUNDLE := build/$(APP_NAME).app
RELEASE_ARCHS ?= $(shell bash -c 'source ./scripts/config.sh && echo "$$RELEASE_ARCHS"')

## help: Display this help message
help:
	@echo "Usage: make [target]   (release: make release <x.y.z>)"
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

## crap: Recompute coverage and fail if any function exceeds the CRAP threshold or regresses vs baseline
crap:
	@./tools/crap/run.sh --recompute

## crap-baseline: Regenerate tools/crap/baseline.{json,html}
crap-baseline:
	@./tools/crap/run.sh --recompute --baseline

## dmg: Build styled DMG distribution package
dmg:
	@./scripts/build_dmg.sh

# Capture positional arguments for release targets (e.g. make release 1.1.0)
ifeq ($(firstword $(MAKECMDGOALS)),release)
  RELEASE_TARGET_VERSION := $(word 2,$(MAKECMDGOALS))
  ifneq ($(RELEASE_TARGET_VERSION),)
    $(eval $(RELEASE_TARGET_VERSION):;@:)
  endif
endif

# Only accept VERSION from the make command line, never from the environment.
RELEASE_VERSION := $(or $(RELEASE_TARGET_VERSION),$(if $(filter command line,$(origin VERSION)),$(VERSION)))

## release: Release a new, higher version (make release <x.y.z>), build DMG, tag & publish
release:
	@if [ -z "$(RELEASE_VERSION)" ]; then \
		echo "Error: A version is required: make release <x.y.z> (current: $$(cat VERSION))" >&2; \
		exit 1; \
	fi
	@./scripts/release.sh "$(RELEASE_VERSION)"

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

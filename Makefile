# Makefile for Amethyst
#
# Convenience wrappers around the xcodebuild / fastlane / swiftlint commands
# used to develop, test, lint, and release Amethyst. Run `make` or `make help`
# to see available targets.
#
# Override any variable on the command line, e.g.:
#   make build CONFIG=Release
#   make test-one TEST=TallLayoutTests/testTall

# Use bash with pipefail so failures in piped xcodebuild commands propagate.
SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

# ---- Configurable variables -------------------------------------------------

WORKSPACE   := Amethyst.xcworkspace
SCHEME      := Amethyst
CONFIG      := Debug
TEST_TARGET := AmethystTests

# Single test selector for `make test-one`, e.g. TEST=TallLayoutTests/testTall
TEST ?=

# Pretty-print xcodebuild output with xcbeautify when available; otherwise
# pass it through unchanged so the build still works without the tool.
BEAUTIFY := $(shell command -v xcbeautify >/dev/null 2>&1 && echo xcbeautify || echo cat)

XCODEBUILD := xcodebuild -workspace $(WORKSPACE) -scheme $(SCHEME)

.DEFAULT_GOAL := help

# ---- Meta -------------------------------------------------------------------

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

.PHONY: bootstrap
bootstrap: ## Install build tools (fastlane, xcbeautify, swiftlint) via Homebrew
	brew bundle

# ---- Build ------------------------------------------------------------------

.PHONY: build
build: ## Compile the app (Debug, no code signing) — fastest dev loop
	$(XCODEBUILD) -configuration $(CONFIG) build CODE_SIGNING_ALLOWED=NO | $(BEAUTIFY)

.PHONY: resolve
resolve: ## Resolve / fetch Swift Package Manager dependencies
	$(XCODEBUILD) -resolvePackageDependencies | $(BEAUTIFY)

.PHONY: clean
clean: ## Clean the xcodebuild build folder and local ./build artifacts
	$(XCODEBUILD) clean | $(BEAUTIFY)
	rm -rf ./build

# ---- Test -------------------------------------------------------------------

.PHONY: test
test: ## Build and run the full unit test suite (matches CI)
	$(XCODEBUILD) clean test | $(BEAUTIFY)

.PHONY: test-one
test-one: ## Run a single test: make test-one TEST=<Class>[/<method>]
	@if [ -z "$(TEST)" ]; then \
		echo "Usage: make test-one TEST=<Class>[/<method>]  (e.g. TallLayoutTests/testTall)"; \
		exit 2; \
	fi
	$(XCODEBUILD) test -only-testing:$(TEST_TARGET)/$(TEST) | $(BEAUTIFY)

# ---- Lint -------------------------------------------------------------------

.PHONY: lint
lint: ## Run SwiftLint
	swiftlint

.PHONY: lint-fix
lint-fix: ## Auto-correct SwiftLint violations where possible
	swiftlint --fix

# ---- Release ----------------------------------------------------------------

.PHONY: release
release: ## Build a signed .app archive via fastlane -> ./build/Amethyst.app
	fastlane mac

# ---- Diagnostics ------------------------------------------------------------

.PHONY: debug-info
debug-info: ## Build then print Amethyst's --debug-info diagnostics
	$(XCODEBUILD) -configuration $(CONFIG) build CODE_SIGNING_ALLOWED=NO | $(BEAUTIFY)
	"$$(find ~/Library/Developer/Xcode/DerivedData -name Amethyst -path '*/Build/Products/$(CONFIG)/Amethyst.app/Contents/MacOS/Amethyst' -print -quit)" --debug-info

.DEFAULT_GOAL := help

VERSION = $(shell cat VERSION)

app_root := $(CURDIR)
pkg_src = $(app_root)/src/twagent
tests_src = $(app_root)/tests

# Ordered deliberately: the gate runs BEFORE build, so a failure costs seconds.
.PHONY: all
all: clean lint ty test build  ## test and build (GitHub Actions publishes, see `release`)

################################################################################
# Testing \
TESTING:  ## ############################################################

.PHONY: test
test: test-unit  ## run tests

.PHONY: test-unit
test-unit:  ## run all tests except "integration" marked
	RUN_ENV=local uv run python -m pytest -m "not (integration or experimentation)" --cov-config=pyproject.toml --cov-report=html --cov-report=term --cov=$(pkg_src) tests

################################################################################
# Code Quality \
QUALITY:  ## ############################################################

.PHONY: format
format:  ## perform ruff formatting
	@uv run pre-commit run ruff-format --all-files

.PHONY: lint
lint:  ## check style with ruff
	uv run ruff check --fix $(pkg_src) $(tests_src)

.PHONY: ty
ty:  ## check type hint annotations
	@uv run ty check $(pkg_src)

.PHONY: pre-commit-install
pre-commit-install:  ## install pre-commit hooks
	uv run pre-commit install

################################################################################
# Building, Deploying \
BUILDING:  ## ############################################################
.PHONY: install
install: uninstall  ## uv install
	uv tool install -e .
	twagent --install-completion bash

.PHONY: uninstall
uninstall:  ## uv uninstall
	-uv tool uninstall twagent


.PHONY: build
build: clean format  ## format and build
	uv build

.PHONY: bump-major
bump-major:  ## open a release PR for the next major version
	@$(MAKE) release-pr PART=major

.PHONY: bump-minor
bump-minor:  ## open a release PR for the next minor version
	@$(MAKE) release-pr PART=minor

.PHONY: bump-patch
bump-patch:  ## open a release PR for the next patch version
	@$(MAKE) release-pr PART=patch

.PHONY: release-pr
# The PR description is the release notes GitHub would generate now, to show what is about to ship.
# --fill alone leaves it empty, because the bump commit has no body.
release-pr:
	@test -n "$(PART)" || { echo "use make bump-major, bump-minor or bump-patch"; exit 1; }
	@git diff --quiet HEAD || { echo "commit or stash your changes first"; exit 1; }
	git switch main && git pull --ff-only
	git switch -c "release/v$$(uv run bump-my-version show --increment $(PART) new_version)"
	uv run bump-my-version bump --commit --no-tag $(PART)
	git push -u origin HEAD
	notes="$$(gh api "repos/{owner}/{repo}/releases/generate-notes" \
		-f tag_name="v$$(cat VERSION)" -f target_commitish=main --jq .body)" && \
	gh pr create --base main --fill --body "$$notes"

.PHONY: release
# Tag the merge commit of the release PR, not HEAD: another PR may have been merged after the
# bump, and its changes belong in the next release.
# Tag only after a green build: the tag publishes, release.yml runs no tests, and PyPI does not
# accept the same file twice.
release:  ## after the merge: tag the release PR's merge commit, GH Actions publishes
	git switch main && git pull --ff-only
	@v="v$$(cat VERSION)"; \
	sha="$$(gh pr view "release/$$v" --json mergeCommit --jq '.mergeCommit.oid // empty')"; \
	test -n "$$sha" || { echo "release/$$v is not merged"; exit 1; }; \
	conclusion="$$(gh run list --workflow build.yml --commit "$$sha" --event push --limit 1 \
		--json conclusion --jq '.[].conclusion')"; \
	test "$$conclusion" = success || { \
		echo "build on $$sha is not green: $${conclusion:-pending}"; exit 1; }; \
	gh release create "$$v" --target "$$sha" --generate-notes

# Disabled: a manual upload skips the green build check in `make release`. Kept as a fallback in
# case Trusted Publishing is not available.
# .PHONY: publish
# publish:  ## (fallback) manual PyPI upload via twine
# 	uvx twine upload --verbose dist/*

.PHONY: pypi-version
pypi-version:  ## show the latest release on PyPI next to the local version
	@json="$$(curl -fsS --max-time 15 https://pypi.org/pypi/twagent/json)" && \
	printf '%s' "$$json" | jq -r '"PyPI:  \(.info.version)  (uploaded \(.urls[0].upload_time_iso_8601))"' && \
	echo "local: $(VERSION)"

################################################################################
# Clean \
CLEAN:  ## ############################################################

.PHONY: clean
clean: clean-build clean-pyc  ## remove all build, test, coverage and Python artifacts

# A virtualenv's bytecode is not ours to delete: removing it only forces a
# needless recompile, and where the venv is read-only (sandboxes, CI caches) the
# rm fails outright and takes `make clean` -- and so `make all` -- down with it.
# clean-build always pruned these; clean-pyc did not, which is the asymmetry that
# broke `make clean`.
venv_prune := \( -path ./env -o -path ./venv -o -path ./.env -o -path ./.venv \) -prune -o

.PHONY: clean-build
clean-build:
	rm -fr build/ dist/ .eggs/
	find . $(venv_prune) -name '*.egg-info' -exec rm -fr {} +
	find . $(venv_prune) -name '*.egg' -exec rm -f {} +

.PHONY: clean-pyc
clean-pyc:
	find . $(venv_prune) -name '*.pyc' -exec rm -f {} +
	find . $(venv_prune) -name '*.pyo' -exec rm -f {} +
	find . $(venv_prune) -name '*~' -exec rm -f {} +
	find . $(venv_prune) -name '__pycache__' -exec rm -fr {} +

################################################################################
# Misc \
MISC:  ## ############################################################

define PRINT_HELP_PYSCRIPT
import re, sys

for line in sys.stdin:
	match = re.match(r'^([a-zA-Z0-9_-]+):.*?## (.*)$$', line)
	if match:
		target, help = match.groups()
		print("\033[36m%-20s\033[0m %s" % (target, help))
endef
export PRINT_HELP_PYSCRIPT

.PHONY: help
help:
	@uv run python -c "$$PRINT_HELP_PYSCRIPT" < $(MAKEFILE_LIST)

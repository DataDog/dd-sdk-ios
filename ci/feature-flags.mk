# Feature Flags make targets, included by the root `Makefile`.
# The Flags team owns this file (see `.github/CODEOWNERS`).

.PHONY: feature-flags-fixtures-pull

# Schemes whose test plans include DatadogFlagsTests need the shared Flags conformance fixtures
FEATURE_FLAGS_FIXTURE_SCHEMES := DatadogFlags UnitTests-%

# Prerequisites of `make test` for the given SCHEME (empty for schemes without Flags tests)
FEATURE_FLAGS_TEST_PREREQUISITES = $(if $(filter $(FEATURE_FLAGS_FIXTURE_SCHEMES),$(SCHEME)),feature-flags-fixtures-pull)

# Fetches shared Flags conformance fixtures at the pinned ffe-system-test-data commit (no-op when up to date)
feature-flags-fixtures-pull:
	@$(ECHO_TITLE) "make feature-flags-fixtures-pull"
	python3 ci/sync-feature-flags-precomputed-fixtures.py

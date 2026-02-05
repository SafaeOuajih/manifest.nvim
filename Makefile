.PHONY: test lint fmt

# The suite builds a fake .repo tree in a temp directory and stubs the repo
# launcher, so it runs offline and touches no real workspace.
test:
	@for spec in tests/*_spec.lua; do \
		echo "--- $$spec"; \
		nvim --clean --headless -l $$spec || exit 1; \
	done

lint:
	selene lua plugin tests

fmt:
	stylua lua plugin tests

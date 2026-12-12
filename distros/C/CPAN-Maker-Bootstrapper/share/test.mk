#-*- mode: makefile; -*-

test-requires: test-requires.raw
test-requires.raw: test-requires.scan
test-requires.scan: $(TESTS)

test-requires.cpanfile: test-requires
	$(NO_ECHO)tmp="$$(mktemp)"; \
	trap 'rm -f "$$tmp"' EXIT; \
	$(CPAN_MAKER) create-cpanfile \
	  --dependency-type requires $< -o "$$tmp"; \
	if [[ ! -e "$@" ]] || ! cmp -s "$$tmp" "$@"; then \
	  mv "$$tmp" "$@"; \
	fi

.PHONY: test-local
test-local::

.PHONY: test
test: $(SOURCE_FILES) test-local | local/.installed ## run unit tests
	PERL5LIB= prove -I lib -I local/lib/perl5 -v t/

check: $(SOURCE_FILES) ## syntax check and create source from .in file

.PHONY: test-release
test-release:: ## project-specific release qualification

SMOKE_TESTS ?=

.PHONY: test-smoke
test-smoke:: ## execute selected tests on demand
	$(NO_ECHO)if [ -n "$(strip $(SMOKE_TESTS))" ]; then \
	  PERL5LIB= prove $(PERLINCLUDE) $(SMOKE_TESTS); \
	fi

AUTHOR_TESTS ?= $(shell test ! -d xt/author || find xt/author -maxdepth 1 -type f -name '*.t' -print)

.PHONY: test-author
test-author:: ## author tests
	$(NO_ECHO)if [[ -n "$(strip $(AUTHOR_TESTS))" ]]; then \
	  PERL5LIB= prove $(PERLINCLUDE) $(AUTHOR_TESTS); \
	fi

ifneq ($(strip $(AUTHOR_TESTS)),)

.PHONY: author-test-requires
author-test-requires: $(AUTHOR_TESTS) ## scan author tests and exclude modules provided by this project
	$(NO_ECHO)tmpdir="$$(mktemp -d)"; \
	trap 'rm -rf "$$tmpdir"' EXIT; \
	printf '%s\n' $(AUTHOR_TESTS) > "$$tmpdir/files"; \
	PERL5LIB=lib:local/lib/perl5:$$PERL5LIB \
	  $(SCANDEPS) $(MIN_PERL_VERSION_FLAG) \
	  --raw \
	  --file-list "$$tmpdir/files" \
	  --no-core --filter \
	  --requires-file "$$tmpdir/requires" > /dev/null; \
	$(BOOTSTRAPPER) provides > "$$tmpdir/provides"; \
	awk 'NR == FNR { provided[$$1] = 1; next } \
	     !($$1 in provided)' \
	    "$$tmpdir/provides" "$$tmpdir/requires" | \
	  sed -e 's/ 0$$/ undef/g' | \
	  sort -u > "$$tmpdir/author-test-requires"; \
	$(BOOTSTRAPPER) deps-filter "$$tmpdir/author-test-requires" > $@

author-test-requires.cpanfile: author-test-requires
	$(NO_ECHO)tmp="$$(mktemp)"; \
	trap 'rm -f "$$tmp"' EXIT; \
	$(CPAN_MAKER) create-cpanfile \
	  --dependency-type requires $< -o "$$tmp"; \
	if [[ ! -e "$@" ]] || ! cmp -s "$$tmp" "$@"; then \
	  mv "$$tmp" "$@"; \
	fi

.PHONY: author-local
author-local: author-test-requires.cpanfile ## install dependencies for selected author tests
	$(NO_ECHO)if [[ -z "$(CPAN_INSTALLER)" ]]; then \
	  mkdir -p local/lib/perl5; \
	else \
	  case "$$(basename $(CPAN_INSTALLER))" in \
	    cpm) \
	      resolvers=(); \
	      for a in $$(cat build-mirrors 2>/dev/null); do \
	        resolvers+=(--resolver 02packages,$$a); \
	      done; \
	      cpm install -L local $(CPM_CONFIG_ARGS) --cpanfile $< "$${resolvers[@]}" --show-build-log-on-failure $(QUIET);; \
	  carton) \
	     mirror=$$(head -1 build-mirrors 2>/dev/null); \
	     env PERL_CARTON_MIRROR="$$mirror" \
	       carton install --cpanfile $< $(QUIET);; \
	  *) echo >&2 "ERROR: unsupported CPAN_INSTALLER: $(CPAN_INSTALLER)"; exit 1 ;; \
	  esac; \
	fi
else

.PHONY: author-local
author-local: ## install dependencies for selected author tests

endif

#-*- mode: makefile; -*-

########################################################################
# test-requires
########################################################################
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

########################################################################
# test/test-local
########################################################################
.PHONY: test-local
test-local::

.PHONY: test
test: $(SOURCE_FILES) test-local | local/.installed ## run unit tests
	PERL5LIB= prove -I lib -I local/lib/perl5 -v t/

check: $(SOURCE_FILES) ## syntax check and create source from .in file

########################################################################
# test-release (user defined)
########################################################################
.PHONY: test-release
test-release:: ## project-specific release qualification

SMOKE_TESTS ?=

########################################################################
# test-smoke (user defined)
########################################################################
.PHONY: test-smoke
test-smoke:: ## execute selected tests on demand
	$(NO_ECHO)if [ -n "$(strip $(SMOKE_TESTS))" ]; then \
	  PERL5LIB= prove $(PERLINCLUDE) $(SMOKE_TESTS); \
	fi

########################################################################
# test-author/author-local
########################################################################

AUTHOR_TESTS ?= $(shell test ! -d xt/author || find xt/author -maxdepth 1 -type f -name '*.t' -print)

.PHONY: test-author
test-author:: $(SOURCE_FILES) ## author tests
	$(NO_ECHO)if [[ -n "$(strip $(AUTHOR_TESTS))" ]]; then \
	  PERL5LIB= prove $(PERLINCLUDE) $(AUTHOR_TESTS); \
	fi

########################################################################
# author-test-requires/author-test-requires.cpanfile
########################################################################
# Dependency discovery is independent of the selected author tests.
AUTHOR_TEST_SOURCES := $(shell test ! -d xt/author || find xt/author -type f \( -name '*.t' -o -name '*.pm' -o -name '*.pl' \) -print | sort)

.PHONY: author-test-requires
author-test-requires: $(AUTHOR_TEST_SOURCES) ## discover dependencies for all author tests
	$(NO_ECHO)if [[ -z "$(strip $(AUTHOR_TEST_SOURCES))" ]]; then \
	  exit 0; \
	fi; \
	tmpdir="$$(mktemp -d)"; \
	trap 'rm -rf "$$tmpdir"' EXIT; \
	printf '%s\n' $(AUTHOR_TEST_SOURCES) > "$$tmpdir/files"; \
	PERL5LIB=lib:local/lib/perl5:$$PERL5LIB \
	  $(SCANDEPS) $(MIN_PERL_VERSION_FLAG) \
	  --raw \
	  --file-list "$$tmpdir/files" \
	  --no-core --filter \
	  --requires-file "$$tmpdir/requires" > /dev/null; \
	$(BOOTSTRAPPER) provides > "$$tmpdir/provides"; \
	if [[ -f "$@" ]]; then \
	  awk '$$1 ~ /^[+-][^[:space:]]+/ { print }' "$@" > "$$tmpdir/directives"; \
	else \
	  : > "$$tmpdir/directives"; \
	fi; \
	awk 'FILENAME == ARGV[1] { provided[$$1] = 1; next } \
	     FILENAME == ARGV[2] { explicit[substr($$1, 2)] = 1; next } \
	     !($$1 in provided) && !($$1 in explicit)' \
	    "$$tmpdir/provides" "$$tmpdir/directives" "$$tmpdir/requires" | \
	  sed -e 's/ 0$$/ undef/g' | \
	  sort -u > "$$tmpdir/automatic"; \
	if [[ -s "$$tmpdir/automatic" ]]; then \
	  $(BOOTSTRAPPER) deps-filter "$$tmpdir/automatic" > "$$tmpdir/filtered"; \
	else \
	  : > "$$tmpdir/filtered"; \
	fi; \
	cat "$$tmpdir/directives" "$$tmpdir/filtered" | sort -u > "$$tmpdir/result"; \
	if [[ ! -e "$@" ]] || ! cmp -s "$$tmpdir/result" "$@"; then \
	  mv "$$tmpdir/result" "$@"; \
	fi

author-test-requires.cpanfile: author-test-requires
	$(NO_ECHO)if [[ ! -f "$<" ]]; then \
	  rm -f "$@"; \
	  exit 0; \
	fi; \
	tmpdir="$$(mktemp -d)"; \
	trap 'rm -rf "$$tmpdir"' EXIT; \
	awk '$$1 ~ /^-/ { excluded[substr($$1, 2)] = 1; next } \
	     NF && $$1 !~ /^#/ { lines[NR] = $$0; names[NR] = $$1; sub(/^[+]/, "", names[NR]) } \
	     END { for (i = 1; i <= NR; i++) if (i in lines && !(names[i] in excluded)) print lines[i] }' \
	    "$<" > "$$tmpdir/requires"; \
	if [[ -s "$$tmpdir/requires" ]]; then \
	  $(CPAN_MAKER) create-cpanfile \
	    --dependency-type requires "$$tmpdir/requires" -o "$$tmpdir/cpanfile"; \
	else \
	  : > "$$tmpdir/cpanfile"; \
	fi; \
	if [[ ! -e "$@" ]] || ! cmp -s "$$tmpdir/cpanfile" "$@"; then \
	  mv "$$tmpdir/cpanfile" "$@"; \
	fi

########################################################################
# author-local
########################################################################
.PHONY: author-local
author-local: author-test-requires.cpanfile ## install dependencies for all author tests
	$(NO_ECHO)if [[ ! -s "$<" ]]; then \
	  exit 0; \
	fi; \
	if [[ -z "$(CPAN_INSTALLER)" ]]; then \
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

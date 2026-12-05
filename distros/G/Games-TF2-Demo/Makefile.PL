use strict;
use warnings;
use Config;
use ExtUtils::CppGuess 0.22;    # cpp_standard_flag
use ExtUtils::MakeMaker 7.12;    # XSMULTI
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path remove_tree);

# The libtfdemo sources this dist builds, in libtfdemo/: include/, the
# .cpp and .hpp files of src/ and src/net/ (libtfnet), LICENSE.txt and the
# license notices of licenses/ (that of tf-demo-parser, which libtfdemo
# ports).
use constant LIBTFDEMO_DIRECTORY => 'libtfdemo';

# In a checkout, the script that fetches the libtfdemo release
# libtfdemo.lock pins into .cache/libtfdemo/<sha256>/. Neither ships in
# the dist tarball.
use constant FETCH_SCRIPT => 'tools/fetch-libtfdemo.sh';
use constant LOCK_FILE    => 'libtfdemo.lock';
use constant CACHE_PREFIX => '.cache/libtfdemo';

# Build the META "provides" map by hand. Module::Metadata does not
# recognise Object::Pad's "class NAME" declarations, so the generated
# map would list those files as package "main"; an explicit map lets
# PAUSE index the dist from META alone.
sub collectProvides {
	my %provides;
	find(
		{
			no_chdir => 1,
			wanted   => sub {
				return unless /\.pm\z/;
				my ( $package, $version ) = readPackageAndVersion($_);
				$provides{$package} = { file => $_, version => $version };
			},
		},
		'lib'
	);
	return \%provides;
}

sub readPackageAndVersion {
	my ($file) = @_;
	open( my $fh, '<', $file ) or die sprintf( "Cannot read %s: %s\n", $file, $! );
	my ( $package, $version );
	while ( my $line = <$fh> ) {
		$package //= $1 if $line =~ /^\s*(?:package|class|role|enum)\s+([\w:]+)/;
		$version //= $1 if $line =~ /^\s*our\s+\$VERSION\s*=\s*'([^']*)'/;
		last if defined $package && defined $version;
	}
	close($fh);
	die sprintf( "No package or class declaration found in %s\n", $file ) unless defined $package;
	die sprintf( "No \$VERSION found in %s\n",                    $file ) unless defined $version;
	return ( $package, $version );
}

# In a checkout, libtfdemo/ is copied afresh from the release that
# libtfdemo.lock pins, fetched by tools/fetch-libtfdemo.sh. A dist
# tarball has no checkout around it and carries libtfdemo/ itself, so an
# install from it needs no network.
sub prepareLibtfdemo {
	if ( -f FETCH_SCRIPT ) {
		copyLibtfdemo( fetchLibtfdemo() );
		return;
	}
	return if -f LIBTFDEMO_DIRECTORY . '/include/tfdemo.h';
	die "No libtfdemo sources: " . LIBTFDEMO_DIRECTORY . "/ is missing and " . FETCH_SCRIPT . " (a checkout) is not there\n";
}

sub fetchLibtfdemo {
	system( 'sh', FETCH_SCRIPT ) == 0 or die "Cannot fetch the libtfdemo sources: " . FETCH_SCRIPT . " failed\n";
	my $source = CACHE_PREFIX . '/' . lockedSha256();
	die "No libtfdemo sources in $source after " . FETCH_SCRIPT . "\n" unless -f "$source/.complete";
	return $source;
}

sub lockedSha256 {
	open( my $fh, '<', LOCK_FILE ) or die sprintf( "Cannot read %s: %s\n", LOCK_FILE, $! );
	my @lines = <$fh>;
	close($fh);
	my ($sha256) = map { /^sha256=([0-9a-f]{64})$/ ? $1 : () } @lines;
	die sprintf( "%s has no sha256\n", LOCK_FILE ) unless defined $sha256;
	return $sha256;
}

sub copyLibtfdemo {
	my ($source) = @_;
	remove_tree(LIBTFDEMO_DIRECTORY);
	my @files = ('LICENSE.txt');
	find(
		{
			no_chdir => 1,
			wanted   => sub { push @files, substr( $_, length($source) + 1 ) if -f $_ },
		},
		"$source/include",
		"$source/licenses"
	);
	push @files, map { substr( $_, length($source) + 1 ) } map { glob("$source/$_") } qw(src/*.cpp src/*.hpp src/net/*.cpp src/net/*.hpp);
	foreach my $file (@files) {
		my $target = LIBTFDEMO_DIRECTORY . "/$file";
		make_path( dirname($target) );
		copy( "$source/$file", $target ) or die sprintf( "Cannot copy %s/%s to %s: %s\n", $source, $file, $target, $! );
	}
	return;
}

prepareLibtfdemo();

my $cpp = ExtUtils::CppGuess->new;
my @libtfdemoSources = sort glob( LIBTFDEMO_DIRECTORY . '/src/*.cpp' ), glob( LIBTFDEMO_DIRECTORY . '/src/net/*.cpp' );
die "No .cpp files in " . LIBTFDEMO_DIRECTORY . "/src/net\n" unless grep { m{/src/net/} } @libtfdemoSources;
my @libtfdemoObjects = map      { s/\.cpp\z/\$(OBJ_EXT)/r } @libtfdemoSources;
my @libtfdemoHeaders = sort map { glob( LIBTFDEMO_DIRECTORY . "/$_" ) } qw(src/*.hpp src/net/*.hpp include/*.h include/tfdemo/*.hpp include/tfnet/*.hpp);

# The flags libtfdemo's CMakeLists.txt builds its C API with: the C API's
# exports (TFDEMO_BUILDING_C_API: dllexport on Windows, where the XS links
# it statically too), the C++ internals hidden, and SSE2 float math on
# 32-bit x86, where the x87 unit gives other bits than the engine.
my $isGccLike = $cpp->is_gcc || $cpp->is_clang;
my $isX86     = $Config{archname} =~ /\b(?:i[3-6]86|x86|amd64|x86_64|MSWin32-x86)\b/i;
my @cppFlags  = ( $cpp->cpp_standard_flag('C++17'), '-DTFDEMO_BUILDING_C_API', '-I' . LIBTFDEMO_DIRECTORY . '/include' );
push @cppFlags, '-fvisibility=hidden', '-fvisibility-inlines-hidden' if $isGccLike;
push @cppFlags, '-msse2',              '-mfpmath=sse' if $isGccLike && $Config{ptrsize} == 4 && $isX86;
my $cppOutputFlag = $cpp->is_msvc ? '-Fo' : '-o ';

WriteMakefile(
	DISTNAME           => 'Games-TF2-Demo',
	NAME               => 'Games::TF2::Demo',
	AUTHOR             => 'davenonymous <perl@davenonymous.com>',
	VERSION_FROM       => 'lib/Games/TF2/Demo.pm',
	ABSTRACT_FROM      => 'lib/Games/TF2/Demo.pm',
	LICENSE            => 'perl_5',
	MIN_PERL_VERSION   => '5.026',
	CONFIGURE_REQUIRES => {
		'ExtUtils::CppGuess'  => '0.22',
		'ExtUtils::MakeMaker' => '7.12',
	},

	# libtfdemo is compiled in: its src/*.cpp as C++17 objects, linked
	# statically with lib/Games/TF2/Demo.xs (C, over the C API of
	# libtfdemo/include/tfdemo.h). XSMULTI builds the .xs where it lives
	# and names the .so after it (auto/Games/TF2/Demo/Demo.so).
	XSMULTI => 1,
	XSBUILD => {
		xs => {
			'lib/Games/TF2/Demo' => {
				OBJECT => join( ' ', 'lib/Games/TF2/Demo$(OBJ_EXT)', @libtfdemoObjects ),
				INC    => '-I' . LIBTFDEMO_DIRECTORY . '/include',
				DEFINE => '-DTFDEMO_BUILDING_C_API',
			},
		},
	},
	H           => \@libtfdemoHeaders,
	dynamic_lib => { OTHERLDFLAGS => $cpp->linker_flags },

	# libtfnet's sockets: Winsock on Windows.
	( $^O eq 'MSWin32' ? ( LIBS => ['-lws2_32'] ) : () ),
	TEST_REQUIRES => {
		'Test2::V0' => '0',
	},
	PREREQ_PM => {
		'Encode'               => '0',
		'Exception::Class'     => '0',
		'Feature::Compat::Try' => '0',
		'IO::Select'           => '0',
		'IO::Socket::IP'       => '0',
		'Math::BigInt'         => '0',
		'Object::Pad'          => '0.800',
		'Readonly'             => '0',
		'Scalar::Util'         => '0',
		'Socket'               => '0',
		'Time::HiRes'          => '0',
		'XSLoader'             => '0',
	},
	META_MERGE => {
		'meta-spec' => { version => 2 },
		resources   => {
			homepage   => 'https://github.com/davenonymous/perl-tfdemo',
			bugtracker => { web => 'https://github.com/davenonymous/perl-tfdemo/issues' },
			repository => {
				type => 'git',
				url  => 'https://github.com/davenonymous/perl-tfdemo.git',
				web  => 'https://github.com/davenonymous/perl-tfdemo',
			},
		},
		dynamic_config => 0,
		provides       => collectProvides(),

		# The maintainer tools in tools/ (make readme, tools/tidy),
		# perlcritic and cpan-upload (make release).
		prereqs => {
			develop => {
				requires => { 'CPAN::Uploader' => '0', 'Perl::Critic' => '0', 'Perl::Tidy' => '20250214', 'Pod::Markdown' => '0' },
			},
		},
		no_index => { directory => [qw(libtfdemo tools t)] },
	},
	test  => { TESTS => 't/*.t' },
	clean => { FILES => 'Games-TF2-Demo-* lib/Games/TF2/Demo.c lib/Games/TF2/Demo$(OBJ_EXT) lib/Games/TF2/Demo.bs ' . join( ' ', @libtfdemoObjects ) },
);

# MakeMaker only knows how to compile C next to the XS; the libtfdemo
# sources are C++ in libtfdemo/src/, so each gets an explicit rule with
# the C++ compiler ExtUtils::CppGuess found.
sub MY::postamble {
	my $compile = join( ' ', $cpp->compiler_command, '$(OPTIMIZE)', '$(CCCDLFLAGS)', @cppFlags, '-c' );
	my $headers = join( ' ', @libtfdemoHeaders );
	my $rules   = '';
	foreach my $source (@libtfdemoSources) {
		my $object = $source =~ s/\.cpp\z/\$(OBJ_EXT)/r;
		$rules .= "$object : $source $headers\n\t$compile $cppOutputFlag\$@ $source\n\n";
	}
	return <<"MAKE_FRAG" . <<'MAKE_FRAG';

# --- libtfdemo objects -------------------------------------------------

$rules
lib/Games/TF2/Demo\$(OBJ_EXT) : $headers
MAKE_FRAG

# --- docs/api.md, docs/server-api.md and docs/rcon-api.md ------------
# Usage: make readme
#
# docs/api.md is the pod of lib/Games/TF2/Demo.pm, docs/server-api.md
# that of lib/Games/TF2/Server.pm, docs/rcon-api.md that of
# lib/Games/TF2/Server/Rcon.pm, converted with tools/pod2markdown
# (Pod::Markdown). Regenerate them after any change of that pod; never
# edit them by hand.

.PHONY: readme

readme :
	@$(PERLRUN) -MPod::Markdown -e1 2>/dev/null || { \
	    echo "ERROR: Pod::Markdown is not installed; cpanm Pod::Markdown"; \
	    exit 1; \
	}
	$(PERLRUN) tools/pod2markdown

# --- Lint targets ------------------------------------------------------
# Usage: make tidy-check   (fails when tools/tidy would change a file)
#        make critic       (perlcritic with .perlcriticrc)

.PHONY: tidy-check critic

tidy-check :
	$(PERLRUN) tools/tidy --check $$(git ls-files '*.pm' '*.pl' '*.t' Makefile.PL tools/pod2markdown tools/tidy)

critic :
	perlcritic lib t tools Makefile.PL

# --- Release target ----------------------------------------------------
# Usage: make release
#
# Tests the dist via `make disttest`, builds the tarball via
# `make dist` (disttest alone only creates the unpacked directory),
# then uploads it to CPAN with cpan-upload (from CPAN::Uploader).
# Refuses to run if the git working tree is dirty, if any module's
# $VERSION differs from the one in lib/Games/TF2/Demo.pm, if the code
# is not tidy (tidy-check) or perlcritic objects (critic), if a tag for
# the current $(VERSION) already exists, or if the GitHub CI run of
# HEAD has not passed (ci-check, which needs gh). See RELEASING.md.
#
# disttest and dist run as separate sub-makes on purpose: as
# prerequisites of one target they would share a single distdir
# build, and the tarball would pack the blib/ that disttest left
# behind. PAUSE refuses to index such a tarball.

.PHONY: release release-check ci-check version-check

version-check :
	@perl -ne 'if (/^\s*our \$$VERSION\s*=\s*\x27([^\x27]*)\x27/ && $$1 ne "$(VERSION)") { print "ERROR: $$ARGV has \$$VERSION $$1, expected $(VERSION)\n"; $$failed = 1 } END { exit($$failed ? 1 : 0) }' $$(find lib -name '*.pm')

ci-check :
	@command -v gh >/dev/null 2>&1 || { \
	    echo "ERROR: gh not found in PATH; it reads the CI result of the release commit."; \
	    exit 1; \
	}
	@commit=$$(git rev-parse HEAD) || exit 1; \
	run=$$(gh run list --workflow ci.yml --commit "$$commit" --limit 1 --json status,conclusion --jq '.[] | "\(.status) \(.conclusion)"') || exit 1; \
	case "$$run" in \
	    "completed success") ;; \
	    "") echo "ERROR: no CI run for $$commit; push it and wait for CI first."; exit 1 ;; \
	    "completed "*) echo "ERROR: the CI run for $$commit did not pass ($${run#completed }); see gh run list --commit $$commit."; exit 1 ;; \
	    *) echo "ERROR: the CI run for $$commit has not finished; wait with gh run watch."; exit 1 ;; \
	esac

release-check : version-check tidy-check critic ci-check
	@git diff-index --quiet HEAD -- || { \
	    echo "ERROR: git working tree is dirty; commit or stash first."; \
	    exit 1; \
	}
	@if git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null; then \
	    echo "ERROR: tag v$(VERSION) already exists; bump \$$VERSION in lib/Games/TF2/Demo.pm and the other modules."; \
	    exit 1; \
	fi
	@command -v cpan-upload >/dev/null 2>&1 || { \
	    echo "ERROR: cpan-upload not found in PATH; cpanm CPAN::Uploader"; \
	    exit 1; \
	}
	@test -r $(HOME)/.pause || { \
	    echo "ERROR: ~/.pause not found; see RELEASING.md for the format."; \
	    exit 1; \
	}

release :: release-check
	$(MAKE) disttest
	$(MAKE) dist
	@test -f $(DISTVNAME).tar.gz || { \
	    echo "ERROR: $(DISTVNAME).tar.gz was not built; refusing to upload."; \
	    exit 1; \
	}
	@if tar tzf $(DISTVNAME).tar.gz | grep -qE '/(blib/|Makefile$$|MYMETA\.|pm_to_blib|lib/Games/TF2/Demo\.c$$|[^/]*\.(o|obj|so|bs)$$)'; then \
	    echo "ERROR: $(DISTVNAME).tar.gz contains build artefacts; refusing to upload."; \
	    exit 1; \
	fi
	@if ! tar tzf $(DISTVNAME).tar.gz | grep -q '/libtfdemo/include/tfdemo\.h$$'; then \
	    echo "ERROR: $(DISTVNAME).tar.gz does not carry the libtfdemo sources; refusing to upload."; \
	    exit 1; \
	fi
	cpan-upload $(DISTVNAME).tar.gz
	@echo
	@echo "Uploaded $(DISTVNAME).tar.gz to PAUSE."
	@echo "Next:"
	@echo "  git tag -a v$(VERSION) -m 'Release v$(VERSION)'"
	@echo "  git push --follow-tags"
MAKE_FRAG
}

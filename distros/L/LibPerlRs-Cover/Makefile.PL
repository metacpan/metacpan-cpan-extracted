use strict;
use warnings;
use ExtUtils::MakeMaker 6.64;    # TEST_REQUIRES
use Config;
use File::Spec;

# ---- What the build needs outside CPAN ----
# Each failed check prints why and exits 0 without writing a Makefile,
# which CPAN Testers report as NA instead of FAIL.
# LIBPERLRS_COVER_FORCE=1 skips the checks that are only heuristics
# (operating system, shared libperl, libclang lookup).
my $force = $ENV{LIBPERLRS_COVER_FORCE};

sub na {
    warn "OS unsupported: ", @_, "\n";
    exit 0;
}

# Only Linux is tested. perl expects loadable modules in a format that
# rustc's cdylib is not on every platform (e.g. .bundle on macOS).
unless ($^O eq 'linux' or $force) {
    na("only Linux is supported for now (this is $^O).\n",
       "Set LIBPERLRS_COVER_FORCE=1 to try anyway.");
}

my $cargo = $ENV{CARGO} || 'cargo';
my $cargo_ver = `$cargo --version 2>&1`;
unless (defined $cargo_ver && $? == 0) {
    na("the Rust toolchain (cargo) is required to build this module.\n",
       "Install it from https://rustup.rs/ and re-run `perl Makefile.PL`.");
}
print "Using $cargo_ver";

# The highest rust-version among the packages that Cargo.lock pins for
# the build (icu_*, by way of libperl-macrogen). The crate itself needs
# 1.85 (edition 2024).
my @cargo_min = (1, 88);
if (my ($maj, $min) = $cargo_ver =~ /^cargo (\d+)\.(\d+)/) {
    if ($maj < $cargo_min[0] or $maj == $cargo_min[0] && $min < $cargo_min[1]) {
        na("cargo >= $cargo_min[0].$cargo_min[1] is required (found $maj.$min).\n",
           "Update the Rust toolchain (https://rustup.rs/) and re-run `perl Makefile.PL`.");
    }
}

my $perl_h = File::Spec->catfile($Config{archlibexp}, 'CORE', 'perl.h');
unless (-e $perl_h) {
    na("$perl_h not found.\n",
       "Install your vendor's perl development package (e.g. `dnf install perl-devel`).");
}

# libperl-rs links the module against libperl. A static libperl.a is
# not position independent unless perl was built that way, and then the
# link fails ("recompile with -fPIC").
unless ($force or ($Config{useshrplib} // '') eq 'true') {
    na("this perl has no shared libperl (perl -V:useshrplib is not 'true').\n",
       "Use a perl built with -Duseshrplib, as the perls of Linux distributions are,\n",
       "or set LIBPERLRS_COVER_FORCE=1 to try anyway.");
}

# bindgen (used by libperl-sys at build time) loads libclang
unless ($force or have_libclang()) {
    na("libclang (required by bindgen) was not found.\n",
       "Install it (e.g. `dnf install clang-devel` / `apt install libclang-dev`),\n",
       "or set LIBCLANG_PATH to the directory that holds libclang.so.");
}

# Best effort, along the lines of bindgen's own lookup (clang-sys):
# LIBCLANG_PATH, llvm-config, the dynamic linker cache, well-known dirs.
sub have_libclang {
    return 1 if $ENV{LIBCLANG_PATH};
    my @dirs;
    my $llvm_config = $ENV{LLVM_CONFIG_PATH} || 'llvm-config';
    my $libdir = `$llvm_config --libdir 2>/dev/null`;
    if (defined $libdir and $? == 0) {
        chomp $libdir;
        push @dirs, $libdir;
    }
    for my $ldconfig ('ldconfig', '/sbin/ldconfig', '/usr/sbin/ldconfig') {
        my $cache = `$ldconfig -p 2>/dev/null`;
        next unless defined $cache and $? == 0;
        return 1 if $cache =~ /\blibclang(?:-[\d.]+)?\.so/;
        last;
    }
    push @dirs, split(/:/, $ENV{LD_LIBRARY_PATH} // ''),
        qw(/usr/lib /usr/lib64 /usr/local/lib /usr/local/lib64),
        glob('/usr/lib/llvm*/lib /usr/lib64/llvm*/lib /usr/local/llvm*/lib /usr/lib/*-linux-gnu*');
    for my $dir (grep { length } @dirs) {
        return 1 if grep { -e } glob("$dir/libclang.so* $dir/libclang-*.so*");
    }
    return 0;
}

WriteMakefile(
    NAME             => 'LibPerlRs::Cover',
    VERSION_FROM     => 'lib/LibPerlRs/Cover.pm',
    ABSTRACT         => 'Fast code coverage that writes a Devel::Cover database',
    AUTHOR           => 'Kobayasi, Hiroaki (hkoba)',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.032',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
    # builder/cargo-build.pl reads the output of cargo with JSON::PP.
    BUILD_REQUIRES     => { 'JSON::PP' => 0 },
    TEST_REQUIRES      => {
        'File::Temp' => 0,
        'JSON::PP'   => 0,
        'Test::More' => '0.88',
    },
    # Collecting loads only B, B::Deparse and XSLoader. Devel::Cover is
    # here for its cover command, which is what reads the database.
    PREREQ_PM          => {
        'B'            => 0,
        'B::Deparse'   => 0,
        'Devel::Cover' => '1.52',
        'XSLoader'     => 0,
    },
    clean              => { FILES => 'LibPerlRs-Cover-*.tar.gz' },
    realclean          => { FILES => 'target' },
    META_MERGE         => {
        'meta-spec'    => { version => 2 },
        # Makefile.PL looks at the machine before it writes a Makefile
        dynamic_config => 1,
        prereqs     => {
            runtime => {
                # pod coverage
                recommends => { 'Pod::Coverage' => '0.06' },
                # the Sereal database format
                suggests   => {
                    'Sereal::Decoder' => 0,
                    'Sereal::Encoder' => 0,
                },
            },
        },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/hkoba/perl-LibPerlRs-Cover.git',
                web  => 'https://github.com/hkoba/perl-LibPerlRs-Cover',
            },
            bugtracker => {
                web => 'https://github.com/hkoba/perl-LibPerlRs-Cover/issues',
            },
        },
        x_external_build_requirements => {
            cargo    => 'Rust toolchain (cargo >= 1.88)',
            libclang => 'for bindgen, which libperl-sys runs at build time',
            libperl  => 'a shared libperl (useshrplib)',
            network  => 'crates.io access at build time',
        },
    },
);

# MY:: overrides. SUPER:: is resolved relative to the package at compile
# time, so these are defined inside a package MY block.
package MY;

# Same recipe as libperl-rs/xs-demo-cpan: cargo builds the shared
# object, builder/cargo-build.pl puts it under blib/arch/auto/.
# The rule is FORCEd: whether the object is fresh is for cargo to say.
sub postamble {
    return sprintf <<'MAKE', $cargo;
CARGO   = %s
RUST_XS = $(INST_ARCHAUTODIR)/$(BASEEXT).$(DLEXT)
# Build what Cargo.lock says. To update dependencies: make CARGO_BUILD_FLAGS=
CARGO_BUILD_FLAGS = --locked

pure_all :: $(RUST_XS)

$(RUST_XS) : $(INST_ARCHAUTODIR)$(DFSEP).exists FORCE
	CARGO=$(CARGO) $(FULLPERLRUN) builder/cargo-build.pl $(RUST_XS) $(CARGO_BUILD_FLAGS)

# What "make install" needs in place of "all" (see MY::install): blib
# as "make" leaves it.
blib_ready ::
	$(NOECHO) sh -c 'test -f $(RUST_XS) && test -f pm_to_blib || \
	  { echo "*** Nothing built to install. Run \"make\" (and \"make test\") first." >&2; exit 1; }'

.PHONY: blib_ready
MAKE
}

# "make install" must not build. EUMM makes the install targets depend
# on "all", and "all" always runs cargo here. Under "sudo make install"
# that is cargo as root: another CARGO_HOME, so a build from nothing,
# and files owned by root left under target/. So the install targets
# depend on blib_ready instead, which only checks that "make" was run.
sub install {
    my $self = shift;
    my $section = $self->SUPER::install(@_);
    my $pure = $section =~ s/^(pure_(?:perl|site|vendor)_install ::) all\b/$1 blib_ready/mg;
    my $doc  = $section =~ s/^(doc_(?:perl|site|vendor)_install ::) all\b/$1/mg;
    unless ($pure == 3 and $doc == 3) {
        warn "Makefile.PL: the install targets of this ExtUtils::MakeMaker ",
            "($ExtUtils::MakeMaker::VERSION) are not as expected;\n",
            "\"make install\" may run cargo again. Run it as the user who ran \"make\".\n";
    }
    return $section;
}

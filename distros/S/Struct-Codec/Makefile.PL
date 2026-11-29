use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;
use File::Find ();

# Codec.xs is at the top, not an XSMULTI build under lib/: Strawberry's MinGW
# rule looks for the .def file in the top directory.

# ABI provider: ExtUtils::Depends installs sc_abi.h for consumers. No set_inc:
# our build-tree paths mean nothing in a consumer's build, and EU::Depends
# already points them at the installed header.
my $pkg = ExtUtils::Depends->new('Struct::Codec');
$pkg->install('include/sc_abi.h');
mkdir 'Install' unless -d 'Install';
$pkg->save_config('Install/Files.pm');

my %dep = $pkg->get_makefile_vars;
# its empty LIBS/LDFROM would clobber MakeMaker's; INC is set below
delete @dep{qw(LIBS LDFROM INC)};

# its PM map replaces MakeMaker's, so lib/ is re-added by hand
File::Find::find(sub {
    return unless -f && /\.pm\z/;
    (my $rel = $File::Find::name) =~ s{^lib/}{};
    $dep{PM}{$File::Find::name} = "\$(INST_LIB)/$rel";
}, 'lib');

# MakeMaker does not see the INCLUDEd xs/ files or the headers as
# dependencies. Globbed now: re-run Makefile.PL after adding one.
my $xs_deps = join ' ', glob('xs/*.xs');
my $h_deps  = join ' ', 'include/sc_abi.h', glob('include/sc/*.h');

my %WriteMakefileArgs = (
    NAME             => 'Struct::Codec',
    AUTHOR           => ['LNATION <email@lnation.org>'],
    VERSION_FROM     => 'lib/Struct/Codec.pm',
    ABSTRACT_FROM    => 'lib/Struct/Codec.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::Depends'   => '0.404',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88',
    },
    PREREQ_PM => {},
    XS     => { 'Codec.xs' => 'Codec.c' },
    OBJECT => 'Codec$(OBJ_EXT)',
    INC    => '-I. -Iinclude',
    depend => {
        'Codec.c'         => $xs_deps,
        'Codec$(OBJ_EXT)' => $h_deps,
    },
    # optional: each dist's tests use the other's when it is there
    META_MERGE => {
        'meta-spec' => { version => 2 },
        prereqs => { test => { suggests => { 'HAMT' => '0.05' } } },
    },
    macro => { TARFLAGS => "--format=ustar -c -v -f" },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => 'Struct-Codec-* Install/Files.pm' },
    %dep,
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless (eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 }) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}

unless (eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 }) {
    my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$build_requires} = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
    unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
    unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
    unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);

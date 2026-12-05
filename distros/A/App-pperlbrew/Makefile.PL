use strict;
use warnings;
use ExtUtils::MakeMaker 6.66;
use ExtUtils::Manifest qw(maniread);

# Some CPAN clients ignore runtime conflicts. Check the installing Perl's
# library paths without loading code from the conflicting distribution.
# Maintainers can still build a tarball using a packaging-only Makefile.
my $dist_only = @ARGV && $ARGV[0] eq '--dist-only';
if ($dist_only) {
    shift @ARGV;
}
else {
    for my $dir (grep { !ref } @INC) {
        my $file = "$dir/App/perlbrew.pm";
        die "App-pperlbrew conflicts with App::perlbrew ($file). Remove App-perlbrew from this Perl or choose a separate Perl for the CPAN installation.\n"
            if -f $file;
    }
}

# Install the shared data files beside the modules, also the layout used
# by the private Linux runtime. Only our own lib/ is installed.
my %modules;
for my $path (keys %{maniread()}) {
    next unless $path =~ m{^lib/(.+)$};
    $modules{$path} = '$(INST_LIB)/' . $1;
}

WriteMakefile(
    ($dist_only ? (SKIP => ['install']) : ()),
    NAME             => 'App::pperlbrew',
    VERSION_FROM     => 'lib/App/pperlbrew.pm',
    ABSTRACT_FROM    => 'lib/App/pperlbrew.pm',
    AUTHOR           => 'PetaMem s.r.o. <info@petamem.com>',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.010001',
    EXE_FILES        => ['bin/pperlbrew'],
    PM               => \%modules,
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.66', 'ExtUtils::Manifest' => 0 },
    PREREQ_PM => {
        'CPAN::Perl::Releases' => '5.20261119', 'local::lib' => '2.000014',
        'Pod::Text' => 0,
    },
    TEST_REQUIRES => {
        'Capture::Tiny' => '0.50', 'File::Temp' => '0.2312', 'Digest::SHA' => 0,
        'Test2::V0' => '0.000163', 'Test2::Plugin::IOEvents' => '0.001001',
        'Test2::Plugin::NoWarnings' => '0.10', 'Test2::Tools::Spec' => 0,
    },
    test => { TESTS => 't/*.t t/compat/*.t' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources => { bugtracker => { mailto => 'info@petamem.com' } },
        prereqs => {
            runtime => {
                conflicts  => { 'App::perlbrew' => '0' },
                recommends => { 'Devel::PatchPerl' => '2.14' },
            },
        },
        no_index => { directory => ['bin'] },
    },
);

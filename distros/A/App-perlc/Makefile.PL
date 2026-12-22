use strict;
use warnings;

use 5.010;

use ExtUtils::MakeMaker;

my $repository = 'https://github.com/tmhall/perlc';

# meta-spec 2 gives the repository its web page and type, but MakeMaker
# before 6.68 (Perl 5.18's 6.66 and older) drops every prerequisite from
# MYMETA given meta-spec 2, so it gets meta-spec 1.4
my %resources_for_meta_spec = (
    2 => {
        repository => {
            type => 'git',
            url  => "$repository.git",
            web  => $repository,
        },
        bugtracker => { web => "$repository/issues" },
    },
    1.4 => {
        repository => "$repository.git",
        bugtracker => "$repository/issues",
    },
);
my $meta_spec = eval { ExtUtils::MakeMaker->VERSION('6.68') } ? 2 : 1.4;

WriteMakefile(
    NAME             => 'App::perlc',
    VERSION_FROM     => 'lib/App/perlc.pm',
    ABSTRACT_FROM    => 'lib/App/perlc.pm',
    AUTHOR           => 'Miller Hall <tmhall@cpan.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.010',
    EXE_FILES        => ['bin/perlc'],

    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64', },
    # Minimum versions: the oldest that pass the tests on Perl 5.10, 5.12 and
    # 5.14 (#407, #506, #510)
    PREREQ_PM => {
        'Data::Dump'           => 0,
        'Getopt::Long'         => '2.39',
        'JSON::PP'             => 0,
        'List::Util'           => '1.33',
        'Moose'                => '2.0600',
        'MooseX::Singleton'    => '0.23',
        'namespace::autoclean' => 0,
        'Path::Tiny'           => '0.125',
        'Pod::Usage'           => 0,
        # The oldest that writes the .perlcrc as CPAN::Meta::YAML did; 1.48 and
        # older write Legacy:: unquoted, which reads back as a hash key
        'YAML::Tiny'           => '1.57',
    },
    TEST_REQUIRES => {
        'Capture::Tiny'       => '0.12',
        'Test2::V0'           => '0.000072',
        'Test::TempDir::Tiny' => 0,
        'Test::Tester'        => '0.108',
    },

    # The tests are grouped into unit, component and e2e directories, after the
    # report of the environment they run in
    test => { TESTS => 't/*.t t/*/*.t' },

    META_MERGE => {
        'meta-spec'    => { version => $meta_spec },
        dynamic_config => 0,
        resources      => $resources_for_meta_spec{$meta_spec},
        no_index       => { directory => ['t/lib'] },
    },
);

# The lib/.perlcrc configures perlc for this repository, but installed it would
# mark the directory of the installed modules as a repository, so it is left
# out of the files installed from lib
package MY;

sub libscan {
    my ( $self, $path ) = @_;

    # Install path, made by the platform's catfile, so blib\lib\.perlcrc on Windows
    my $file = ( $self->splitpath($path) )[2];

    return '' if $file eq '.perlcrc';

    return $self->SUPER::libscan($path);
}

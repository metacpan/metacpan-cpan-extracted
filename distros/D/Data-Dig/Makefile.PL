use strict;
use warnings;

use ExtUtils::MakeMaker;

my $repository = 'https://github.com/tmhall/perl-Data-Dig';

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
    NAME             => 'Data::Dig',
    VERSION_FROM     => 'lib/Data/Dig.pm',
    ABSTRACT_FROM    => 'lib/Data/Dig.pm',
    AUTHOR           => 'Miller Hall <tmhall@cpan.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.008001',

    PREREQ_PM => {
        'Exporter::Tiny' => '1.000000',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.96',    # subtest
    },

    META_MERGE => {
        'meta-spec'    => { version => $meta_spec },
        dynamic_config => 0,
        resources      => $resources_for_meta_spec{$meta_spec},
        no_index       => { directory => [qw(t xt)] },
    },
);

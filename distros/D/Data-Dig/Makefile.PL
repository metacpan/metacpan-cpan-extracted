use strict;
use warnings;

use ExtUtils::MakeMaker;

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

    # meta-spec 1.4, not 2: older MakeMaker (Perl 5.18's 6.66 and before)
    # drops every prerequisite from MYMETA given meta-spec 2
    META_MERGE => {
        resources => {
            repository => 'https://github.com/tmhall/perl-Data-Dig.git',
            bugtracker => 'https://github.com/tmhall/perl-Data-Dig/issues',
        },
        no_index => { directory => [qw(t xt)] },
    },
);

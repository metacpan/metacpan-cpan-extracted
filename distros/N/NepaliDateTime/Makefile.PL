use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'NepaliDateTime',
    AUTHOR           => 'Dr Suman Khanal <suman81765@gmail.com>',
    VERSION_FROM     => 'lib/NepaliDateTime.pm',
    ABSTRACT_FROM    => 'lib/NepaliDateTime.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.30.0',

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',   # needed for TEST_REQUIRES support
    },

    PREREQ_PM => {
        'Carp'         => 0,
        'POSIX'        => 0,
        'Scalar::Util' => 0,   # core since Perl 5.7.3; numeric validation
        'Time::HiRes'  => 0,   # core since Perl 5.8; now()/utcnow() microseconds
    },

    TEST_REQUIRES => {
        'Pod::Checker' => 0,          # core; POD syntax and link checks
        'Test2::V1'    => '1.302218',
    },

    META_MERGE => {
        'meta-spec'      => { version => 2 },
        dynamic_config   => 0,
        x_static_install => 1,
        resources => {
            repository => {
                type => 'git',
                url  => 'https://github.com/sumanstats/NepaliDateTime.git',
                web  => 'https://github.com/sumanstats/NepaliDateTime',
            },
            bugtracker => {
                web => 'https://github.com/sumanstats/NepaliDateTime/issues',
            },
        },
    },

    test => { TESTS => 't/*.t' },
);

sub MY::postamble {
    return <<'MAKE_FRAG';
readme:
	$(PERL) tools/gen_readme.pl
MAKE_FRAG
}

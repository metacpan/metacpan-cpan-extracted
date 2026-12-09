use strict;
use warnings;
use ExtUtils::MakeMaker;

my $VERSION = MM->parse_version('lib/Uniform/HTMX/PSGI.pm');

WriteMakefile(
    NAME             => 'Uniform::HTMX::PSGI',
    AUTHOR           => 'Joshua S. Day <haxmeister@hotmail.com>',
    VERSION_FROM     => 'lib/Uniform/HTMX/PSGI.pm',
    ABSTRACT_FROM    => 'lib/Uniform/HTMX/PSGI.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.010000',

    PREREQ_PM => {
        'Uniform::HTMX' => '0.18',
    },

    TEST_REQUIRES => {
        'Test::More'      => '0.88',
        'Test::Exception' => '0',
        'Test::Deep'      => '0',
    },
    # Meta documentation structural links for repository discovery
    META_MERGE => {
        'meta-spec' => { version => 2 },
        provides => {
            'Uniform::HTMX::PSGI' => {
                file    => 'lib/Uniform/HTMX/PSGI.pm',
                version => $VERSION,
            },
        },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/haxmeister/perl-Uniform-HTMX-PSGI',
                web  => 'https://github.com/haxmeister/perl-Uniform-HTMX-PSGI',
            },
            bugtracker => {
		web => 'https://github.com/haxmeister/perl-Uniform-HTMX-PSGI/issues',
            },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => 'Uniform-HTMX-PSGI-*' },
);

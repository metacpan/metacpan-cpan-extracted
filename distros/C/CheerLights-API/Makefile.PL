use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'CheerLights::API',
    VERSION_FROM     => 'lib/CheerLights/API.pm',
    ABSTRACT_FROM    => 'lib/CheerLights/API.pm',
    AUTHOR           => 'Hans Scharler <nothans@cpan.org>',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.010',
    PREREQ_PM        => {
        'LWP::UserAgent'       => 0,
        'LWP::Protocol::https' => 0,    # the CheerLights feed is HTTPS
        'JSON'                 => 0,
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage   => 'https://cheerlights.com',
            repository => {
                type => 'git',
                url  => 'https://github.com/cheerlights/cheerlights-perl-module.git',
                web  => 'https://github.com/cheerlights/cheerlights-perl-module',
            },
            bugtracker => { web => 'https://github.com/cheerlights/cheerlights-perl-module/issues' },
        },
    },
);

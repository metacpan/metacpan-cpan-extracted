use 5.022;
use strict;
use warnings;
use ExtUtils::MakeMaker;

my %WriteMakefileArgs = (
    NAME             => 'HTTP::Request::Multi',
    AUTHOR           => q{Simon Wistow <simon@thegestalt.org>},
    VERSION_FROM     => 'lib/HTTP/Request/Multi.pm',
    ABSTRACT_FROM    => 'lib/HTTP/Request/Multi.pm',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.022',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
    },
    TEST_REQUIRES => {
        'Test::More' => '0.88', # done_testing
        'File::Temp' => '0',
    },
    PREREQ_PM => {
        'Carp'           => '0',
        'HTTP::Request'  => '0',
        'HTTP::Response' => '0',
        'MIME::Entity'   => '0',
        'MIME::Parser'   => '0',
        'URI'            => '0',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/simonwistow/http-request-multi.git',
                web  => 'https://github.com/simonwistow/http-request-multi',
            },
            bugtracker => {
                web => 'https://github.com/simonwistow/http-request-multi/issues',
            },
        },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    clean => { FILES => 'HTTP-Request-Multi-*' },
);

WriteMakefile(%WriteMakefileArgs);

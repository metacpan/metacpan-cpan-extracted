use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'WebService::IGamingTools',
    AUTHOR           => 'iGaming Tools <hello@i-gaming.tools>',
    VERSION_FROM     => 'lib/WebService/IGamingTools.pm',
    ABSTRACT_FROM    => 'lib/WebService/IGamingTools.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',
    },
    PREREQ_PM => {
        'Carp'            => 0,
        'HTTP::Tiny'      => '0.025',
        'IO::Socket::SSL' => '1.42',
        'JSON::PP'        => '2.27',
        'Net::SSLeay'     => '1.49',
        'Scalar::Util'    => 0,
        'overload'        => 0,
        'constant'        => 0,
        'strict'          => 0,
        'warnings'        => 0,
    },
    TEST_REQUIRES => {
        'FindBin'    => 0,
        'Test::More' => '0.88',
        'lib'        => 0,
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage   => 'https://i-gaming.tools/',
            repository => {
                type => 'git',
                url  => 'https://github.com/igamingtools/igaming-tools-perl.git',
                web  => 'https://github.com/igamingtools/igaming-tools-perl',
            },
            bugtracker => {
                web => 'https://github.com/igamingtools/igaming-tools-perl/issues',
            },
        },
        prereqs => {
            runtime => { recommends => { 'URI::Escape' => 0 } },
            develop => { requires   => { 'Test::Pod'   => '1.22' } },
        },
        no_index => { directory => [ 't', 'xt' ] },
    },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz' },
    clean => { FILES    => 'WebService-IGamingTools-*' },
);

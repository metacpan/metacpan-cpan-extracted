use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Pono',
    VERSION_FROM     => 'lib/Pono.pm',
    ABSTRACT_FROM    => 'lib/Pono.pm',
    AUTHOR           => 'Yusuke Wada',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM        => {
        'Router::Boom' => 0,
        'JSON::PP'     => 0,
    },
    TEST_REQUIRES => {
        'Test::More' => '0.98',
    },
    test => { TESTS => 't/*.t' },
);

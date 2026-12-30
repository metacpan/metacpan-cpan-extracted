use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'QIB::OpenRouter',
    VERSION_FROM     => 'lib/QIB/OpenRouter.pm',
    ABSTRACT_FROM    => 'lib/QIB/OpenRouter.pm',
    AUTHOR           => 'Telatina <telatina@cpan.org>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    PREREQ_PM        => { 'HTTP::Tiny' => '0.080', 'JSON::PP' => 0 },
    TEST_REQUIRES    => { 'Test::More' => '0.98' },
    test => { TESTS => 't/*.t' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => 'https://github.com/telatina/perl-qib-openrouter',
            bugtracker => 'https://github.com/telatina/perl-qib-openrouter/issues',
            homepage   => 'https://github.com/telatina/perl-qib-openrouter',
        },
        provides => {
            'QIB::OpenRouter' => { file => 'lib/QIB/OpenRouter.pm', version => 0.01 },
        },
        no_index => {
            package => [ 'QIB::OpenRouter::_Resource', 'QIB::OpenRouter::_Models',
                         'QIB::OpenRouter::_Stream', 'QIB::OpenRouter::Error' ],
        },
    },
);
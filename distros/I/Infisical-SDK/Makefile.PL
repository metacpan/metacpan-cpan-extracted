use strict;
use warnings;

use 5.014;
use ExtUtils::MakeMaker;

my %args = (
    NAME             => 'Infisical::SDK',
    AUTHOR           => 'Infisical <support@infisical.com>',
    VERSION_FROM     => 'lib/Infisical/SDK.pm',
    ABSTRACT_FROM    => 'lib/Infisical/SDK.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.014',

    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',
    },
    PREREQ_PM => {
        'Exporter'         => '5.57',
        'HTTP::Tiny'       => '0.070',
        'IO::Socket::SSL'  => '1.968',
        'JSON::MaybeXS'    => '1.004000',
        'Moo'              => '2.000000',
        'Net::SSLeay'      => '1.49',
        'Scalar::Util'     => '0',
        'Time::HiRes'      => '0',
        'Type::Tiny'       => '1.004000',
        'namespace::clean' => '0.24',
    },
    TEST_REQUIRES => {
        'FindBin'   => '0',
        'JSON::PP'  => '2.27300',
        'Test2::V0' => '0.000111',
    },

    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            homepage   => 'https://infisical.com/docs',
            repository => {
                type => 'git',
                url  => 'https://github.com/Infisical/perl-sdk.git',
                web  => 'https://github.com/Infisical/perl-sdk',
            },
            bugtracker => { web => 'https://github.com/Infisical/perl-sdk/issues' },
        },
        prereqs => {
            develop => {
                requires => {
                    'Perl::Critic'        => '1.140',
                    'Perl::Tidy'          => '20230309',
                    'Test::Perl::Critic'  => '1.04',
                    'Test::Pod'           => '1.41',
                    'Test::Pod::Coverage' => '1.08',
                },
            },
        },
        no_index => { directory => [qw(examples t xt)] },
    },

    test => { TESTS => 't/*.t' },
);

# Perl 5.14 and 5.16 ship a MakeMaker that predates TEST_REQUIRES and version 2
# metadata. Given META_MERGE, it writes v2-labelled metadata whose prereqs hold
# only the develop list, and cpanm then installs none of the runtime ones.
unless ( eval { ExtUtils::MakeMaker->VERSION('6.68'); 1 } ) {
    delete $args{META_MERGE};
}
unless ( eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 } ) {
    my $test_requires = delete $args{TEST_REQUIRES};
    $args{PREREQ_PM} = { %{ $args{PREREQ_PM} }, %{$test_requires} };
}

WriteMakefile(%args);

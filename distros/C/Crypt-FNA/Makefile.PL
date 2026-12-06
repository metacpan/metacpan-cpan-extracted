use strict;
use warnings;
use ExtUtils::MakeMaker 6.64;

my $main = 'lib/Crypt/FNA.pm';
my $validation = 'lib/Crypt/FNA/Validation.pm';

WriteMakefile(
    NAME             => 'Crypt::FNA',
    AUTHOR           => 'Mario Rossano <software@netlogica.it>',
    VERSION_FROM     => $main,
    ABSTRACT_FROM    => $main,
    LICENSE          => 'restricted',
    MIN_PERL_VERSION => '5.008',
    PM               => {
        $main       => '$(INST_LIB)/Crypt/FNA.pm',
        $validation => '$(INST_LIB)/Crypt/FNA/Validation.pm',
        'lib/Crypt/FNA/Exchange/Trust.pm' => '$(INST_LIB)/Crypt/FNA/Exchange/Trust.pm',
        'lib/Crypt/FNA/Exchange/Path.pm'  => '$(INST_LIB)/Crypt/FNA/Exchange/Path.pm',
        'lib/Crypt/FNA/ExampleChat.pm'    => '$(INST_LIB)/Crypt/FNA/ExampleChat.pm',
    },
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => '6.64' },
    PREREQ_PM          => {
        'Carp'         => 0,
        'Digest::SHA'  => 0,
        'Fcntl'        => 0,
        'File::Spec'   => 0,
        'File::Temp'   => '0.14',
        'IPC::Open3'   => 0,
        'Scalar::Util' => 0,
    },
    TEST_REQUIRES => { 'IPC::Cmd' => 0, 'Test::More' => '0.88' },
    META_MERGE    => {
        'meta-spec'    => { version => 2 },
        dynamic_config => 0,
        provides       => {
            'Crypt::FNA' => {
                file => $main, version => MM->parse_version($main),
            },
            'Crypt::FNA::Validation' => {
                file => $validation, version => MM->parse_version($validation),
            },
        },
        no_index => {
            directory => [qw(examples t xt)],
            file      => ['esempio_scambio.pl'],
            package   => [qw(Crypt::FNA::Session Crypt::FNA::Exchange Crypt::FNA::ExampleChat)],
            namespace => ['Crypt::FNA::Exchange'],
        },
        resources => {
            license    => ['https://creativecommons.org/licenses/by-nc-sa/2.5/it/'],
            bugtracker => { mailto => 'software@netlogica.it' },
        },
        prereqs => {
            runtime => { suggests => { 'GD::Simple' => 0, 'Tie::File' => 0, 'IO::Socket::IP' => 0 } },
        },
        x_external_prereqs => {
            exchange    => 'OpenSSL CLI 3.5.10 or a later compatible release with ML-KEM-768 and ML-DSA-65, /dev/stdin and /dev/stdout',
            legacy_salt => 'openssl rand',
        },
    },
);

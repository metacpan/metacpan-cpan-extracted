use strict;
use warnings;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'Net::Nostr::RelayStore::SQLite',
    DISTNAME         => 'Net-Nostr-RelayStore-SQLite',
    VERSION_FROM     => 'lib/Net/Nostr/RelayStore/SQLite.pm',
    ABSTRACT         => 'Persistent SQLite event store for Net::Nostr::Relay',
    AUTHOR           => 'Nicholas B. Hubbard <nicholashubbard@posteo.net>',
    LICENSE          => 'gpl_3',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM        => {
        'Class::Tiny'       => 0,
        'DBI'               => 0,
        'DBD::SQLite'       => '1.64',
        'JSON'              => 0,
        'Net::Nostr::Core'  => '1.003001',
        'Net::Nostr::Relay' => '1.004000',
        'strictures'        => 2,
    },
    test => { TESTS => 't/*.t' },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        prereqs => {
            develop => { requires => { 'Test::Pod' => 0, 'Test::Pod::Coverage' => 0 } },
        },
        resources => {
            repository => { type => 'git', url => 'https://github.com/NicholasBHubbard/Net-Nostr.git' },
            bugtracker => { web => 'https://github.com/NicholasBHubbard/Net-Nostr/issues' },
        },
    },
);

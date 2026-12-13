use v5.36;
use ExtUtils::MakeMaker;

WriteMakefile(
    NAME             => 'P2P::qBittorrent',
    AUTHOR           => 'shdb <shdb@cpan.org>',
    VERSION_FROM     => 'lib/P2P/qBittorrent.pm',
    ABSTRACT_FROM    => 'lib/P2P/qBittorrent.pm',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.036',
    PREREQ_PM        => {
        'Carp'                 => 0,
        'HTTP::Cookies'        => 0,
        'JSON::MaybeXS'        => 0,
        'LWP::UserAgent'       => 0,
        'Moose'                => 0,
        'URI'                  => 0,
        'namespace::autoclean' => 0,
    },
    TEST_REQUIRES => {
        'FindBin'        => 0,
        'HTTP::Response' => 0,
        'Test::More'     => '0.98',
    },
    META_MERGE => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => {
                type => 'git',
                url  => 'https://github.com/shdb/P2P-qBittorrent.git',
                web  => 'https://github.com/shdb/P2P-qBittorrent',
            },
            bugtracker => {
                web => 'https://github.com/shdb/P2P-qBittorrent/issues',
            },
        },
    },
);

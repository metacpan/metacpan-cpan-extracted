use strict;
use warnings;
use 5.016;
use ExtUtils::MakeMaker 6.64;    # TEST_REQUIRES

WriteMakefile(
    NAME             => 'DBD::ClickHouse',
    VERSION_FROM     => 'lib/DBD/ClickHouse.pm',
    ABSTRACT_FROM    => 'lib/DBD/ClickHouse.pm',
    AUTHOR           => 'Mike Schienle <mgs@customvisuals.com>',
    LICENSE          => 'perl_5',
    MIN_PERL_VERSION => '5.016',
    PREREQ_PM        => {
        'DBI'                 => '1.643',
        'JSON::PP'            => '2.27',
        'Carp'                => 0,
        'Compress::Raw::Zlib' => 0,
        'Encode'              => 0,
        'Errno'               => 0,
        'IO::Compress::Gzip'  => 0,
        'IO::Socket::INET'    => 0,
        'POSIX'               => 0,
        'Socket'              => 0,
        'Time::Local'         => '1.25',
    },
    TEST_REQUIRES    => {
        'Test::More' => '0.98',
    },
    META_MERGE       => {
        'meta-spec'    => { version => 2 },
        dynamic_config => 0,
        resources      => {
            license    => ['http://dev.perl.org/licenses/'],
            repository => {
                type => 'git',
                url  => 'https://github.com/CustomVisuals/DBD-ClickHouse.git',
                web  => 'https://github.com/CustomVisuals/DBD-ClickHouse',
            },
            bugtracker => {
                web => 'https://github.com/CustomVisuals/DBD-ClickHouse/issues',
            },
        },
        provides       => {
            q{DBD::ClickHouse}         => { file => q{lib/DBD/ClickHouse.pm},         version => q{0.15} },
            q{DBD::ClickHouse::dr}     => { file => q{lib/DBD/ClickHouse.pm},         version => q{0.15} },
            q{DBD::ClickHouse::db}     => { file => q{lib/DBD/ClickHouse.pm},         version => q{0.15} },
            q{DBD::ClickHouse::st}     => { file => q{lib/DBD/ClickHouse.pm},         version => q{0.15} },
            q{DBD::ClickHouse::Format} => { file => q{lib/DBD/ClickHouse/Format.pm},  version => q{0.15} },
            q{DBD::ClickHouse::HTTP}   => { file => q{lib/DBD/ClickHouse/HTTP.pm},    version => q{0.15} },
            q{DBD::ClickHouse::Parser} => { file => q{lib/DBD/ClickHouse/Parser.pm},  version => q{0.15} },
            q{DBD::ClickHouse::Types}  => { file => q{lib/DBD/ClickHouse/Types.pm},   version => q{0.15} },
        },
        # Internal helper classes inside HTTP.pm (no $VERSION of their own).
        no_index       => {
            package => [qw(DBD::ClickHouse::HTTP::Error DBD::ClickHouse::HTTP::Stream DBD::ClickHouse::HTTP::PullFH)],
        },
        prereqs        => {
            runtime => {
                recommends => {
                    'Cpanel::JSON::XS' => '4.0',
                    'JSON::XS'         => '4.0',
                    'IO::Socket::SSL'  => '2.0',
                },
                suggests => {
                    'IO::Compress::Zstd' => '2.0',
                },
            },
        },
    },
    test             => { TESTS => 't/*.t' },
    clean            => { FILES => 'cover_db nytprof* DBD-ClickHouse-*' },
);

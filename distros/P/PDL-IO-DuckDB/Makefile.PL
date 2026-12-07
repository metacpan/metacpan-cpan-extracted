use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use PDL::Core::Dev;

sub _probe_duckdb {
    my $use_sys = $ENV{PDL_USE_SYSTEM_LIBS};
    if (system('pkg-config', '--exists', 'duckdb') == 0) {
        my $cf = `pkg-config --cflags duckdb`;
        my $lb = `pkg-config --libs duckdb`;
        chomp($cf, $lb);
        return ($cf, $lb, 1) if $? == 0 && length($lb);
    }
    if ($use_sys || -f '/usr/include/duckdb.h') {
        for my $inc ('/usr/include', '/usr/local/include') {
            return ('-I' . $inc, '-lduckdb', 1) if -f $inc . '/duckdb.h';
        }
        die 'PDL_USE_SYSTEM_LIBS set but system DuckDB header (duckdb.h) not found; install libduckdb-dev' if $use_sys;
    }
    if (eval { require Alien::DuckDB; 1 }) {
        return (Alien::DuckDB->cflags // '', Alien::DuckDB->libs // '-lduckdb', 0);
    }
    warn "NA: DuckDB C library not found via pkg-config, system headers, or Alien::DuckDB. Install libduckdb-dev or Alien::DuckDB from CPAN.\n";
    exit 0;
}

my ($cflags, $libs, $using_system) = _probe_duckdb();
my $pdl_inc = PDL::Core::Dev::PDL_INCLUDE();

WriteMakefile(
    NAME               => 'PDL::IO::DuckDB',
    AUTHOR             => q{C.J. Collier <cjac@google.com>},
    VERSION_FROM       => 'lib/PDL/IO/DuckDB.pm',
    ABSTRACT_FROM      => 'lib/PDL/IO/DuckDB.pm',
    LICENSE            => 'perl_5',
    MIN_PERL_VERSION   => '5.010',
    CONFIGURE_REQUIRES => {
        ($using_system ? () : ('Alien::DuckDB' => '0.011')),
        'ExtUtils::MakeMaker' => '0',
        'PDL'                 => '2.080',
    },
    TEST_REQUIRES => { 'Test::More' => '0.88' },
    PREREQ_PM     => { 'PDL' => '2.080' },
    INC           => '-I. ' . $pdl_inc . ' ' . $cflags,
    XSMULTI       => 1,
    LIBS          => [ $libs ],
    clean         => { FILES => 'PDL-IO-DuckDB-* *.o DuckDB.bs DuckDB.c' },
    META_MERGE    => {
        'meta-spec' => { version => 2 },
        resources   => {
            repository => { type => 'git', url => 'https://github.com/PDLPorters/PDL-IO-DuckDB.git', web => 'https://github.com/PDLPorters/PDL-IO-DuckDB' },
            bugtracker => { web => 'https://github.com/PDLPorters/PDL-IO-DuckDB/issues' },
        },
    },
);

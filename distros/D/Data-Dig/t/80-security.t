use strict;
use warnings;

use Test::More tests => 1;

use FindBin ();

use Data::Dig ();

use lib "$FindBin::Bin/lib";
use Local::Fixture::OverloadsString;
use Local::Test::Dig qw(dig_dies dig_m_dies);
use Local::TestData;

# Vulnerabilities that were reported: each attack as its report showed it, and
# by the other routes we found. None may work again

# Steps from a user ran a shell command in the data (#166). Before Perl 5.16,
# readpipe can't be called by this name, so the attack never worked there
subtest 'CVE-2026-162426: a step never calls CORE::readpipe' => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $command = 'echo ran-by-sh >&2';

    my $command_object_def = $test_data->define_object(
        name  => 'command_object',
        class => 'Local::Fixture::OverloadsString',
        new   => [$command],
    );

    # The report decodes the data from JSON
    dig_dies(
        test_data          => $test_data,
        why                => 'the example in the report',
        start_def          => { q => $command },
        steps              => [ split /[.]/, 'q.CORE::readpipe' ],
        expected_exception => q{dig: step 2, 'CORE::readpipe': can't dig into a string or number},
    );

    dig_dies(
        test_data          => $test_data,
        why                => 'on an object that gives the command as a string',
        start_def          => $command_object_def,
        steps              => ['CORE::readpipe'],
        expected_exception => q{dig: step 1, 'CORE::readpipe': a step can't name a package},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'on the same object',
        start_def          => $command_object_def,
        steps              => ['CORE::readpipe'],
        expected_exception => q{dig_m: step 1, 'CORE::readpipe': a step can't name a package},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'on a string as the start, which dig_m takes as a class name',
        start_def          => $command,
        steps              => ['CORE::readpipe'],
        expected_exception => q{dig_m: step 1, 'CORE::readpipe': a step can't name a package},
    );
};

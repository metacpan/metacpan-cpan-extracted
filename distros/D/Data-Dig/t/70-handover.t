use strict;
use warnings;

# A walk that Data::Dig::XS starts and Data::Dig finishes behaves as one that
# Data::Dig takes alone (#109). Local::StandInXS stands in for Data::Dig::XS:
# it takes the ordinary steps before the last, and hands over the rest

use Test::More tests => 3;

use FindBin ();

# Before Data::Dig, which looks for Data::Dig::XS as it loads
use lib "$FindBin::Bin/lib";
use Local::StandInXS 'installed';

BEGIN { $ENV{PERL_DATA_DIG_BACKEND} = 'XS' }    ## no critic (RequireLocalizedPunctuationVars) for this process

use Data::Dig qw(dig dig_m);

use Local::Fixture::Record;
use Local::Test::Dig qw(dig_generic_dies dig_generic_is);
use Local::TestData;

my @function_names = qw(dig dig_m);

my $test_data = Local::TestData->new;

my $address_def = $test_data->define_object(
    name  => 'address',
    class => 'Local::Fixture::Record',
    new   => { city => 'Oakland', tags => [qw(home billing)] },
);
my $customer_def = $test_data->define_object(
    name  => 'customer',
    class => 'Local::Fixture::Record',
    new   => { address => $address_def },
);
my $order_def = $test_data->define_object(
    name  => 'order',
    class => 'Local::Fixture::Record',
    new   => { customer => $customer_def },
);

subtest 'a walk handed over part-way returns' => sub {
    my @cases = (
        {   steps             => [qw(customer address city)],
            expected_returned => ['Oakland'],
            why               => q{the last step's result},
        },
        {   steps             => [qw(customer address tags)],
            expected_returned => [qw(home billing)],
            why               => q{the last step runs in the caller's context},
        },
        {   steps             => [qw(customer name length)],
            expected_returned => [],
            why               => 'an undef where the walk is handed over is a stop',
        },
    );

    plan tests => 2 * @function_names * @cases;

    for my $function_name (@function_names) {
        for my $case (@cases) {
            my $steps_taken_before = Local::StandInXS->steps_taken;

            dig_generic_is(
                test_data         => $test_data,
                function_name     => $function_name,
                why               => $case->{why},
                start_def         => $order_def,
                steps             => $case->{steps},
                expected_returned => $case->{expected_returned},
            );

            is( Local::StandInXS->steps_taken - $steps_taken_before, 2, 'after two steps in the stand-in' );
        }
    }
};

# dig_generic_dies checks that the error blames the line that called dig
subtest 'a walk handed over part-way throws' => sub {
    plan tests => 2 * @function_names;

    for my $function_name (@function_names) {
        my $steps_taken_before = Local::StandInXS->steps_taken;

        dig_generic_dies(
            test_data          => $test_data,
            function_name      => $function_name,
            why                => q{steps count from the start of the caller's call},
            start_def          => $order_def,
            steps              => [qw(customer address missing city)],
            expected_exception =>
                qq{$function_name: step 3, 'missing': Can't locate object method "missing" via package "Local::Fixture::Record"},
        );

        is( Local::StandInXS->steps_taken - $steps_taken_before, 2, 'after two steps in the stand-in' );
    }
};

subtest 'a walk with a bad step throws' => sub {
    plan tests => 2 * @function_names;

    for my $function_name (@function_names) {
        my $steps_taken_before = Local::StandInXS->steps_taken;

        dig_generic_dies(
            test_data          => $test_data,
            function_name      => $function_name,
            why                => 'every step is checked before the first is taken',
            start_def          => $order_def,
            steps              => [ qw(customer address), undef ],
            expected_exception => "$function_name: step 3 is undef",
        );

        is( Local::StandInXS->steps_taken - $steps_taken_before, 0, 'after no steps in the stand-in' );
    }
};

use strict;
use warnings;

use Test::More tests => 8;

use FindBin ();

use Data::Dig ();

use lib "$FindBin::Bin/lib";
use Local::Fixture::Record;
use Local::Test::Dig qw(dig_is dig_dies);
use Local::TestData;

# What each step does depends on the value in hand at that step

subtest 'dig(object or class name, ...) returns' => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $address_def = $test_data->define_object(
        name  => 'address',
        class => 'Local::Fixture::Record',
        new   => { city => 'Oakland' },
    );
    my $customer_def = $test_data->define_object(
        name  => 'customer',
        class => 'Local::Fixture::Record',
        new   => { address => $address_def, unblessed_hash => { zip => '94612' } },
    );
    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => $customer_def },
    );

    dig_is(
        test_data         => $test_data,
        why               => 'each step is a method call',
        start_def         => $order_def,
        steps             => [qw(customer address city)],
        expected_returned => ['Oakland'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a class name as the start calls a class method',
        start_def         => 'Local::Fixture::Record',
        steps             => ['describe'],
        expected_returned => ['the Local::Fixture::Record class'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a string returned part-way is a class name for the next step',
        start_def         => $order_def,
        steps             => [qw(class_name describe)],
        expected_returned => ['the Local::Fixture::Record class'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'an unblessed hash returned by a method is read by key',
        start_def         => $order_def,
        steps             => [qw(customer unblessed_hash zip)],
        expected_returned => ['94612'],
    );
};

subtest 'dig(object or class name, ...) throws' => sub {
    plan tests => 1;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => 'a customer' },
    );

    dig_dies(
        test_data          => $test_data,
        why                => 'a blessed hash is never read by key, even a key it holds',
        start_def          => $order_def,
        steps              => ['_customer'],
        expected_exception =>
            q{dig: step 1, '_customer': Can't locate object method "_customer" via package "Local::Fixture::Record"},
    );
};

subtest 'dig(unblessed HASH, ...) returns' => sub {
    plan tests => 5;

    my $test_data = Local::TestData->new;

    dig_is(
        test_data         => $test_data,
        why               => 'each step is a key',
        start_def         => { customer => { address => { city => 'Oakland' } } },
        steps             => [qw(customer address city)],
        expected_returned => ['Oakland'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'an integer step is a key too',
        start_def         => { 0 => 'zero' },
        steps             => [0],
        expected_returned => ['zero'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a missing key part-way stops the walk',
        start_def         => { customer => {} },
        steps             => [qw(customer address city)],
        expected_returned => [],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a key holding undef part-way stops the walk',
        start_def         => { customer => { address => undef } },
        steps             => [qw(customer address city)],
        expected_returned => [],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a missing last key gives undef',
        start_def         => { customer => {} },
        steps             => [qw(customer address)],
        expected_returned => [undef],
    );
};

subtest 'dig(unblessed HASH, ...) never autovivifies' => sub {
    plan tests => 2;

    my $test_data = Local::TestData->new;

    # Shared, so building it after the walk gives the hash dig walked through
    my $order_def = $test_data->define_data(
        name   => 'order',
        value  => { customer => {} },
        shared => 1,
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a missing key part-way stops the walk',
        start_def         => $order_def,
        steps             => [qw(customer address city)],
        expected_returned => [],
    );

    my $order           = $test_data->build($order_def);
    my $expected_order  = { customer => {} };
    my $formatted_order = $test_data->format_value($expected_order);
    my $test_name       = "\$order is still $formatted_order: walking through a missing key never autovivifies it";

    is_deeply( $order, $expected_order, $test_name );
};

subtest 'dig(unblessed ARRAY, ...) returns' => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $items_def = $test_data->define_data(
        name  => 'items',
        value => [ { name => 'first' }, { name => 'second' } ],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'an integer step is an index',
        start_def         => $items_def,
        steps             => [qw(1 name)],
        expected_returned => ['second'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'a negative index counts from the end',
        start_def         => $items_def,
        steps             => [qw(-2 name)],
        expected_returned => ['first'],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'an index past the end part-way stops the walk',
        start_def         => $items_def,
        steps             => [qw(5 name)],
        expected_returned => [],
    );

    dig_is(
        test_data         => $test_data,
        why               => 'an index past the end as the last step gives undef',
        start_def         => $items_def,
        steps             => [5],
        expected_returned => [undef],
    );
};

subtest 'dig(unblessed ARRAY, ...) throws' => sub {
    plan tests => 2;

    my $test_data = Local::TestData->new;

    dig_dies(
        test_data          => $test_data,
        why                => 'a step that is not an integer',
        start_def          => [],
        steps              => ['name'],
        expected_exception => q{dig: step 1, 'name': not an array index, and the value is an unblessed ARRAY reference},
    );

    dig_dies(
        test_data          => $test_data,
        why                => 'a number that is not an integer',
        start_def          => [],
        steps              => ['1.5'],
        expected_exception => q{dig: step 1, '1.5': not an array index, and the value is an unblessed ARRAY reference},
    );
};

subtest 'dig(unblessed ARRAY, ...) with an integer written another way throws' => sub {
    # Perl would read element 0 for '0x1' and '', and element 1 for the rest
    my @steps = ( '+1', ' 1', '1 ', "1\n", '1.0', '1e0', '0x1', '' );

    plan tests => scalar @steps;

    my $test_data = Local::TestData->new;

    for my $step (@steps) {
        dig_dies(
            test_data          => $test_data,
            why                => 'only digits, after an optional minus sign, are an index',
            start_def          => [qw(zero one)],
            steps              => [$step],
            expected_exception => qq{dig: step 1, '$step': not an array index, and the value is an unblessed ARRAY reference},
        );
    }
};

subtest 'dig(other reference, ...) throws' => sub {
    plan tests => 2;

    my $test_data = Local::TestData->new;

    dig_dies(
        test_data          => $test_data,
        why                => 'a CODE reference',
        start_def          => { code_ref => sub {'ran'} },
        steps              => [qw(code_ref name)],
        expected_exception => q{dig: step 2, 'name': can't dig into an unblessed CODE reference},
    );

    dig_dies(
        test_data          => $test_data,
        why                => 'a SCALAR reference',
        start_def          => \'text',
        steps              => ['name'],
        expected_exception => q{dig: step 1, 'name': can't dig into an unblessed SCALAR reference},
    );
};

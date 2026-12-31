use strict;
use warnings;

use Test::More tests => 8;

use FindBin ();

use Data::Dig ();

use lib "$FindBin::Bin/lib";
use Local::Fixture::BlessedArray;
use Local::Fixture::OverloadsArrayDeref;
use Local::Fixture::Record;
use Local::Test::Dig qw(dig_m_is dig_m_dies);
use Local::TestData;

# What each step does depends only on the step

subtest 'dig_m(..., integer step, ...) returns' => sub {
    plan tests => 6;

    my $test_data = Local::TestData->new;

    my $first_def = $test_data->define_object(
        name  => 'first',
        class => 'Local::Fixture::Record',
        new   => { name => 'first' },
    );
    my $second_def = $test_data->define_object(
        name  => 'second',
        class => 'Local::Fixture::Record',
        new   => { name => 'second' },
    );
    my $items_def = $test_data->define_data(
        name  => 'items',
        value => [ $first_def, $second_def ],
    );
    my $blessed_array_def = $test_data->define_object(
        name  => 'blessed_array',
        class => 'Local::Fixture::BlessedArray',
        new   => [ 'a', 'b' ],
    );
    my $overloads_array_deref_def = $test_data->define_object(
        name  => 'overloads_array_deref',
        class => 'Local::Fixture::OverloadsArrayDeref',
        new   => { array_ref => [ 'a', 'b' ] },
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'an index into an array reference',
        start_def         => $items_def,
        steps             => [qw(1 name)],
        expected_returned => ['second'],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'a negative index counts from the end',
        start_def         => $items_def,
        steps             => [qw(-2 name)],
        expected_returned => ['first'],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'an index past the end part-way stops the walk',
        start_def         => $items_def,
        steps             => [qw(5 name)],
        expected_returned => [],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'an index past the end as the last step gives undef',
        start_def         => $items_def,
        steps             => [5],
        expected_returned => [undef],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'an index into a blessed array',
        start_def         => $blessed_array_def,
        steps             => [1],
        expected_returned => ['b'],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'an index into an object that overloads @{}',
        start_def         => $overloads_array_deref_def,
        steps             => [0],
        expected_returned => ['a'],
    );
};

subtest 'dig_m(..., integer step, ...) throws' => sub {
    plan tests => 3;

    my $test_data = Local::TestData->new;

    my $record_def = $test_data->define_object(
        name  => 'record',
        class => 'Local::Fixture::Record',
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'an index into an unblessed hash',
        start_def          => { 0 => 'zero' },
        steps              => [0],
        expected_exception => q{dig_m: step 1, '0': Not an ARRAY reference},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'an index into a hash-based object',
        start_def          => $record_def,
        steps              => [0],
        expected_exception => q{dig_m: step 1, '0': Not an ARRAY reference},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'an index into a string',
        start_def          => 'Local::Fixture::Record',
        steps              => [0],
        expected_exception =>
            q{dig_m: step 1, '0': Can't use string ("Local::Fixture::Record") as an ARRAY ref while "strict refs" in use},
    );
};

subtest 'dig_m(..., other step, ...) returns' => sub {
    plan tests => 3;

    my $test_data = Local::TestData->new;

    my $customer_def = $test_data->define_object(
        name  => 'customer',
        class => 'Local::Fixture::Record',
        new   => { city => 'Oakland' },
    );
    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => $customer_def },
    );
    my $blessed_array_def = $test_data->define_object(
        name  => 'blessed_array',
        class => 'Local::Fixture::BlessedArray',
        new   => [ 'a', 'b' ],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'each step is a method call',
        start_def         => $order_def,
        steps             => [qw(customer city)],
        expected_returned => ['Oakland'],
    );

    dig_m_is(
        test_data         => $test_data,
        why               => 'a class name as the start calls a class method',
        start_def         => 'Local::Fixture::Record',
        steps             => ['describe'],
        expected_returned => ['the Local::Fixture::Record class'],
    );

    # Indexing would numify the step to 0 and return 'a'
    dig_m_is(
        test_data         => $test_data,
        why               => 'a step that is not an integer is a method call, even on a blessed array',
        start_def         => $blessed_array_def,
        steps             => ['second_element'],
        expected_returned => ['b'],
    );
};

subtest 'dig_m(..., other step, ...) throws' => sub {
    plan tests => 2;

    my $test_data = Local::TestData->new;

    my $customer_def = $test_data->define_object(
        name  => 'customer',
        class => 'Local::Fixture::Record',
        new   => { unblessed_hash => { zip => '94612' } },
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'a method call on an unblessed hash',
        start_def          => $customer_def,
        steps              => [qw(unblessed_hash zip)],
        expected_exception => q{dig_m: step 2, 'zip': Can't call method "zip" on unblessed reference},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'a method call on an unblessed array',
        start_def          => [],
        steps              => ['name'],
        expected_exception => q{dig_m: step 1, 'name': Can't call method "name" on unblessed reference},
    );
};

subtest 'dig_m(unblessed ARRAY, ...) with an integer written another way throws' => sub {
    # Perl would read element 0 for '0x1' and '', and element 1 for the rest
    my @steps = ( '+1', ' 1', '1 ', "1\n", '1.0', '1e0', '0x1', '' );

    plan tests => scalar @steps;

    my $test_data = Local::TestData->new;

    for my $step (@steps) {
        dig_m_dies(
            test_data          => $test_data,
            why                => 'only digits, after an optional minus sign, are an index',
            start_def          => [qw(zero one)],
            steps              => [$step],
            expected_exception => qq{dig_m: step 1, '$step': Can't call method "$step" on unblessed reference},
        );
    }
};

subtest 'dig_m(false value, ...) throws' => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => '', city => 0 },
    );

    # Perl's own message for 0->address, as the Perl running the tests words it
    my $expected_perl_error = eval { 0->address; 1 } ? 'no error' : $@;
    $expected_perl_error =~ s/[ ]at[ ].+[ ]line[ ]\d+[.]\n\z//x;

    dig_m_dies(
        test_data          => $test_data,
        why                => 'a start of 0 is not a stop, and the first step is taken',
        start_def          => 0,
        steps              => ['address'],
        expected_exception => "dig_m: step 1, 'address': $expected_perl_error",
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => q{a start of '' is not a stop, and the first step is taken},
        start_def          => '',
        steps              => ['address'],
        expected_exception => q{dig_m: step 1, 'address': Can't call method "address" without a package or object reference},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => '0 part-way is not a stop, and nothing can be read from it',
        start_def          => $order_def,
        steps              => [qw(city address)],
        expected_exception => q{dig_m: step 2, 'address': can't dig into a string or number},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => q{'' part-way is not a stop, and nothing can be read from it},
        start_def          => $order_def,
        steps              => [qw(customer address)],
        expected_exception => q{dig_m: step 2, 'address': can't dig into a string or number},
    );
};

subtest 'dig_m(..., string part-way, ...) throws' => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { name => 'some text' },
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'a class name that a method returns',
        start_def          => $order_def,
        steps              => [qw(class_name describe)],
        expected_exception => q{dig_m: step 2, 'describe': can't dig into a string or number},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'or one in an array',
        start_def          => ['Local::Fixture::Record'],
        steps              => [qw(0 describe)],
        expected_exception => q{dig_m: step 2, 'describe': can't dig into a string or number},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'a step naming a package gets no further',
        start_def          => $order_def,
        steps              => [qw(name Local::Fixture::Record::describe)],
        expected_exception => q{dig_m: step 2, 'Local::Fixture::Record::describe': can't dig into a string or number},
    );

    dig_m_dies(
        test_data          => $test_data,
        why                => 'nor does an index',
        start_def          => $order_def,
        steps              => [qw(name 0)],
        expected_exception => q{dig_m: step 2, '0': can't dig into a string or number},
    );
};

subtest 'dig_m(string, step naming a package, ...) throws' => sub {
    plan tests => 1;

    my $test_data = Local::TestData->new;

    dig_m_dies(
        test_data          => $test_data,
        why                => 'its function would be called with the string',
        start_def          => 'some text',
        steps              => ['Local::Fixture::Record::describe'],
        expected_exception => q{dig_m: step 1, 'Local::Fixture::Record::describe': a step can't name a package},
    );
};

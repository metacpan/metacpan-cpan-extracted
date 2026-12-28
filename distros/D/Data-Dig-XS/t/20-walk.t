use strict;
use warnings;

# What could go wrong only in C. Except for a last or next out of a method, the
# walks here do what Data::Dig's own walk does; Data::Dig's tests have the rest
# of the behavior

use Test::More tests => 10;

use FindBin ();

use Data::Dig::XS;

use lib "$FindBin::Bin/lib";
use Local::Item;

my @function_names = qw(dig dig_m);

subtest 'integer steps, as numbers and as strings' => sub {
    my $items = [qw(lamp desk chair)];

    my @cases = (
        { why => 'a number',                    step => 1,              expected_returned => 'desk' },
        { why => 'a string',                    step => '1',            expected_returned => 'desk' },
        { why => 'a string with leading zeros', step => '001',          expected_returned => 'desk' },
        { why => 'a negative number',           step => -1,             expected_returned => 'chair' },
        { why => 'a negative string',           step => '-3',           expected_returned => 'lamp' },
        { why => 'minus zero, as a string',     step => '-0',           expected_returned => 'lamp' },
        { why => 'a number past the end',       step =>  3,             expected_returned => undef },
        { why => 'a number before the start',   step => -4,             expected_returned => undef },
        { why => 'the highest 32-bit integer',  step =>  2_147_483_647, expected_returned => undef },
        { why => 'the lowest 32-bit integer',   step => -2_147_483_648, expected_returned => undef },
        { why => 'nine digits',                 step => '999999999',    expected_returned => undef },
    );

    plan tests => @function_names * @cases;

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        for my $case (@cases) {
            my $returned = $function->( [$items], 0, $case->{step} );
            is( $returned, $case->{expected_returned}, "$function_name: $case->{why}" );
        }
    }
};

subtest 'a number as a hash key' => sub {
    plan tests => 2;

    is( Data::Dig::XS::dig( { 7 => 'seven' }, 7 ), 'seven', 'an integer' );
    is( Data::Dig::XS::dig( { -7 => ['minus seven'] }, -7, 0 ), 'minus seven', 'a negative integer' );
};

subtest 'a method that leaves by last or next' => sub {
    my @cases = (
        { steps => [qw(leave_by_last)],        expected_error => 'Label not found for "last ITEM"' },
        { steps => [qw(leave_by_last itself)], expected_error => 'Label not found for "last ITEM"' },
        { steps => [qw(itself leave_by_next)], expected_error => 'Label not found for "next ITEM"' },
    );

    plan tests => @function_names * @cases;

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        for my $case (@cases) {
            my $steps = $case->{steps};

            my $error = eval {
                ITEM: for my $only_once (1)
                {
                    $function->( Local::Item->new, @$steps );
                }
                1;
            } ? 'left the loop' : $@;

            like( $error, qr/\A \Q$case->{expected_error}\E/x, "$function_name(\$item, qw(@$steps)) dies" );
        }
    }
};

subtest 'a method that returns a long list' => sub {
    plan tests => 2 * @function_names;

    # Far more values than Perl's stack has room for at first
    my $item = Local::Item->new( numbers => [ 1 .. 100_000 ] );

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        my @returned = ( 'before', $function->( $item, qw(itself numbers) ), 'after' );

        is( scalar @returned,               100_002,                   "$function_name returns every value" );
        is( "@returned[ 0, 1, 2, -2, -1 ]", 'before 1 2 100000 after', "$function_name returns them in order" );
    }
};

subtest 'a method that is a constant' => sub {
    plan tests => scalar @function_names;

    # Perl gives C code the constant itself, which can't be changed
    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        my @changed;

        for my $value ( $function->( Local::Item->new, 'KIND' ) ) {
            $value .= ', changed';
            push @changed, $value;
        }

        is_deeply( \@changed, ['item, changed'], "$function_name returns a copy, which can be changed" );
    }
};

subtest 'a long walk' => sub {
    plan tests => 3;

    my $step_count = 5_000;

    my $data = 'the end';
    for ( 1 .. $step_count ) {
        $data = { next => $data };
    }

    # Items in a row, each held only by the one before it
    my $item = Local::Item->new( name => 'the end' );
    for ( 1 .. $step_count ) {
        $item = Local::Item->new( next => $item );
    }

    is( Data::Dig::XS::dig( $data, ('next') x $step_count ),           'the end', 'dig: keys' );
    is( Data::Dig::XS::dig( $item, ('next') x $step_count, 'name' ),   'the end', 'dig: methods' );
    is( Data::Dig::XS::dig_m( $item, ('next') x $step_count, 'name' ), 'the end', 'dig_m: methods' );
};

subtest 'a deeply nested walk' => sub {
    plan tests => scalar @function_names;

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        # Each call walks from inside a method of the one before it
        my $item = Local::Item->new( levels_left => 500, function => $function );

        is( $function->( $item, qw(itself nested_walk) ), 'the bottom', "$function_name, 500 deep" );
    }
};

subtest q{the caller's $@} => sub {
    my @cases = (
        { why => 'set, and a method whose eval fails', callers_error => "an earlier error\n", steps => [qw(eval_fails itself)] },
        { why => 'empty, and a method whose eval fails', callers_error => '',                 steps => [qw(eval_fails itself)] },
        {   why           => 'set, and a last method whose eval fails',
            callers_error => "an earlier error\n",
            steps         => [qw(itself eval_fails)]
        },
        { why => 'set, and a walk that stops',  callers_error => "an earlier error\n", steps => [qw(eval_fails name itself)] },
        { why => 'an object, and a method',     callers_error => { code => 404 },      steps => [qw(itself)] },
        { why => 'set, and a step into a hash', callers_error => "an earlier error\n", steps => [qw(eval_fails data key)] },
    );

    plan tests => @cases + 2;

    for my $case (@cases) {
        my $item = Local::Item->new( data => { key => 'value' } );

        my $error_after_walk = do {
            local $@ = $case->{callers_error};
            my $returned = Data::Dig::XS::dig( $item, @{ $case->{steps} } );
            $@;
        };

        is_deeply( $error_after_walk, $case->{callers_error}, "is as it was: $case->{why}" );
    }

    my $error_in_method = do {
        local $@ = "an earlier error\n";
        Data::Dig::XS::dig( Local::Item->new, qw(itself error_seen) );
    };
    is( $error_in_method, '', 'is empty in a method' );

    my $error = do {
        local $@ = "an earlier error\n";
        eval { Data::Dig::XS::dig( Local::Item->new, qw(itself fail) ); 1 } ? 'lived' : $@;
    };
    is( $error, "failed in a method\n", q{is the method's error when it dies} );
};

subtest 'a method that changes what the walk was given' => sub {
    plan tests => 3;

    # In each, a walk that kept no hold of its own would use freed memory
    {
        my $item = Local::Item->new( name => 'lamp' );
        $item->{on_visit} = sub { undef $item };

        is( Data::Dig::XS::dig( $item, qw(visit itself name) ), 'lamp', 'the start is freed' );
    }

    {
        my @steps = qw(visit itself name);
        my $item  = Local::Item->new( name => 'lamp', on_visit => sub { @steps = () } );

        is( Data::Dig::XS::dig( $item, @steps ), 'lamp', 'the steps left are freed' );
    }

    {
        my @steps = qw(visit itself name);
        my $item  = Local::Item->new( name => 'lamp', on_visit => sub { $_ = 'fail' for @steps } );

        is( Data::Dig::XS::dig( $item, @steps ), 'lamp', 'the steps left are changed' );
    }
};

subtest 'an object made by a step is destroyed when the walk is done with it' => sub {
    my @cases = (
        {   why             => 'the next step is taken on it',
            steps           => [qw(new_item name)],
            expected_events => [ 'destroyed new', 'returned' ]
        },
        {   why             => 'the walk stops at it',
            steps           => [qw(new_item data itself)],
            expected_events => [ 'destroyed new', 'returned' ]
        },
        {   why             => 'a later method runs',
            steps           => [qw(new_item parent note_event)],
            expected_events => [ 'destroyed new', 'later method', 'returned' ],
        },
    );

    plan tests => @function_names * @cases;

    for my $function_name (@function_names) {
        my $function = Data::Dig::XS->can($function_name);

        for my $case (@cases) {
            my @events;
            my $item = Local::Item->new( name => 'first', events => \@events );

            # In one statement, as Perl frees temporary values when one ends
            my @returned = ( scalar $function->( $item, @{ $case->{steps} } ), push @events, 'returned' );

            is_deeply( \@events, $case->{expected_events}, "$function_name: $case->{why}" );
        }
    }
};

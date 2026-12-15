use strict;
use warnings;

# What dig and dig_m do to the caller's $@. Each step runs in an eval, yet a
# walk that returns leaves it as it was (#17)

use Test::More tests => 2;

use FindBin ();

use Data::Dig qw(dig dig_m);

use lib "$FindBin::Bin/lib";
use Local::Fixture::Record;
use Local::TestData;

my @functions = (    #
    { function_name => 'dig',   function => \&dig },
    { function_name => 'dig_m', function => \&dig_m },
);

# As if the caller had just caught an error of its own
my $callers_error = "an earlier error\n";

subtest q{dig(...) and dig_m(...) leave the caller's $@ alone when they return} => sub {
    my @cases = (
        {   steps => [qw(customer city)],
            why   => 'a walk that returns a value',
        },
        {   steps => [qw(address city)],
            why   => 'a walk that stops at undef',
        },
    );

    plan tests => @functions * @cases;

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

    my $expected_error_after_call = $callers_error;
    my $formatted_expected_error  = $test_data->format_value($expected_error_after_call);

    for my $function_entry (@functions) {
        my $function_name = $function_entry->{function_name};
        my $function      = $function_entry->{function};

        for my $case (@cases) {
            my $steps = $case->{steps};
            my $why   = $case->{why};

            my $formatted_call = $test_data->format_call( $function_name, $order_def, @$steps );
            my $order          = $test_data->build($order_def);

            my $error_after_call = do {
                local $@ = $callers_error;
                my $returned = $function->( $order, @$steps );
                $@;
            };

            my $test_name = qq{$formatted_call sets the caller's \$@ to $formatted_expected_error: $why};
            is( $error_after_call, $expected_error_after_call, $test_name );
        }
    }
};

subtest q{dig(...) and dig_m(...) throw the step's error when the caller's $@ is set} => sub {
    plan tests => 2 * @functions;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
    );

    for my $function_entry (@functions) {
        my $function_name = $function_entry->{function_name};
        my $function      = $function_entry->{function};

        my $order = $test_data->build($order_def);

        my $string_call = $test_data->format_call( $function_name, $order_def, 'fail_with_string' );

        my $string_error = do {
            local $@ = $callers_error;
            eval { $function->( $order, 'fail_with_string' ); 1 } ? 'lived' : $@;
        };

        my $string_test_name = qq{$string_call dies with "failed in a method\\n": a method's exception is rethrown untouched};
        is( $string_error, "failed in a method\n", $string_test_name );

        my $missing_call = $test_data->format_call( $function_name, $order_def, 'missing' );
        my $missing_method
            = qq{$function_name: step 1, 'missing': Can't locate object method "missing" via package "Local::Fixture::Record"};

        my $missing_method_error = do {
            local $@ = $callers_error;
            eval { $function->( $order, 'missing' ); 1 } ? 'lived' : $@;
        };

        # Older Carp ends a croak without a period
        my $missing_test_name = qq{$missing_call dies with "$missing_method": Perl's own error is croaked};
        like( $missing_method_error, qr{ \A \Q$missing_method\E [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] \d+ \.? \n \z }x,
            $missing_test_name );
    }
};

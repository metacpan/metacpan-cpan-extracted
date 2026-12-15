package Local::Test::Dig;

# Assertions for dig: each builds a call from Local::TestData definitions,
# makes it, and records one result in the caller's test, named for the
# call, what it expects and why. The call is made in list context, or in
# scalar context with return_context => 'scalar', when expected_returned is
# the one value returned rather than a list

use strict;
use warnings;

BEGIN {
    our @EXPORT_OK = qw(
        dig_is
        dig_dies
        dig_m_is
        dig_m_dies
        dig_generic_is
        dig_generic_dies
    );
}

use Exporter 5.57 qw(import);    # first: guards against a future circular use
use Carp qw(confess);
use List::Util qw(first);
use Test::Builder;
use Test::More ();

use Data::Dig qw(dig dig_m);

# dig returns expected_returned
sub dig_is {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, function_name => 'dig';

    goto &dig_generic_is;
}

# dig dies with expected_exception
sub dig_dies {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, function_name => 'dig';

    goto &dig_generic_dies;
}

# dig_m returns expected_returned
sub dig_m_is {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, function_name => 'dig_m';

    goto &dig_generic_is;
}

# dig_m dies with expected_exception
sub dig_m_dies {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, function_name => 'dig_m';

    goto &dig_generic_dies;
}

my %FUNCTION_NAMED = (    #
    dig   => \&dig,
    dig_m => \&dig_m,
);

# The function named function_name returns expected_returned
sub dig_generic_is {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, _expects => 'expected_returned';

    goto &_dig_generic_assertion;
}

# The function named function_name dies with expected_exception
sub dig_generic_dies {    ## no critic (RequireArgUnpacking) goto passes @_ on
    unshift @_, _expects => 'expected_exception';

    goto &_dig_generic_assertion;
}

# dig_generic_is or dig_generic_dies, by _expects, the expected_ parameter
# it takes
sub _dig_generic_assertion {    ## no critic (ProhibitExcessComplexity) for now, until return_context is reviewed
    my %args    = @_;
    my %has_arg = map { $_ => 1 } keys %args;

    my $test_data          = delete $args{test_data};
    my $function_name      = delete $args{function_name};
    my $why                = delete $args{why};
    my $start_def          = delete $args{start_def};
    my $steps              = delete $args{steps};
    my $return_context     = delete $args{return_context};
    my $expected_returned  = delete $args{expected_returned};
    my $expected_exception = delete $args{expected_exception};
    my $expects            = delete $args{_expects};

    confess "Unrecognized parameters: @{[ sort keys %args ]}" if keys %args;
    confess 'test_data is required'                           if !defined $test_data;
    confess 'function_name is required'                       if !defined $function_name;
    confess 'why is required'                                 if !defined $why;
    confess 'start_def is required'                           if !$has_arg{start_def};
    confess 'steps is required'                               if !defined $steps;

    if ( !defined $return_context ) {
        $return_context = 'list';
    } elsif ( !first { $return_context eq $_ } qw(list scalar) ) {
        confess "return_context is 'list' or 'scalar', not '$return_context'";
    }

    my @expected_arg_names = grep {/\Aexpected_/} sort keys %has_arg;

    if ( @expected_arg_names != 1 ) {
        confess 'Exactly one expected_ parameter is required';
    }

    my $expected_arg_name = $expected_arg_names[0];

    if ( $expects ne $expected_arg_name ) {
        confess "$expects is required, not $expected_arg_name";
    }

    my $function = $FUNCTION_NAMED{$function_name}
        or confess "Unknown function_name: $function_name";

    my $formatted_call
        = ( $return_context eq 'scalar' ? 'scalar ' : '' ) . $test_data->format_call( $function_name, $start_def, @$steps );
    my $start = $test_data->build($start_def);

    # Made in its caller's context; croak reports this line
    my $call_line = __LINE__ + 1;
    my $call      = sub { return $function->( $start, @$steps ) };

    my $passed;

    if ( $expected_arg_name eq 'expected_returned' ) {
        my $formatted_expected_returned
            = $return_context eq 'scalar'
            ? $test_data->format_value($expected_returned)
            : $test_data->format_list(@$expected_returned);
        my $test_name = "$formatted_call returns $formatted_expected_returned: $why";

        my $built_expected_returned = $test_data->build($expected_returned);

        my $returned
            = $return_context eq 'scalar'
            ? scalar $call->()
            : [ $call->() ];

        $passed = do {
            local $Test::Builder::Level = $Test::Builder::Level + 1;
            Test::More::is_deeply( $returned, $built_expected_returned, $test_name );
        };

    } else {
        my $test_name = qq{$formatted_call dies with "$expected_exception": $why};

        my $lived = eval {
            my $returned
                = $return_context eq 'scalar'
                ? scalar $call->()
                : [ $call->() ];
            1;
        };
        my $error = $@;

        # croak reports the line that made the call, here; older Carp ends without a period
        my $call_site = qr/ [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] $call_line \.? \n /x;
        $passed = !$lived && $error =~ /\A \Q$expected_exception\E $call_site \z/x;

        my $builder = Test::Builder->new;
        $builder->ok( $passed, $test_name );

        if ( $lived && !$passed ) {
            $builder->diag("  It returned instead of dying.\n");

        } elsif ( !$passed ) {
            $builder->diag( "  It died with:\n"
                    . "    $error"
                    . "  Expected:\n"
                    . "    $expected_exception at ${\__FILE__} line $call_line.\n" );
        }
    }

    return $passed;
}

1;

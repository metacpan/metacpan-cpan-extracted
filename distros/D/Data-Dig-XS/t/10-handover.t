use strict;
use warnings;

# What Data::Dig::XS hands over to Data::Dig: from the first step that isn't an
# ordinary one, the rest of the walk goes to Data::Dig::_dig_generic. A stand-in
# for it, below, reports what it is given, so this needs no Data::Dig

use Test::More tests => 8;

use Carp    ();
use FindBin ();
use Scalar::Util qw(dualvar);

use Data::Dig::XS;

use lib "$FindBin::Bin/lib";
use Local::Order;
use Local::RandomWalk::TiedScalar;
use Local::TiedUndef;

# What the stand-in was last given, and in which context
my @handed_over;
my $handed_over_context;

# What it does then; the later subtests each set their own
my $answer = sub { return qw(some results) };

{
    no warnings 'once';

    *Data::Dig::_dig_generic = sub {    ## no critic (ProtectPrivateVars) the handover
        my @args = @_;

        @handed_over         = @args;
        $handed_over_context = wantarray ? 'list' : defined wantarray ? 'scalar' : 'void';

        return $answer->(@args);
    };
}

my %function_named = ( dig => \&Data::Dig::XS::dig, dig_m => \&Data::Dig::XS::dig_m );

my $order = Local::Order->new;

subtest 'Data::Dig::XS->handover_version' => sub {
    plan tests => 1;

    is( Data::Dig::XS->handover_version, 1, 'the number Data::Dig looks for' );
};

subtest 'the walk is handed over from the first step that is not ordinary' => sub {
    my $data          = { order => $order, items => [ 'lamp', 'desk' ] };
    my $utf8_key      = "caf\N{U+263A}";
    my $not_there     = 'no_such_method';
    my $too_big       = '99999999999';
    my $callers_items = $data->{items};

    # After an ordinary step or two, so a wrong step number shows
    my @cases = (
        {   why                  => 'a method that is not there',
            function_name        => 'dig',
            args                 => [ $order, 'itself', $not_there, 'city' ],
            expected_handed_over => [ 'dig',  2, $order, $not_there, 'city' ],
        },
        {   why                  => 'a method that is only declared',
            function_name        => 'dig',
            args                 => [ $order, 'itself', 'declared' ],
            expected_handed_over => [ 'dig',  2, $order, 'declared' ],
        },
        {   why                  => 'a method with its class',
            function_name        => 'dig_m',
            args                 => [ $order,  'itself', 'Local::Order::city' ],
            expected_handed_over => [ 'dig_m', 2, $order, 'Local::Order::city' ],
        },
        {   why                  => 'a class name',
            function_name        => 'dig',
            args                 => [ $order, 'class_name', 'new' ],
            expected_handed_over => [ 'dig',  2, 'Local::Order', 'new' ],
        },
        {   why                  => 'a key outside ASCII',
            function_name        => 'dig',
            args                 => [ { data => $data }, 'data', $utf8_key ],
            expected_handed_over => [ 'dig', 2, $data, $utf8_key ],
        },
        {   why                  => 'an array step that is not an index',
            function_name        => 'dig',
            args                 => [ $data, 'items', 'first' ],
            expected_handed_over => [ 'dig', 2, $callers_items, 'first' ],
        },
        {   why                  => 'an index with a newline',
            function_name        => 'dig',
            args                 => [ $data, 'items', "0\n" ],
            expected_handed_over => [ 'dig', 2, $callers_items, "0\n" ],
        },
        {   why                  => 'an index too big for the C code',
            function_name        => 'dig',
            args                 => [ $data, 'items', $too_big ],
            expected_handed_over => [ 'dig', 2, $callers_items, $too_big ],
        },
        {   why                  => 'an index into an object',
            function_name        => 'dig_m',
            args                 => [ $order,  'itself', 0 ],
            expected_handed_over => [ 'dig_m', 2, $order, 0 ],
        },
        {   why                  => 'a method on a plain hash',
            function_name        => 'dig_m',
            args                 => [ [$data], 0, 'city' ],
            expected_handed_over => [ 'dig_m', 2, $data, 'city' ],
        },
        {   why                  => 'a step on a false value',
            function_name        => 'dig',
            args                 => [ $order, 'zero', 'city' ],
            expected_handed_over => [ 'dig',  2, 0, 'city' ],
        },
        {   why                  => 'a step on a glob',
            function_name        => 'dig',
            args                 => [ $order, 'handle', 'fileno' ],
            expected_handed_over => [ 'dig',  2, *STDOUT, 'fileno' ],
        },
        {   why                  => 'no steps',
            function_name        => 'dig',
            args                 => [$order],
            expected_handed_over => [ 'dig', 1, $order ],
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $why                  = $case->{why};
        my $function_name        = $case->{function_name};
        my $args                 = $case->{args};
        my $expected_handed_over = $case->{expected_handed_over};

        @handed_over = ();
        my @returned = $function_named{$function_name}->(@$args);

        is_deeply( \@handed_over, $expected_handed_over, "$function_name: $why" );
        is_deeply( \@returned,    [qw(some results)],    "$function_name: $why: the results are returned as they are" );
    }
};

subtest 'an undef or reference step is handed over from step 1, before any step is taken' => sub {
    my @cases = (
        { why => 'undef',       step => undef },
        { why => 'a reference', step => ['city'] },
        { why => 'an undef tied element', step => undef, is_tied => 1 },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $why     = $case->{why};
        my $counter = Local::Order->new;

        my @steps = ( 'count', $case->{step} );
        if ( $case->{is_tied} ) {
            tie $steps[1], 'Local::TiedUndef';    ## no critic (ProhibitTies) what the case is about
        }

        @handed_over = ();
        Data::Dig::XS::dig( $counter, @steps );

        is_deeply( [ @handed_over[ 0, 1 ] ], [ 'dig', 1 ], "$why is handed over from step 1" );
        is( $counter->times_counted, 0, "$why: the step before it was not taken" );
    }
};

subtest 'an index that is a dualvar copied from a tied variable' => sub {

    # Before 5.18, only private flags say that the copy has a number
    my $is_before_5_18 = $] < 5.018;

    # Perl indexes by the number, which gives 'zero'; the string gives 'one'
    my @cases = (
        {   why               => 'an integer',
            dualvar           => dualvar( 0, '1' ),
            expected_returned => $is_before_5_18 ? [qw(some results)] : ['zero'],
        },
        {   why               => 'not an integer',
            dualvar           => dualvar( 0.5, '1' ),
            expected_returned => [qw(some results)],
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $why               = $case->{why};
        my $expected_returned = $case->{expected_returned};

        tie my $tied, 'Local::RandomWalk::TiedScalar', $case->{dualvar};    ## no critic (ProhibitTies) what the case is about
        my $step = $tied;

        for my $function_name (qw(dig dig_m)) {
            my @returned = $function_named{$function_name}->( [ 'zero', 'one' ], $step );

            is_deeply( \@returned, $expected_returned, "$function_name: $why" );
        }
    }
};

subtest q{the handover is called in the caller's context} => sub {
    plan tests => 6;

    for my $step ( 'no_such_method', undef ) {
        my $which = defined $step ? 'after a method' : 'from step 1';

        my @list = Data::Dig::XS::dig( $order, 'itself', $step );
        is( $handed_over_context, 'list', "list context, $which" );

        my $scalar = Data::Dig::XS::dig( $order, 'itself', $step );
        is( $handed_over_context, 'scalar', "scalar context, $which" );

        Data::Dig::XS::dig( $order, 'itself', $step );
        is( $handed_over_context, 'void', "void context, $which" );
    }
};

subtest q{the caller's $@ after a handover} => sub {
    plan tests => 2;

    # As a method's own eval would
    $answer = sub {
        my $lived = eval { die "an inner error\n" };
        return 'result';
    };

    local $@ = "an earlier error\n";
    Data::Dig::XS::dig( $order, qw(itself no_such_method) );
    is( $@, "an earlier error\n", 'is as it was when the walk returns' );

    $answer = sub { die "dig: step 2\n" };
    my $error = eval { Data::Dig::XS::dig( $order, qw(itself no_such_method) ); 1 } ? 'lived' : $@;
    is( $error, "dig: step 2\n", 'is the error when the handover dies' );
};

subtest 'a method that leaves by last, after a handover' => sub {
    plan tests => 1;

    $answer = sub {
        no warnings 'exiting';
        last WALK;
    };

    my $error = eval {
        WALK: for my $only_once (1)
        {
            Data::Dig::XS::dig( $order, 'no_such_method' );
        }
        1;
    } ? 'left the loop' : $@;

    like( $error, qr/\A Label [ ] not [ ] found [ ] for [ ] "last [ ] WALK"/x, 'dies' );
};

subtest 'steps freed by a method are still there for a stack trace' => sub {
    plan tests => 1;

    my @steps = ( undef, qw(city zip) );

    # Carp copies the arguments of every call it can see, and quotes them in
    # its version's own way
    $answer = sub {
        @steps = ();
        my @reuses_freed_memory = map { [$_] } 1 .. 50;
        return Carp::longmess('trace');
    };

    my $trace = Data::Dig::XS::dig( $order, @steps );
    like( $trace, qr/\b city \b \W+ \b zip \b/x, 'the trace shows them' );
};

########################################################################
# housekeeping
########################################################################

package Object::Exercise::Execute   v4.1.0;
use v5.40;

use Carp            qw( croak                       );
use List::Util      qw( first                       );
use Time::HiRes     qw( gettimeofday tv_interval    );
use YAML::XS        qw( Load                        );

use Test::More;

# called by its full name: Test::More has its own is and like

require Test2::Tools::Compare;

########################################################################
# package variables
########################################################################

our @CARP_NOT   = ( __PACKAGE__ );

my @defaultz =
qw
(
    benchmark   0
    break       0
    counter     0
    regex       0

    debug       0
    verbose     0

    continue    1
    finish      1

    export      exercise
);

my %globalz     = @defaultz;

########################################################################
# flag settings
########################################################################

# extract_flags( $listref ): the flags at the head of @$listref, as a
# list of name => value pairs, spliced off the list.  The head ends at
# the first reference.  A string shaped like a flag (name, noname,
# name=value) whose name is not a flag is reported as an unknown
# option; any other string is a message, and is printed.

sub extract_flags( $listref )
{
    my %flagz   = ();
    my $count   = 0;

    for my $item ( @$listref )
    {
        ref $item
        and last;

        ++$count;

        my ( $negate, $name, $value )
        = $item =~ m{ \A (no)? (\w+) (?: = (.+) )? \z }x;

        if( ! defined $name )
        {
            note $item;
        }
        elsif( exists $globalz{ $name } )
        {
            $flagz{ $name }
            = $negate
            ? ! ( $value // 1 )
            :   ( $value // 1 )
            ;
        }
        else
        {
            diag "Unknown option: '$item'";
        }
    }

    splice @$listref, 0, $count;

    note "Extracted flags:\n", explain \%flagz
    if %flagz && $globalz{ verbose };

    %flagz
}

# import_flags( $listref ): reset the settings to the defaults and the
# flags given to "use Object::Exercise"; returns the name to export.

sub import_flags( $listref )
{
    # the defaults first: the flags are known by them, and the last
    # import deleted export.

    %globalz    = @defaultz;
    %globalz    = ( %globalz, extract_flags $listref );

    delete $globalz{ export }
}

########################################################################
# execute individual tests
########################################################################

# $obj->$execute( $test, $expects_error ): ( $died, $error, \@found ).
# Reports the error (with note when it was expected, else diag) and
# the timing; pass and fail are left to $test_result.  $died is true
# for any exception, including an object that is false.

my $execute
= sub( $obj, $test, $expects_error = false )
{
    state $step = 0;

    my ( $method, @argz ) = @$test;

    my $found   = [];
    my $died    = false;
    my $error   = '';
    my $t0      = [ gettimeofday ];
    my $t1      = $t0;

    try
    {
        $DB::single = 1 if $globalz{ break };

        $t0     = [ gettimeofday ];
        $found  = [ $obj->$method( @argz ) ];
        $t1     = [ gettimeofday ];
    }
    catch( $err )
    {
        $t1     = [ gettimeofday ];
        $died   = true;
        $error  = $err;

        ref $error
        or chomp $error;
    }

    note 'Instruction: ' . ++$step
    if $globalz{ counter };

    if( $globalz{ benchmark } )
    {
        state $format   = "Benchmark: %0.6f sec\t%s( %s )";

        my $wall        = tv_interval $t0, $t1;

        note sprintf $format => $wall, $method, join ', ' => explain @argz;
    }

    if( $died )
    {
        my $report
        = $expects_error
        ? \&note
        : \&diag
        ;

        $report->( "Error: '$method'\n", explain $error );
    }
    elsif( $globalz{ verbose } )
    {
        note "Clean: '$method'\n", explain $found;
    }

    if( $died && $globalz{ debug } )
    {
        # stop here where the error is visible and the
        # test contents are still in scope.

        $DB::single = 1;
    }

    ( $died, $error, $found )
};

# $user_level(): the frames to add to $Test::Builder::Level so that an
# assertion made by the caller of $user_level is reported at the line
# that called $exercise, not at a line in this module.  The frames
# between are counted, not fixed.

my $user_level
= sub()
{
    for my $depth ( 1 .. 100 )
    {
        my $sub = ( caller $depth )[3]
        // last;

        $sub eq 'Object::Exercise::Execute::exercise'
        and return $depth;
    }

    1
};

# $error_result( $method, $check, $died, $error, $message ): the
# check of { error => CHECK }, applied to the exception; the call must
# have died.  Returns false: an expected error does not stop the plan.

my $error_result
= sub( $method, $check, $died, $error, $message )
{
    # called only by $test_result, which set the level for its own
    # frame: one more frame here

    local $Test::Builder::Level = $Test::Builder::Level + 1;

    my $kind    = reftype( $check ) // '';

    if( ! $died )
    {
        fail "Unexpected success: '$method' (no error)";
    }
    elsif( $check isa Test2::Compare::Base )
    {
        Test2::Tools::Compare::is( $error, $check, $message );
    }
    elsif( 'REGEXP' eq $kind )
    {
        like "$error", $check, $message;
    }
    elsif( 'CODE' eq $kind )
    {
        ok $error->$check, $message;
    }
    elsif( $kind )
    {
        BAIL_OUT "Invalid error check: '$kind'";
    }
    elsif( $globalz{ regex } )
    {
        like "$error", qr{$check}x, $message;
    }
    else
    {
        is "$error", $check, $message;
    }

    false
};

# $obj->$test_result( $test, $expect, $message ): ( $failed, $error ),
# $failed true when the call died and an error was not expected.

my $test_result
= sub( $obj, $test, $expect, $message = '' )
{
    local $Test::Builder::Level = $Test::Builder::Level + $user_level->();

    my $method  = $test->[0];
    my $type    = reftype( $expect ) // '';

    # a Test2 check (float, array { ... }) is a blessed hash: it is
    # known by its class before the hash of { error => CHECK }

    my $is_check    = $expect isa Test2::Compare::Base;

    # undef (or another false value) and { error => CHECK } expect
    # the call to die

    my $expects_error   = ! $expect || ( 'HASH' eq $type && ! $is_check );

    my ( $died, $error, $found )
    = $obj->$execute( $test, $expects_error );

    my $text    = join ' ' => map { $_ // '' } @$found;

    $message    ||= "$method";
    $message    .= " ($error)"
    if $died;

    if( 'CODE' eq $type )
    {
        ok $expect->( $test, $found, $error ), $message;
    }
    elsif( $expect )
    {
        # this may pass if expect is [ undef ] but will
        # report the error text either way.

        if( ! $type && $globalz{ regex } )
        {
            like $text, qr{$expect}x, $message;
        }
        elsif( 'REGEXP' eq $type )
        {
            like $text, $expect, $message;
        }
        elsif( 'ARRAY' eq $type || $is_check )
        {
            Test2::Tools::Compare::is( $found, $expect, $message );
        }
        elsif( 'HASH' eq $type )
        {
            exists $expect->{ error }
            or BAIL_OUT "Invalid expect: a hash without 'error'";

            $died
            = $error_result->
            (
                $method, $expect->{ error }, $died, $error, $message
            );
        }
        else
        {
            BAIL_OUT
            "Invalid expect: '$type'\n"
            . explain( $expect, $found, $message );
        }
    }
    elsif( $died )
    {
        # an explicit undef expects an error.

        pass "Expected error: '$error'";

        $died   = false;
    }
    else
    {
        # the expected error was not raised: a failure.

        fail "Unexpected success: '$method' (no error)";
        diag "Return value:\n", explain $found;
    }

    ( $died, $error )
};

# $obj->$process( @entry ): one entry of the plan: its local flags,
# then the call, with or without an expected value.

my $process
= sub( $obj, @entry )
{
    my %localz  = extract_flags \@entry;

    if( ! @entry )
    {
        diag "Bogus test: contains only local flags\n", explain \%localz;
        return
    }

    local @globalz{ keys %localz } = values %localz;

    # with no expect value the ok check is skipped and the method
    # is only run.

    my ( $failed, $error )
    = @entry > 1
    ? $obj->$test_result( @entry )
    : $obj->$execute( $entry[0] )
    ;

    $failed
    or return;

    $globalz{ continue }
    or die "Error during processing (continue turned off)\n"
    . explain $error;

    return
};

########################################################################
# break up contents of exercise.
########################################################################

# validate_plan( @entryz ): entries are anything that gets run;
# tests are the entries with an expected value.

sub validate_plan( @entryz )
{
    my $entrys  = 0;
    my $tests   = 0;

    for my $fieldz ( @entryz )
    {
        # a non-array entry is refused by exercise, with its value

        ( reftype( $fieldz ) // '' ) eq 'ARRAY'
        or next;

        my $last   = $#$fieldz;

        my $call_i = first { ref $fieldz->[$_] } ( 0 .. $last );

        defined $call_i
        or next;

        ++$entrys;

        # i.e., exists $fieldz->[ 1 + $call_i ]

        $last > $call_i
        and ++$tests;
    }

    $entrys
    or BAIL_OUT 'Bogus exercise: no executable entry', explain \@entryz;

    note "Executing: $entrys entrys ($tests with tests)"
    if $globalz{ verbose };

    return
}

# prepare_tests( $argz ): a single string other than finish/nofinish
# is a YAML plan, replacing @$argz; the leading flags are taken.

sub prepare_tests( $argz )
{
    @$argz
    or croak 'Bogus exercise: no tests on the stack';

    if( 1 == @$argz && ! ref $argz->[0] )
    {
        if( $argz->[0] =~ m{ \A (?: no )? finish \z }x )
        {
            %globalz    = ( %globalz, extract_flags $argz );
            return
        }

        # anything else useful requires multiple
        # entries at this point: the input is YAML.

        my $yaml    = shift @$argz;

        note "Non-ref test: assume YAML\n$yaml";

        my $struct  = undef;

        try
        {
            $struct = Load $yaml;
        }
        catch( $err )
        {
            BAIL_OUT "Invalid YAML: $err";
        }

        ref $struct eq 'ARRAY' && @$struct
        or BAIL_OUT "Invalid YAML: empty content\n" . $yaml;

        @$argz  = @$struct;
    }

    # extract any flags floating at the start and
    # leave the tests in place.

    %globalz    = ( %globalz, extract_flags $argz );

    if( @$argz )
    {
        validate_plan @$argz;
    }
    elsif( $globalz{ finish } )
    {
        croak
        "Bogus plan: no tests and finish is true (missing 'nofinish'?)";
    }

    return
}

########################################################################
# interface pushed into caller via Object::Exercise
########################################################################

sub exercise( $obj, @argz )
{
    prepare_tests \@argz;

    # the list may be empty here if the inputs were only
    # flags (e.g., 'finish', or 'nofinish').

    while( @argz )
    {
        my %flagz   = extract_flags \@argz;

        @globalz{ keys %flagz } = values %flagz;

        @argz
        or last;

        my $entry   = shift @argz;

        ( reftype( $entry ) // '' ) eq 'ARRAY'
        or croak "Bogus test: entry is not an array: '$entry'";

        $obj->$process( @$entry );
    }

    done_testing
    if $globalz{ finish };

    return
}

# keep require happy
1
__END__

use strict;
use warnings;

# What dig and dig_m share: checking the steps, stopping, context and
# exceptions. 30-walk-dig.t and 30-walk-dig_m.t each run this script with
# their function's name, so both meet every case here

use Test::More tests => 12;

use Carp qw(confess);
use FindBin ();

use Data::Dig qw(dig dig_m);

use lib "$FindBin::Bin/lib";
use Local::Fixture::Autoloaded;
use Local::Fixture::DiggableRecord;
use Local::Fixture::OwnDig;
use Local::Fixture::Record;
use Local::Test::Dig qw(dig_generic_is dig_generic_dies);
use Local::TestData;

my ($function_name) = @ARGV;
my %function_named  = ( dig => \&dig, dig_m => \&dig_m );
my $function        = defined $function_name && $function_named{$function_name}
    or die "Usage: $0 dig|dig_m\n";

subtest "$function_name(..., undef or reference step, ...) throws" => sub {
    plan tests => 4;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { city => 'Oakland' },
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => 'an undef step',
        start_def          => $order_def,
        steps              => [ 'no_such_method', undef ],
        expected_exception => "$function_name: step 2 is undef",
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => 'an ARRAY reference step',
        start_def          => $order_def,
        steps              => [ 'no_such_method', ['city'] ],
        expected_exception => "$function_name: step 2 is a reference, not a method name, hash key or array index",
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => 'a HASH reference step',
        start_def          => $order_def,
        steps              => [ 'no_such_method', { city => 1 } ],
        expected_exception => "$function_name: step 2 is a reference, not a method name, hash key or array index",
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => 'a reference step, even when the start is undef',
        start_def          => undef,
        steps              => [ 'no_such_method', ['city'] ],
        expected_exception => "$function_name: step 2 is a reference, not a method name, hash key or array index",
    );
};

subtest "$function_name(undef or lone start, ...) returns" => sub {
    plan tests => 3;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { city => 'Oakland' },
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'an undef start returns nothing',
        start_def         => undef,
        steps             => ['city'],
        expected_returned => [],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'no steps returns the start',
        start_def         => $order_def,
        steps             => [],
        expected_returned => [$order_def],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'no steps and a false start returns the start',
        start_def         => 0,
        steps             => [],
        expected_returned => [0],
    );
};

subtest "$function_name(false start, ...) throws" => sub {
    plan tests => 2;

    my $test_data = Local::TestData->new;

    # Perl's own message for 0->city, as the Perl running the tests words it
    my $expected_perl_error = eval { 0->city; 1 } ? 'no error' : $@;
    $expected_perl_error =~ s/[ ]at[ ].+[ ]line[ ]\d+[.]\n\z//x;

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => 'a start of 0 is not a stop, and the first step is taken',
        start_def          => 0,
        steps              => ['city'],
        expected_exception => "$function_name: step 1, 'city': $expected_perl_error",
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => q{a start of '' is not a stop, and the first step is taken},
        start_def          => '',
        steps              => ['city'],
        expected_exception => qq{$function_name: step 1, 'city': Can't call method "city" without a package or object reference},
    );
};

subtest "$function_name(..., false value part-way, ...) returns" => sub {
    plan tests => 3;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { city => 0, name => undef },
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'undef part-way returns nothing',
        start_def         => $order_def,
        steps             => [qw(name length)],
        expected_returned => [],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a false last step is returned',
        start_def         => $order_def,
        steps             => ['city'],
        expected_returned => [0],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'an undef last step is returned',
        start_def         => $order_def,
        steps             => ['name'],
        expected_returned => [undef],
    );
};

subtest "$function_name(..., false value part-way, ...) throws" => sub {
    plan tests => 1;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => '' },
    );

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => q{'' part-way is not a stop, and the next step is taken},
        start_def          => $order_def,
        steps              => [qw(customer address)],
        expected_exception =>
            qq{$function_name: step 2, 'address': Can't call method "address" without a package or object reference},
    );
};

subtest "$function_name(..., 0 part-way, ...) throws" => sub {
    plan tests => 1;

    my $test_data = Local::TestData->new;

    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { city => 0 },
    );

    # Perl's own message for 0->address, as the Perl running the tests words it
    my $expected_perl_error = eval { 0->address; 1 } ? 'no error' : $@;
    $expected_perl_error =~ s/[ ]at[ ].+[ ]line[ ]\d+[.]\n\z//x;

    dig_generic_dies(
        test_data          => $test_data,
        function_name      => $function_name,
        why                => '0 part-way is not a stop, and the next step is taken',
        start_def          => $order_def,
        steps              => [qw(city address)],
        expected_exception => "$function_name: step 2, 'address': $expected_perl_error",
    );
};

subtest "$function_name(...) in each context" => sub {
    plan tests => 8;

    my $test_data = Local::TestData->new;

    my $tagged_order_def = $test_data->define_object(
        name  => 'tagged_order',
        class => 'Local::Fixture::Record',
        new   => { tags => [qw(new paid)] },
    );

    my $empty_order_def = $test_data->define_object(
        name  => 'empty_order',
        class => 'Local::Fixture::Record',
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a last step that returns a list, in list context',
        start_def         => $tagged_order_def,
        steps             => ['tags'],
        return_context    => 'list',
        expected_returned => [qw(new paid)],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a last step that returns a list, in scalar context',
        start_def         => $tagged_order_def,
        steps             => ['tags'],
        return_context    => 'scalar',
        expected_returned => 2,
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a stop gives an empty list in list context',
        start_def         => $empty_order_def,
        steps             => [qw(customer city)],
        return_context    => 'list',
        expected_returned => [],
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a stop gives undef in scalar context',
        start_def         => $empty_order_def,
        steps             => [qw(customer city)],
        return_context    => 'scalar',
        expected_returned => undef,
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'an undef start gives undef in scalar context',
        start_def         => undef,
        steps             => ['city'],
        return_context    => 'scalar',
        expected_returned => undef,
    );

    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => 'a step before the last runs in scalar context',
        start_def         => $empty_order_def,
        steps             => [qw(note_context last_context)],
        return_context    => 'list',
        expected_returned => ['scalar'],
    );

    # The last step's context shows only on the record afterwards
    my $list_order = Local::Fixture::Record->new;
    my @list       = $function->( $list_order, 'note_context' );
    is( $list_order->last_context, 'list', 'the last step runs in list context' );

    my $void_order = Local::Fixture::Record->new;
    $function->( $void_order, 'note_context' );
    is( $void_order->last_context, 'void', 'the last step runs in void context' );
};

subtest "$function_name(...) when a step throws" => sub {
    plan tests => 7;

    my $order = Local::Fixture::Record->new;

    my $string_error = eval { $function->( $order, 'fail_with_string' ); 1 } ? 'lived' : $@;
    is( $string_error, "failed in a method\n", q{a method's string exception is rethrown untouched} );

    my $exception = eval { $function->( $order, 'fail_with_object' ); 1 } ? 'lived' : $@;
    isa_ok( $exception, 'Local::Fixture::Record', q{a method's exception object} );
    is( $exception->name, 'an exception object', 'the exception object is rethrown untouched' );

    is( $function->( Local::Fixture::Autoloaded->new, 'anything' ), 'autoloaded anything', 'a method from AUTOLOAD is called' );

    # Older Carp ends a croak without a period, and, depending on its
    # version, may add the last filehandle read
    my $missing_method
        = qq{$function_name: step 1, 'missing': Can't locate object method "missing" via package "Local::Fixture::Record"};

    my $line                 = __LINE__ + 1;
    my $missing_method_error = eval { $function->( $order, q{missing} ); 1 } ? q{lived} : $@;
    my $at_line              = qr{ [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] $line }x;
    like(
        $missing_method_error,
        qr{ \A \Q$missing_method\E $at_line \.? \n \z }x,
        q{Perl's own error is croaked from the caller's line}
    );

    # Perl adds the last filehandle read to its own message, which is removed
    open my $fh, '<', \"one line\n" or die "Can't open an in-memory file: $!";
    my $read_line = <$fh>;
    $line = __LINE__ + 1;
    my $error = eval { $function->( $order, q{missing} ); 1 } ? q{lived} : $@;
    close $fh or die "Can't close an in-memory file: $!";

    $at_line = qr{ [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] $line }x;
    my $last_read = qr{ , [ ] <\$fh> [ ] line [ ] 1 }x;
    like(
        $error,
        qr{ \A \Q$missing_method\E $at_line $last_read? \.? \n \z }x,
        q{Perl's own error is croaked from the caller's line after a read from a filehandle}
    );

    is( $function->( $order, 'nothing' ), undef, 'a method that returns nothing gives undef in scalar context' );
};

subtest "$function_name(...) when a method croaks or carps" => sub {
    plan tests => 3;

    my $order = Local::Fixture::Record->new;

    # As from a direct call: no step named, and the line that called the
    # function. Older Carp ends without a period
    my $line       = __LINE__ + 1;
    my $last_error = eval { $function->( $order, 'fail_with_croak' ); 1 } ? 'lived' : $@;
    like(
        $last_error,
        qr{ \A \Qcroaked in a method at ${\__FILE__} line $line\E \.? \n \z }x,
        q{the last step's croak is rethrown untouched, from the caller's line}
    );

    $line = __LINE__ + 1;
    my $earlier_error = eval { $function->( $order, qw(fail_with_croak city) ); 1 } ? 'lived' : $@;
    like(
        $earlier_error,
        qr{ \A \Qcroaked in a method at ${\__FILE__} line $line\E \.? \n \z }x,
        q{an earlier step's croak is rethrown untouched, from the caller's line}
    );

    my @warnings;

    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $line = __LINE__ + 1;
        $function->( $order, 'warn_with_carp' );
    }

    like(
        join( '', @warnings ),
        qr{ \A \Qcarped in a method at ${\__FILE__} line $line\E \.? \n \z }x,
        q{a carp warns from the caller's line}
    );
};

subtest "$function_name(...) when a method runs last, next or redo, in the caller's loop" => sub {
    # Each pass, then what the call returned if the pass got that far
    my @left_loop   = ('pass 1');
    my @every_pass  = ( 'pass 1', 'pass 2' );
    my @redone_pass = ( 'pass 1', 'pass 1', 'Oakland', 'pass 2', 'Oakland' );

    my @cases = (
        {   test_name    => 'last in the first step',
            steps        => [qw(leave_loop city)],
            expected_log => \@left_loop,
        },
        {   test_name    => 'last in a middle step',
            steps        => [qw(customer leave_loop city)],
            expected_log => \@left_loop,
        },
        {   test_name    => 'last in the last step',
            steps        => [qw(customer leave_loop)],
            expected_log => \@left_loop,
        },
        {   test_name    => 'last with a label',
            steps        => [qw(leave_labeled_loop city)],
            expected_log => \@left_loop,
        },
        {   test_name    => 'next in the first step',
            steps        => [qw(start_next_pass city)],
            expected_log => \@every_pass,
        },
        {   test_name    => 'next in a middle step',
            steps        => [qw(customer start_next_pass city)],
            expected_log => \@every_pass,
        },
        {   test_name    => 'next in the last step',
            steps        => [qw(customer start_next_pass)],
            expected_log => \@every_pass,
        },
        {   test_name    => 'redo, which runs pass 1 again',
            steps        => [qw(redo_pass_once city)],
            expected_log => \@redone_pass,
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $test_name    = delete $case->{test_name}    or confess 'test_name is required';
        my $steps        = delete $case->{steps}        or confess 'steps is required';
        my $expected_log = delete $case->{expected_log} or confess 'expected_log is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

    SKIP: {
            skip "$test_name: with Data::Dig::XS, it dies", 1 if Data::Dig->backend eq 'XS';

            my $order = Local::Fixture::Record->new(
                city     => 'Oakland',
                customer => Local::Fixture::Record->new( city => 'Berkeley' ),
            );

            my @log;

        CALLERS_LOOP:
            for my $pass ( 1, 2 ) {
                push @log, "pass $pass";

                my $returned = $function->( $order, @$steps );

                push @log, $returned;
            }

            is_deeply( \@log, $expected_log, $test_name );
        }
    }
};

subtest "$function_name(...) through an object with its own dig method" => sub {
    plan tests => 1;

    my $test_data = Local::TestData->new;

    my $address_def = $test_data->define_object(
        name  => 'address',
        class => 'Local::Fixture::Record',
        new   => { city => 'Oakland' },
    );
    my $customer_def = $test_data->define_object(
        name  => 'customer',
        class => 'Local::Fixture::OwnDig',
        new   => { address => $address_def },
    );
    my $order_def = $test_data->define_object(
        name  => 'order',
        class => 'Local::Fixture::Record',
        new   => { customer => $customer_def },
    );

    # Ruby's dig would hand the customer the rest of the steps (#40)
    dig_generic_is(
        test_data         => $test_data,
        function_name     => $function_name,
        why               => q{the object's own dig is not called},
        start_def         => $order_def,
        steps             => [qw(customer address city)],
        expected_returned => ['Oakland'],
    );
};

subtest "\$object->$function_name(...)" => sub {
    plan tests => 1;

    my $order = Local::Fixture::DiggableRecord->new( customer => Local::Fixture::Record->new( city => 'Oakland' ) );

    is( $order->$function_name(qw(customer city)), 'Oakland', "$function_name works as a method once imported into a class" );
};

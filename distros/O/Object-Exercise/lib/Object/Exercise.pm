########################################################################
# housekeeping
########################################################################

package Object::Exercise    v4.1.0;
use v5.40;

use Symbol  qw( qualify_to_ref );

use Object::Exercise::Execute;

########################################################################
# subroutines
########################################################################

sub import( $class, @argz )
{
    state $handler  = \&Object::Exercise::Execute::exercise;

    my $caller  = caller;
    my $export  = Object::Exercise::Execute::import_flags \@argz;

    # install the handler as scalar ref not a sub ref so that
    # they get $exercise as a subref.

    *{ qualify_to_ref $export => $caller } = \$handler;

    return
}

# keep require happy
1
__END__

=head1 NAME

Object::Exercise - Run a list of method calls as tests, data-driven.

=head1 SYNOPSIS

    use v5.40;
    use Test::More;             # or Test2::V0
    use Object::Exercise;

    package Counter
    {
        sub new( $class, $start = 0 )
        {
            bless { count => $start }, $class
        }

        sub add( $self, $amount )
        {
            $amount =~ m{ \A -? [0-9]+ \z }x
            or die "Not a number: '$amount'\n";

            $self->{ count } += $amount
        }

        sub value( $self )
        {
            $self->{ count }
        }

        sub clear( $self )
        {
            $self->{ count } = 0;
            return
        }
    }

    package main;

    Counter->new( 10 )->$exercise
    (
        [ [ add => 5 ], [ 15 ] ]                    # return is ( 15 )
      , [ [ 'value' ], [ 15 ], 'value after add' ]  # with a test name
      , [ [ add => 'x' ], undef ]                   # this call must die
      , [                                           # ... with this error
            [ add => 'y' ]
          , { error => qr{ \A Not [ ] a [ ] number }x }
        ]
      , 'Clearing the counter.'                     # a message
      , [ [ 'clear' ] ]                             # run only, no test
      , [ [ 'value' ], qr{ \A 0 \z }x ]             # return matches
      , [
            [ 'value' ]
          , sub( $test, $found, $error ) { 0 == $found->[0] }
          , 'value is zero'
        ]
    );

    # $exercise calls done_testing when the plan is done.

=head1 DESCRIPTION

Object::Exercise turns a list of method calls, each with the value it
should return, into tests.  The list is data: adding a test means
adding a row, not writing code.

C<use Object::Exercise> installs C<$exercise> in the caller's package:
a code reference called as a method.  Its invocant is the object (or
class) to exercise; its arguments are the plan:

    $object->$exercise( @plan );

The plan is a list of entries, flags and messages:

=over 4

=item * An B<entry> is an array reference: one method call, optionally
with the value it should return and a test name.

=item * A B<flag> is a string such as C<verbose> or C<nocontinue> that
changes how the following entries are run.

=item * A B<message> is any other string; it is printed with C<note>,
so the output shows where the plan is.

=back

Each call is made in list context inside C<try>/C<catch>.  An entry
with an expected value is one test; an entry without one is only run.
When the plan is done C<$exercise> calls C<done_testing>, unless the
C<nofinish> flag is set (L</PLANS>).

The tests are reported through Test::More, which is built on Test2:
C<$exercise> can be used in a test file that uses Test::More or
Test2::V0, and its tests are counted with the file's own.  Returns
are compared with Test2's C<is>, so an expected value can hold Test2
checks such as C<float> with a tolerance (L</EXPECTED VALUES>).  A
failing test is reported at the line of the test file that called
C<$exercise>.

=head1 EXERCISING OBJECTS

A test file for a class repeats one pattern for every method call:
make the call, catch an exception, compare the return.  Only the
method, its arguments and the expected result change from call to
call.

=head2 By hand, with eval

With C<eval>, the error is in the global C<$@>, and C<eval> returns
undef both when the call died and when it returned undef:

    my $counter = Counter->new( 10 );

    if( defined( my $sum = eval { $counter->add( 5 ) } ) )
    {
        is $sum, 15, 'add 5';
    }
    elsif( $@ )
    {
        fail "add 5 died: $@";
    }
    else
    {
        fail 'add 5 returned undef';
    }

    eval { $counter->add( 'x' ) };

    if( $@ )
    {
        pass "add x died: $@";
    }
    else
    {
        fail 'add x did not die';
    }

=head2 By hand, with try/catch

The same tests with C<try>/C<catch> (Perl v5.40).  The success code
runs only when the call returned; the C<catch> block runs only when
it died, with the exception in its own lexical, C<$err>:

    my $counter = Counter->new( 10 );

    try
    {
        is $counter->add( 5 ), 15, 'add 5';
    }
    catch( $err )
    {
        fail "add 5 died: $err";
    }

    try
    {
        $counter->add( 'x' );

        fail 'add x did not die';
    }
    catch( $err )
    {
        pass "add x died: $err";
    }

=head2 Why a lexical $err

C<$@> is one global variable.  Any code that runs between the end of
the C<eval> and the test of C<$@> can overwrite it: a helper that
uses C<eval> itself, a C<DESTROY> method, a C<$SIG{__DIE__}> handler.
A successful C<eval> sets C<$@> to C<''>, so the error is lost and
the test passes or fails for the wrong reason:

    sub log_step( $what )
    {
        # a helper that happens to use eval: it succeeds,
        # and sets $@ to ''

        my $when = eval { scalar localtime };

        note "$what at $when";
    }

    eval { $counter->add( 'x' ) };

    log_step( 'add x' );

    ok $@, 'add x died';                # fails: $@ is now ''

C<catch( $err )> copies the exception into a lexical that belongs to
the C<catch> block.  Nothing outside the block can change it, so the
same helper is harmless:

    try
    {
        $counter->add( 'x' );
    }
    catch( $err )
    {
        log_step( 'add x' );

        ok $err, 'add x died';          # passes: $err is unchanged
    }

C<try>/C<catch> also decides by whether the call died, not by the
truth of the exception: C<if( $@ )> takes an exception object that is
false in boolean context for a success, and C<catch> does not.

=head2 As a plan

Object::Exercise runs each call inside C<try>/C<catch> as above, so
the test file holds only what changes, one entry per call:

    Counter->new( 10 )->$exercise
    (
        [ [ add => 5   ], [ 15 ] ]
      , [ [ add => 'x' ], undef  ]
    );

=head1 ENTRIES

=head2 Run-only entries

An entry holding only the call runs it; its return is not checked:

    [ [ method => @args ] ]

    [ [ 'clear' ] ]

The call is still made in list context.  An exception from it is
reported with C<diag>, and with C<nocontinue> it stops the plan
(L</continue>).

The call is always the first array reference in the entry.  A string
before it is a local flag (L</Local flags>).  An entry with no array
reference, such as C<[ 'clear' ]>, makes no call: the string is
read as a flag, so it is reported as an unknown option and the entry
as holding only flags.

=head2 Test entries

An entry with an expected value after the call is a test:

    [ [ method => @args ], EXPECT ]
    [ [ method => @args ], EXPECT, 'test name' ]

The call is

    my $found = [ $object->$method( @args ) ];

and C<$found> is compared with EXPECT (L</EXPECTED VALUES>).  The
return is always taken in list context and kept as an array
reference, so a method returning an array reference is expected as
one:

    [ [ 'as_list' ], [ 1, 2, 3 ] ]      # returns ( 1, 2, 3 )
    [ [ 'as_ref'  ], [ [ 1, 2, 3 ] ] ]  # returns [ 1, 2, 3 ]
    [ [ 'as_hash' ], [ { a => 1 } ] ]   # returns { a => 1 }

=head2 The test name

The test name is the message given in the entry, else the method
name.  When the call died, the error is appended in parentheses.
For C<Counter-E<gt>new( 10 )>:

    [ [ 'value' ], [ 10 ], 'value at start' ]
  , [ [ 'value' ], [ 10 ] ]
  , [ [ add => 'x' ], [ 10 ] ]

gives:

    ok 1 - value at start
    ok 2 - value
    not ok 3 - add (Not a number: 'x')

A failing test is reported at the line in the test file that called
C<$exercise>, not at a line in Object::Exercise.  With the entries
above passed to C<Counter-E<gt>new( 10 )-E<gt>$exercise> on line 34 of
F<t/counter.t>:

    # Failed test 'add (Not a number: 'x')'
    # at t/counter.t line 34.

=head2 Calling a code reference

The method may be a code reference.  It is called as a method, with
the object as its first argument, so a test can run a helper on the
object:

    my $double
    = sub( $counter )
    {
        $counter->add( $counter->value )
    };

    [ [ $double ], [ 20 ], 'double the count' ]

Give such an entry a test name: the default name is the code
reference itself (C<CODE(0x...)>).

=head1 EXPECTED VALUES

=over 4

=item an array reference

The return list is compared with Test2's C<is>
(L<Test2::Tools::Compare>):

    [ [ add => 5 ], [ 15 ] ]

C<[ undef ]> expects a single undef; C<[]> expects an empty list.
For plain values the verdict is the one C<is_deeply> gives: C<"1.0">
is not C<1>, undef is not C<''>, and a blessed hash equals a plain
hash with the same contents.

The list can hold Test2 checks, imported into the test file from
Test2::V0.  C<float> compares a number within a tolerance:

    use Test2::V0;
    use Object::Exercise;

    my $third
    = sub( $counter )
    {
        $counter->value / 3
    };

    Counter->new( 10 )->$exercise
    (
        [ [ $third ], [ float( 3.3333, tolerance => 1e-4 ) ], 'a third' ]
      , [ [ $third ], [ float( 3.33, tolerance => 1e-4 ) ], 'too far' ]
    );

    ok 1 - a third
    not ok 2 - too far
    # +------+------------------+----+-----------------+-----+
    # | PATH | GOT              | OP | CHECK           | LNs |
    # +------+------------------+----+-----------------+-----+
    # | [0]  | 3.33333333333333 | == | 3.33 +/- 0.0001 | 42  |
    # +------+------------------+----+-----------------+-----+

C<LNs> is the line of the test file where the check was written.

=item a Test2 check

A check built by Test2 (C<array>, C<bag>, C<hash>, C<object>, ...)
is compared with the return list, as an array reference:

    [ [ 'value' ], array { item match qr{ \A [0-9]+ \z }x; end } ]

=item a regex

The return list, joined on single spaces, must match:

    [ [ 'value' ], qr{ \A 15 \z }x ]

=item a string, with the C<regex> flag

The string is compiled as C<qr{STRING}x>.  This is for plans read
from YAML, which cannot hold a regex:

    [ regex => [ 'value' ], '\A 15 \z' ]

Without the C<regex> flag a string is not a valid expected value
(below).

=item a code reference

It is called with the entry's call (the array reference: method and
arguments), the return list (an array reference) and the error (''
when the call did not die).  The test passes when it returns true:

    [
        [ add => 5 ]
      , sub( $test, $found, $error ) { $found->[0] > 10 }
    ]

The error is the exception as it was raised: text (chomped) or an
object, so a code reference can test an exception object's class or
fields.

=item undef (or another false value)

The call must die, with any error.  An exception passes as
C<Expected error: ...>; a call that returns fails as C<Unexpected
success>, with its return shown in a C<diag>:

    [ [ add => 'x' ], undef ]

=item { error => CHECK }

The call must die, and CHECK is applied to the exception instead of
the return: a regex, a string, a string under the C<regex> flag, or a
code reference given the exception.  A call that returns fails as
C<Unexpected success>.  The test name is the message or method, with
the error appended, as for any call that died.  Each form, with what
passes and what fails: L</Checking the exception>.

    [ [ add => 'x' ], { error => qr{ \A Not [ ] a [ ] number }x } ]

=back

Any other expected value is a fault in the plan, and stops the test
file with C<BAIL_OUT> naming it: a hash reference without C<error>, an
error CHECK that is not one of the three above, a string without the
C<regex> flag.

=head2 Checking the exception

C<{ error =E<gt> CHECK }> passes when the call dies and CHECK accepts
the exception.  The examples use C<Counter> from the SYNOPSIS, whose
C<add> dies with C<"Not a number: '$amount'\n">, and two more
methods: one that dies with an object, one that dies with a message
that has no newline:

    package Counter::Error
    {
        sub new( $class, %fieldz )
        {
            bless { %fieldz }, $class
        }

        sub code( $self )
        {
            $self->{ code }
        }
    }

    package Counter
    {
        sub limit( $self, $max )
        {
            $self->{ count } <= $max
            or die Counter::Error->new( code => 'OVER', max => $max );

            $self->{ count }
        }

        sub sub_one( $self )
        {
            $self->{ count } > 0
            or die "Count is zero";

            --$self->{ count }
        }
    }

=over 4

=item A regex

The exception, as text, must match:

    [ [ add => 'x' ], { error => qr{ \A Not [ ] a [ ] number }x } ]

    ok 1 - add (Not a number: 'x')

When it does not, the test fails with C<like>'s report:

    [ [ add => 'x' ], { error => qr{ \A Too [ ] big }x } ]

    not ok 2 - add (Not a number: 'x')
    #                   'Not a number: 'x''
    #     doesn't match '(?^ux: \A Too [ ] big )'

=item A string

The exception, as text, must be the same string.  A text exception
is chomped, so a C<die> message ending in C<"\n"> compares with the
message alone:

    [ [ add => 'x' ], { error => "Not a number: 'x'" } ]

    ok 3 - add (Not a number: 'x')

A C<die> message without C<"\n"> has C<at FILE line N.> appended by
Perl, so an exact string does not match it; use a regex:

    [ [ 'sub_one' ], { error => 'Count is zero' } ]

    not ok 8 - sub_one (Count is zero at t/counter.t line 59.)
    #          got: 'Count is zero at t/counter.t line 59.'
    #     expected: 'Count is zero'

    [ [ 'sub_one' ], { error => qr{ \A Count [ ] is [ ] zero }x } ]

    ok 9 - sub_one (Count is zero at t/counter.t line 59.)

(The file and line are those of the C<die>.)

=item A string, with the regex flag

Under the C<regex> flag the string is compiled as C<qr{STRING}x>.  This
is the form a YAML plan uses, since YAML cannot hold a regex:

    [ regex => [ add => 'x' ], { error => '\A Not [ ] a [ ] number' } ]

    ok 4 - add (Not a number: 'x')

    # in YAML:
    - - regex
      - - add
        - x
      - error: \A Not [ ] a [ ] number

=item A code reference

It is called with one argument, the exception as it was raised, and
the test passes when it returns true.  (A code reference given as the
expected value itself, not under C<error>, gets three: the call, the
return and the error.)  This is the form for exception objects: it
can test the class, or call the object's methods:

    [
        [ limit => 5 ]
      , { error => sub( $err ) { $err isa Counter::Error } }
    ]

    ok 5 - limit (Counter::Error=HASH(0x55a3304df518))

    [
        [ limit => 5 ]
      , { error => sub( $err ) { 'OVER' eq $err->code } }
      , 'limit 5: code OVER'
    ]

    ok 6 - limit 5: code OVER (Counter::Error=HASH(0x55a3305a2e10))

A regex or a string compares an object as text: its C<""> overload,
or C<Counter::Error=HASH(0x...)>.  Without an overload that names
the error, a regex fails:

    [ [ limit => 5 ], { error => qr{ OVER }x } ]

    not ok 7 - limit (Counter::Error=HASH(0x55a3304d4d48))

=item A Test2 check

A check built by Test2 is compared with the exception as it was
raised.  C<object> tests an exception object through its methods,
with Test2's report of what differed when it fails:

    use Test2::V0;

    [ [ limit => 5 ], { error => object { call code => 'OVER' } } ]

    ok 4 - limit (Counter::Error=HASH(0x556cba26a290))

=back

Whatever the CHECK, a call that returns fails:

    [ [ 'value' ], { error => qr{ zero }x } ]

    not ok 10 - Unexpected success: 'value' (no error)

The error the entry expects is printed with C<note>, so a quiet
C<prove> shows only the verdict (L</EXCEPTIONS>).

=head1 EXCEPTIONS

Each call runs inside C<try>/C<catch>.  Any exception counts as an
error, including an exception object that is false in boolean
context.  Text is chomped; an object is kept as it is.

An error is printed as C<Error: 'METHOD'> and the exception: with
C<note> when the entry expects it (C<undef> or C<{ error =E<gt> CHECK
}>), else with C<diag>, so only the unexpected ones show in a quiet
C<prove>.  The error is also appended to the test name and given to a
code reference as its third argument.

Whether it fails the test depends on the expected value: C<undef>
expects any error, C<{ error =E<gt> CHECK }> a particular one;
anything else is compared with the (empty) return and normally fails.

An error that was not expected stops the plan when C<nocontinue> is
set (L</continue>).  An error the entry expected never stops it, even
when its CHECK fails: that is a failed test, not an unexpected
exception.

=head1 FLAGS

A flag is a word, optionally negated with C<no> or given a value:

    verbose         # on
    noverbose       # off
    verbose=0       # off
    export=check    # a value

Flags are given in three places:

=over 4

=item C<use Object::Exercise qw( FLAG ... )>

Sets the starting value of each flag for the file.  Each C<use>
starts again from the defaults.

=item In the plan, between entries

Sets the flag for the following entries, and for later plans run by
C<$exercise> in the same file.

=item Inside an entry, before the call

Sets the flag for that entry only (L</Local flags>).

=back

A string shaped like a flag whose name is not a flag (C<verbos>,
C<nocontinu>) is reported with C<diag> as C<Unknown option>.  Any
other string is a message, printed with C<note>.  A flag is the
whole string: C<'verbose output follows'> is a message, not the
C<verbose> flag.

=head2 The flags

=over 4

=item benchmark (default off)

Prints the wall-clock time of each call, from Time::HiRes:

    # Benchmark: 0.000003 sec	add( 5 )

=item break (default off)

Sets C<$DB::single> before each call: run under C<perl -d>, the
debugger stops just before the method is called (L</DEBUGGING>).

=item continue (default on)

With C<nocontinue>, a call that dies when no error was expected stops
the plan: C<$exercise> dies with C<Error during processing (continue
turned off)> and the exception.  A success, a failed comparison or an
expected error does not stop it.  Use it where a failed setup step
makes the rest of the plan meaningless.

=item counter (default off)

Prints C<Instruction: N> after each call, counting the calls made
in the file from 1.

=item debug (default off)

Sets C<$DB::single> after a call that died: under C<perl -d> the
debugger stops with the call and its error in scope
(L</DEBUGGING>).

=item export=NAME (default C<exercise>)

On the C<use> line only: the name of the variable installed, so
C<qw( export=check )> installs C<$check>.

=item finish (default on)

Calls C<done_testing> when the plan is done.  C<nofinish> leaves it to
the caller, for a test file that runs several plans (L</PLANS>).

=item regex (default off)

Takes a string expected value as a regex (L</EXPECTED VALUES>).

=item verbose (default off)

Prints each successful call's return (C<Clean: 'METHOD'>), the flags
as they are read, and the size of the plan.

=back

=head2 Local flags

Strings at the start of an entry, before the call, are flags for that
entry only:

    [ verbose => [ add => 5 ], [ 15 ] ]     # this entry only
    [ regex   => [ 'value' ], '\A 15 \z' ]

After the entry the flags are as they were.

=head1 PLANS

=head2 Several plans in one file

With C<nofinish>, C<$exercise> runs a plan and returns without
C<done_testing>; a last call with C<finish> runs it:

    my $counter = Counter->new;

    $counter->$exercise( 'nofinish' );

    $counter->$exercise( @setup );
    $counter->$exercise( @checks ) for 1 .. 3;

    $counter->$exercise( 'finish' );    # done_testing

The same holds for plans on different objects: the tests are counted
once, by the last call.

=head2 A plan in YAML

A single string that is not C<finish> or C<nofinish> is read as YAML
(YAML::XS), and must hold a list of the plan's items.  This keeps a
plan in a data file or after C<__DATA__>:

    my $yaml    = do { local $/; <DATA> };

    Counter->new( 10 )->$exercise( $yaml );

    __DATA__
    ---
    - - - add
        - 5
      - - 15
    - Clearing the counter.
    - - - clear
    - - regex
      - - value
      - \A 0 \z
    - - regex
      - - add
        - x
      - error: \A Not [ ] a [ ] number

The YAML is printed with C<note> before the plan runs.  YAML has no
regex and no code reference: use the C<regex> flag with a string, as
in the last two entries.

=head2 Refused plans

These stop with C<croak> or C<BAIL_OUT>, naming the fault:

=over 4

=item * C<$exercise> with no arguments: C<Bogus exercise: no tests on
the stack>.

=item * Only flags, with C<finish> on: C<Bogus plan: no tests and
finish is true (missing 'nofinish'?)>.

=item * No entry with a call in it: C<Bogus exercise: no executable
entry> (BAIL_OUT).

=item * An item that is a reference but not an array reference:
C<Bogus test: entry is not an array>.

=item * An entry holding only flags: C<Bogus test: contains only local
flags> (a C<diag>; the plan goes on).

=item * Invalid YAML, or YAML that is not a list (BAIL_OUT).

=item * An expected value that is not valid, such as a hash reference
without C<error> (BAIL_OUT; L</EXPECTED VALUES>).

=back

=head1 CALLING FORMS

C<$exercise> is a code reference.  The invocant may be an object, a
class name, or the first argument of a plain call:

    $counter->$exercise( @plan );
    Counter->$exercise( @plan );            # class methods
    $exercise->( $counter, @plan );

=head1 DEBUGGING

Run the test under the debugger with C<break> or C<debug> set:

    $ perl -d -Ilib t/counter.t

=over 4

=item break

Stops in Object::Exercise::Execute just before each call; C<s> steps
into the method.  Set C<break> for one entry to stop only there:

    [ break => [ add => 'x' ], undef ]

=item debug

Stops after a call that died, with C<$method>, C<@argz> and C<$error>
in scope:

    DB<1> x $error

=back

Outside the debugger C<$DB::single> has no effect, so a plan can keep
these flags.

=head1 SEE ALSO

L<Test::More>, L<Test2::V0>, L<YAML::XS>

=head1 AUTHOR

Steven Lembark <lembark@wrkhors.com>

=head1 COPYRIGHT

Copyright (C) 2007-2026 Steven Lembark.
This code is released under the same terms as Perl v5.22 or any
later version of Perl.

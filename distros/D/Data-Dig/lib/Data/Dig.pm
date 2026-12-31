package Data::Dig;

use strict;
use warnings;

our $VERSION = '1.001';

BEGIN {
    ## no critic (ClassHierarchies::ProhibitExplicitISA Variables::RequireLocalizedPunctuationVars)

    our @EXPORT_OK = qw(
        dig
        dig_m
    );

    # Global, and not use parent, which isn't core before 5.10.1
    our @ISA = qw(
        Exporter::Tiny
    );
}

use Carp qw(confess croak);
use Exporter::Tiny 1.000000 ();
use Scalar::Util qw(blessed);

# Carp skips this package when it looks for the line to report, so a method's
# croak or carp names the line that called dig or dig_m, not one in this file
$Carp::Internal{ (__PACKAGE__) }++;    ## no critic (ProhibitPackageVars) the way Carp documents

# An array index: an integer, which may be negative. Matched with /o, which
# compiles it once, so it's as fast as the pattern written out; without /o,
# matching a qr object costs more on each match than calling a sub.
my $ARRAY_INDEX_RE = qr/\A-?[0-9]+\z/;

# A method name that names a package, as in Other::name or, the old way,
# Other'name. Perl calls that package's function, or a CORE:: one, whatever the
# call is made on. No other character does this. Matched with /o, as above.
my $NAMES_A_PACKAGE_RE = qr/::|'/;

# Exporter::Tiny takes an unknown tag, such as a misspelled :all, as an
# option for a subclass, and imports nothing: die instead. Its own tags pass.
sub _exporter_expand_tag {    ## no critic (Subroutines::ProhibitUnusedPrivateSubroutines) called by Exporter::Tiny
    my ( $class, $name, @rest ) = @_;

    my %is_exporter_tiny_tag = map { $_ => 1 } qw(all default lexical);

    if ( !$is_exporter_tiny_tag{$name} ) {
        confess "Unrecognized import tag: $name";
    }

    return $class->SUPER::_exporter_expand_tag( $name, @rest );
}

sub dig {    ## no critic (RequireArgUnpacking) hands @_ on to _dig_generic
    unshift @_, 'dig', 1;
    goto &_dig_generic;
}

sub dig_m {    ## no critic (RequireArgUnpacking) hands @_ on to _dig_generic
    unshift @_, 'dig_m', 1;
    goto &_dig_generic;
}

# Digs through the steps it is given. first_step_number is the first one's number
# in the caller's call, which errors count from: 1, unless Data::Dig::XS took the
# steps before it and handed over the rest. A change to the parameters, or to
# what they mean, needs a new _HANDOVER_VERSION.
#
# Entered by goto from dig and dig_m, in the caller's context, which the last
# step inherits. Perl's own errors from a step itself are croaked from the
# caller's line, naming the step; the rest pass untouched.
#
# Over the complexity limit for now: its error handling could be a sub of its own
sub _dig_generic {    ## no critic (RequireArgUnpacking ProhibitExcessComplexity) shifts off what dig or dig_m added
    my $function_name     = shift;
    my $first_step_number = shift;

    my ( $start, @steps ) = @_;

    my $checked_step_number = $first_step_number - 1;

    for my $step_value (@steps) {
        $checked_step_number++;

        if ( !defined $step_value ) {
            croak "$function_name: step $checked_step_number is undef";
        }

        if ( ref $step_value ) {
            croak "$function_name: step $checked_step_number is a reference, not a method name, hash key or array index";
        }
    }

    return        if !defined $start;
    return $start if !@steps;

    my $is_dig    = $function_name eq 'dig';
    my $wantarray = wantarray;

    # Set as the walk goes, for the error message and the return
    my ( $step_value, $stopped, @result, $error );
    my $step_number = $first_step_number - 1;

    # One eval for the whole walk. The caller's $@ is restored as the block
    # ends; rethrown only after, since before 5.14 a die while $@ is localized
    # can lose the error
    my $lived = do {
        local $@ = '';

        my $walk_lived = eval {
            # Not a for loop: a last, next or redo in a method would act on it,
            # not on the caller's loop. Perl doesn't count a do block as a loop
            do {
                $step_number++;
                $step_value = shift @steps;

                # To Perl a string is a class name, but it may be text from
                # anywhere, so only dig_m takes one, and only as the start
                if ( !ref $start && ( $is_dig || $step_number > 1 ) ) {
                    die "can't dig into a string or number";
                }

                # In dig the start decides, in dig_m the step
                my $is_method_call
                    = $is_dig
                    ? blessed $start
                    : $step_value !~ /$ARRAY_INDEX_RE/o;

                if ( $is_method_call && $step_value =~ /$NAMES_A_PACKAGE_RE/o ) {
                    die "a step can't name a package";
                }

                # Steps before the last, in scalar context by assignment; each
                # result is the next step's start
                if (@steps) {
                    $start = $is_method_call ? $start->$step_value : _step_into_data( $is_dig, $start, $step_value );

                    if ( !defined $start ) {
                        $stopped = 1;
                    }

                } else {
                    @result = _take_last_step( $wantarray, $is_dig, $is_method_call, $start, $step_value );
                }
            } while ( @steps && !$stopped );    ## no critic (ProhibitPostfixControls) see above

            1;
        };

        $error = $@;

        $walk_lived;
    };

    if ( !$lived ) {
        my $at_this_file = qr/
            [ ] at [ ] \Q${\__FILE__}\E [ ] line [ ] \d+
            (?: , [ ] <[^>]*> [ ] (?: line | chunk ) [ ] \d+ )?    # last filehandle read
            \.\n \z
        /x;

        if ( !ref $error && $error =~ s/$at_this_file// ) {
            croak "$function_name: step $step_number, '$step_value': $error";
        }

        die $error;
    }

    return if $stopped;

    return $wantarray ? @result : $result[0];
}

# The last step, in the context _dig_generic was called in. Positional
# parameters, as a hash for named ones would be built on every walk.
sub _take_last_step {
    my ( $wantarray, $is_dig, $is_method_call, $start, $step_value ) = @_;

    return _step_into_data( $is_dig, $start, $step_value ) if !$is_method_call;

    return $start->$step_value if $wantarray;

    return scalar $start->$step_value if defined $wantarray;

    $start->$step_value;

    return;
}

# A step that reads a hash or an array: in dig_m, an integer step on any
# start; in dig, a step on an unblessed reference. Dies without a newline,
# like Perl's own errors, so _dig_generic croaks the message from the
# caller's line, after the function name and step.
sub _step_into_data {
    my ( $is_dig, $start, $step_value ) = @_;

    return $start->[$step_value] if !$is_dig;

    my $ref = ref $start;

    if ( $ref eq 'HASH' ) {
        return $start->{$step_value};
    }

    if ( $ref eq 'ARRAY' ) {
        if ( $step_value !~ /$ARRAY_INDEX_RE/o ) {
            die 'not an array index, and the value is an unblessed ARRAY reference';
        }

        return $start->[$step_value];
    }

    die "can't dig into an unblessed $ref reference";
}

# Data::Dig::XS is used only if it gives the same number
sub _HANDOVER_VERSION {
    return 1;
}

# Which walk dig and dig_m are: XS, Data::Dig::XS's, or PP, the one above
sub _choose_backend {
    my $forced_backend = $ENV{PERL_DATA_DIG_BACKEND};

    my $backend;

    if ( !defined $forced_backend ) {
        $backend = defined _load_xs_error() ? 'PP' : 'XS';

    } elsif ( $forced_backend eq 'PP' ) {
        $backend = 'PP';

    } elsif ( $forced_backend eq 'XS' ) {
        my $error = _load_xs_error();

        if ( defined $error ) {
            die "PERL_DATA_DIG_BACKEND is XS, but $error";
        }

        $backend = 'XS';

    } else {
        die "PERL_DATA_DIG_BACKEND is '$forced_backend', not PP or XS\n";
    }

    return $backend;
}

# Loads Data::Dig::XS, and returns why it can't be used, or undef if it can
sub _load_xs_error {
    my $xs_handover_version;

    # The caller's $@ and __DIE__ handler don't see a failure
    my $error = do {
        local $@ = '';
        local $SIG{__DIE__};    ## no critic (RequireInitializationForLocalVars) undef is no handler

        my $loaded = eval {
            require Data::Dig::XS;
            $xs_handover_version = Data::Dig::XS->handover_version;
            1;
        };

        $loaded ? undef : "Data::Dig::XS can't be loaded: $@";
    };

    my $handover_version = _HANDOVER_VERSION();

    if ( !defined $error && $xs_handover_version != $handover_version ) {
        $error
            = "Data::Dig::XS doesn't work with Data::Dig $VERSION: "
            . "its handover version is $xs_handover_version, not $handover_version\n";
    }

    return $error;
}

# Runs as this file loads, so before anything can import dig or dig_m
{
    my $backend = _choose_backend();

    if ( $backend eq 'XS' ) {
        no warnings 'redefine';

        *dig   = \&Data::Dig::XS::dig;
        *dig_m = \&Data::Dig::XS::dig_m;
    }

    sub backend {
        return $backend;
    }
}

1;

__END__

=head1 NAME

Data::Dig - walk a chain of methods, hash keys and array indexes, stopping at the first undef

=head1 SYNOPSIS

    use Data::Dig qw(dig dig_m);

    my $city = dig( $order, qw(customer address city) ) || 'unknown';

    # instead of
    # my $city = $order
    #     && $order->customer
    #     && $order->customer->address
    #     && $order->customer->address->city
    #     || 'unknown';

    # dig decides what each step is by the object, hash or array it is taken on
    dig( $object,   'method' );    # $object->method
    dig( $hashref,  'key' );       # $hashref->{key}
    dig( $arrayref, 0 );           # $arrayref->[0]

    # dig_m only calls methods and reads array indexes
    dig_m( $object,   'method' );  # $object->method
    dig_m( $hashref,  'key' );     # $hashref->key, which dies
    dig_m( $arrayref, 0 );         # $arrayref->[0]

    # One walk can mix them, and stops at the first undef:
    # $order->items->[0]->options->{color}
    my $color = dig( $order, qw(items 0 options color) );

=head1 DESCRIPTION

Data::Dig provides two functions, C<dig> and C<dig_m>, that walk from a starting
value through a list of steps, each a method call, a hash key or an array
index, and return the last step's result. When the walk meets C<undef> on the
way, it stops and returns nothing. A mistake in the code, such as a misspelled
method, still dies.

=head1 FUNCTIONS

C<dig> and C<dig_m> each take a starting value, C<$start>, and a list of steps,
C<@steps>, which may come from data: C<dig( $obj, @$steps )>. A step on an
object can call any of its methods, so don't take steps from a user unchecked.

Either one also works as a method once imported into a class:
C<$obj-E<gt>dig(qw(a b c))>.

Neither function is exported by default. Ask for them by name, or for both
with C<:all>. If a name clashes with a sub of your own, rename it with
L<Exporter::Tiny>'s C<-as>:

    use Data::Dig dig => { -as => 'dig_into' };

=head2 dig

    my $result = dig( $start, @steps );

Returns the last step's result, or nothing if the walk meets C<undef> before
the last step; see L</Stopping>.

The first step is taken on C<$start>, and each step after it on the result of
the step before. What a step is taken on decides what it does:

=over 4

=item * A B<blessed object>: the step is a method call. A blessed hash is never
read by key.

=item * An unblessed B<hash> reference: the step is a key, even when it looks
like an integer.

=item * An unblessed B<array> reference: the step is an index, which may be
negative. A step that isn't an integer croaks.

=back

Walking never autovivifies.

=head2 dig_m

    my $result = dig_m( $start, @steps );

Returns the last step's result, or nothing if the walk meets C<undef> before
the last step; see L</Stopping>.

The step alone decides what it does, not what it is taken on:

=over 4

=item * An B<integer>, which may be negative: the step is an index. It works on
array references, array-based objects and objects that overload C<@{}>.

=item * B<Anything else>: the step is a method call.

=back

C<$start> may be a class name.

Use C<dig_m> to walk objects, such as ORM rows, where meeting a plain hash is a
mistake: it croaks rather than reading a key.

=head2 Stopping

When C<dig> or C<dig_m> meets C<undef> before the last step, C<$start> included,
it stops and returns nothing: an empty list in list context and C<undef> in
scalar context. An C<undef> from the last step is that step's result, so in list
context it gives C<(undef)>.

Only C<undef> stops the walk. C<0> and C<''> don't, unlike with C<&&>: the next
step is taken on them, and throws.

With no steps, C<$start> is returned, or nothing if it is C<undef>.

=head2 Context

In C<dig> and C<dig_m>, every step before the last runs in scalar context. The
last step runs in the caller's context, so a method that returns a list there
returns all of it.

When building a hash or a list of arguments, force scalar context with
C<scalar>, so a stop gives C<undef> rather than an empty list:

    # Without scalar, an order with no customer gives ( city => 'zip' )
    my %row = (
        city => scalar dig( $order, qw(customer address city) ),
        zip  => scalar dig( $order, qw(customer address zip) ),
    );

=head2 Exceptions

C<dig> and C<dig_m> don't check C<can> first, so C<AUTOLOAD> methods work.

An error from the step itself, such as a missing method or the wrong kind of
reference, is rethrown from the caller's line, naming the step and its number,
counting from 1:

    # My::Customer has no address method
    dig( $order, qw(customer address city) );

    # dig: step 2, 'address': Can't locate object method "address" via package "My::Customer" at order.pl line 12.

An error from inside the code a step runs, such as a C<die> in a method, is
rethrown untouched, exception objects included.

=head1 METHODS

=head2 backend

    my $backend = Data::Dig->backend;

Returns which version of C<dig> and C<dig_m> is in use: C<PP> for the pure-Perl
version, or C<XS> for L<Data::Dig::XS>.

=head1 FASTER WALKS WITH XS

Data::Dig is pure Perl. Installing L<Data::Dig::XS>, a separate distribution
that needs a C compiler, makes C<dig> and C<dig_m> faster, with no change to the
code that calls them: about 5 times as fast for a chain of plain accessors.

If Data::Dig::XS can't be used, Data::Dig uses the pure-Perl version. To see
why, set C<PERL_DATA_DIG_BACKEND> to C<XS>; see L</ENVIRONMENT>.

Both versions return the same results; L</CAVEATS> covers the other differences.

=head1 ENVIRONMENT

=over 4

=item C<PERL_DATA_DIG_BACKEND>

Choose which version of C<dig> and C<dig_m> to use: C<PP> for the pure-Perl
version, or C<XS> for L<Data::Dig::XS>. By default, Data::Dig uses the XS version
if it can.

When this is set to C<XS>, C<use Data::Dig> dies if Data::Dig::XS can't be used,
and says why. The variable is read once, as Data::Dig loads.

=back

=head1 CAVEATS

With the pure-Perl version:

=over 4

=item * In a method that a step calls, C<caller> gives C<Data::Dig>, not the
package that called C<dig> or C<dig_m>.

=item * When a step dies, a C<$SIG{__DIE__}> handler runs twice, since C<dig>
and C<dig_m> catch every error and rethrow it.

=item * When a method written in C dies, its message is prefixed with the
function name and step, as when the step itself fails.

=back

The XS version differs; see L<Data::Dig::XS/CAVEATS>.

=head1 SEE ALSO

L<Data::Dig::Alternatives> compares C<dig> with these, and says what each does
with a mistake in the code:

=over 4

=item * L<Syntax::Infix::OptionalChain>, which adds a C<?-E<gt>> operator, for
Perl 5.38 and later.

=item * L<Try::Chain>, which runs the plain chain in a block and breaks at
C<undef>.

=back

L<Data::Dig::FromRuby> lists where C<dig> differs from Ruby's C<dig>, and why.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Data-Dig/issues>. Report
security vulnerabilities as
L<https://github.com/tmhall/perl-Data-Dig/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perl-Data-Dig>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut

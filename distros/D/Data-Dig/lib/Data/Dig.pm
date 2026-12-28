package Data::Dig;

use strict;
use warnings;

our $VERSION = '0.030';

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
sub _dig_generic {    ## no critic (RequireArgUnpacking) shifts off what dig or dig_m added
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

                # In dig the start decides, in dig_m the step; a non-reference
                # is a class name to Perl, so can call methods too
                my $is_method_call
                    = $is_dig
                    ? !ref $start || blessed $start
                    : $step_value !~ /$ARRAY_INDEX_RE/o;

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

    # Instead of
    my $city = $order
        && $order->customer
        && $order->customer->address
        && $order->customer->address->city;

    # write
    my $city = dig( $order, qw(customer address city) );

    # A method that returns a decoded JSON hash, then a key in it
    my $zip = dig( $order, qw(customer profile postal_code) );

    # Steps that are always methods, or array indexes
    my $first_item_name = dig_m( $order, qw(items 0 name) );

    # As a method, once imported into a class
    package My::Order;
    use Data::Dig qw(dig);
    ...
    my $city = $order->dig(qw(customer address city));

=head1 DESCRIPTION

Data::Dig provides two functions, C<dig> and C<dig_m>, that walk from a starting
value through a list of steps, each a method call, a hash key or an array
index, and return the last step's result. Each step does what plain Perl
would, such as C<$order-E<gt>customer-E<gt>address>, except that the walk stops
and returns nothing when it meets C<undef> on the way, rather than dying.

They replace the guarded chain,
C<$order && $order-E<gt>customer && $order-E<gt>customer-E<gt>address>, which
calls each method again for every step after it; C<dig> and C<dig_m> call each
once. Unlike the guarded chain, only C<undef> stops the walk, even at the
start; see L</Stopping>.

C<dig> decides each step by the object, hash or array it is taken on, and
C<dig_m> by the step alone. Both need no new syntax, and work on Perl 5.8.1
and later.

=head1 FUNCTIONS

C<dig> and C<dig_m> each take a starting value, C<$start>, and a list of steps,
C<@steps>. C<$start> is the first step's start, and each step's result is the
start of the step after it. The list may be empty, and it may come from data,
as in C<dig( $obj, @$steps )>.

The two differ in how they tell whether a step is a method call, a hash key
or an array index. C<dig> goes by the step's start: an object gets a method
call, a hash a key and an array an index. C<dig_m> goes by the step alone: an
integer is an array index, and any other step is a method call.

Either one also works as a method once imported into a class, since the
invocant is then C<$start>: C<$obj-E<gt>dig(qw(a b c))>.

Neither function is exported by default. Ask for them by name, or for both
with C<:all>. Importing is done by L<Exporter::Tiny>, so its options work too,
such as renaming C<dig> if it clashes with a sub of your own:

    use Data::Dig qw(:all);
    use Data::Dig dig => { -as => 'dig_into' };

=head2 dig

    my $result = dig( $start, @steps );

Returns the last step's result, or nothing if C<$start> or the result of any
step before the last is C<undef>; see L</Stopping>.

Whether a step is a method call, a key or an index depends on its start:
C<$start> for the first step, and the result of the step before for the rest.

=over 4

=item * A blessed object, or a string, which Perl takes as a class name: the
step is a method call, C<$start-E<gt>$step>. A blessed hash is never read by
key.

=item * An unblessed HASH reference: the step is a key, C<$start-E<gt>{$step}>,
even when it looks like an integer. Walking never autovivifies.

=item * An unblessed ARRAY reference: the step must be an integer, which may be
negative, and is an index, C<$start-E<gt>[$step]>. Any other step croaks, where
Perl would quietly read index 0.

=back

=head2 dig_m

    my $result = dig_m( $start, @steps );

Returns the last step's result, or nothing if C<$start> or the result of any
step before the last is C<undef>; see L</Stopping>.

Whether a step is an index or a method call depends on the step alone, not on
its start: C<$start> for the first step, and the result of the step before for
the rest.

=over 4

=item * An integer step, which may be negative, such as C<0> or C<-1>, is
always an array index, C<$start-E<gt>[$step]>. This works on array
references, array-based objects and objects that overload C<@{}>.

=item * Any other step is always a method call, C<$start-E<gt>$step>.

=back

This makes C<dig_m> the stricter of the two, for walking objects, such as ORM
rows, where meeting a plain hash is a mistake: it croaks rather than reading a
key.

=head1 METHODS

=head2 backend

    my $backend = Data::Dig->backend;

Returns which C<dig> and C<dig_m> are in use: C<XS> for the faster ones in
Data::Dig::XS, or C<PP> for Data::Dig's own, in pure Perl. See
L</FASTER WALKS WITH DATA::DIG::XS>.

=head1 BEHAVIOR SHARED BY BOTH

=head2 Stopping

C<dig> and C<dig_m> stop and return nothing when they meet C<undef>: an empty
list in list context and C<undef> in scalar context. That C<undef> is either
C<$start>, or the result of any step before the last.

An C<undef> from the last step isn't a stop: it is that step's result, and is
returned as it is, so a call in list context gets C<(undef)>, not an empty
list.

Only C<undef> stops them. A defined false value, such as C<0> or C<''>, which
would stop the guarded chain, C<$x && $x-E<gt>a>, is not a stop: the next step
is taken on it, and throws, as C<$x-E<gt>a> would.

With no steps, C<$start> is returned, unless it is C<undef>.

=head2 Context

In C<dig> and C<dig_m>, every step before the last runs in scalar context. The
last step runs in the caller's context, so a method that returns a list still
does.

When building a hash or a list of arguments, where the empty list returned by
a stop would shift every pair after it, force scalar context with C<scalar>:

    my %row = (
        city => scalar dig( $order, qw(customer address city) ),
        zip  => scalar dig( $order, qw(customer address zip) ),
    );

=head2 Exceptions

C<dig> and C<dig_m> take each step on its start as plain Perl,
C<$start-E<gt>$step>, C<$start-E<gt>{$step}> or C<$start-E<gt>[$step]>, with no
C<can> check first, so C<AUTOLOAD> methods work, and whatever that code would
throw, they throw too.

An error from the step itself, such as a missing method or the wrong kind of
reference, is rethrown from the caller's line, naming the function, the step's
number, counting from 1, and the step:

    dig: step 2, 'address': Can't locate object method "address" via package "My::Customer" at order.pl line 12.

An error from inside the code a step runs, such as a C<die> in a method, or an
exception object, is rethrown untouched.

=head1 FASTER WALKS WITH DATA::DIG::XS

Data::Dig is pure Perl. When Data::Dig::XS, a separate distribution that needs
a C compiler, is also installed, C<dig> and C<dig_m> are its versions, several
times faster, with no change to the code that calls them.

If Data::Dig::XS doesn't load, or doesn't work with this version of Data::Dig,
C<dig> and C<dig_m> are Data::Dig's own. To see why, set
C<PERL_DATA_DIG_BACKEND> to C<XS>; see L</ENVIRONMENT>.

Both versions return the same results. L<Data::Dig::XS/CAVEATS> lists the few
ways they differ.

=head1 ENVIRONMENT

=over 4

=item C<PERL_DATA_DIG_BACKEND>

Choose which C<dig> and C<dig_m> to use: C<PP> for Data::Dig's own, or C<XS>
for the ones in Data::Dig::XS. By default, they are the ones in Data::Dig::XS if
they can be used, and Data::Dig's own if not. See
L</FASTER WALKS WITH DATA::DIG::XS>.

When the variable is explicitly set to C<XS>, C<use Data::Dig> dies if
Data::Dig::XS can't be used, and says why. The variable is read once, as
Data::Dig loads.

=back

=head1 SEE ALSO

If you know Ruby's C<dig>, L<Data::Dig::FromRuby> lists where this one
differs, and why.

L<Data::Dig::Alternatives> compares C<dig> with the C<?-E<gt>> operator of
L<Syntax::Infix::OptionalChain> and with L<Try::Chain>, and says when to use
each.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Data-Dig/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perl-Data-Dig/security/policy> says.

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

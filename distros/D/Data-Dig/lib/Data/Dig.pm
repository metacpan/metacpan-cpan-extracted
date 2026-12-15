package Data::Dig;

use strict;
use warnings;

our $VERSION = '0.026';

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
    unshift @_, 'dig', \&_step_all_types;
    goto &_dig_generic;
}

sub dig_m {    ## no critic (RequireArgUnpacking) hands @_ on to _dig_generic
    unshift @_, 'dig_m', \&_step_methods_and_arrays_only;
    goto &_dig_generic;
}

# Entered by goto from dig and dig_m, in the caller's context, which the last
# step inherits
sub _dig_generic {    ## no critic (RequireArgUnpacking) shifts off what dig or dig_m added
    my $function_name = shift;
    my $step_sub      = shift;

    my ( $start, @steps ) = @_;

    my $last_step_number = @steps;

    for my $step_number ( 1 .. $last_step_number ) {
        my $step_value = $steps[ $step_number - 1 ];

        if ( !defined $step_value ) {
            croak "$function_name: step $step_number is undef";
        }

        if ( ref $step_value ) {
            croak "$function_name: step $step_number is a reference, not a method name, hash key or array index";
        }
    }

    return        if !defined $start;
    return $start if !$last_step_number;

    # Steps before the last, in scalar context by assignment; each result is
    # the next step's start
    for my $step_number ( 1 .. $last_step_number - 1 ) {
        $start = _take_step_in_context(
            function_name => $function_name,
            start         => $start,
            step_sub      => $step_sub,
            step_value    => $steps[ $step_number - 1 ],
            step_number   => $step_number,
        );

        return if !defined $start;
    }

    return _take_step_in_context(
        function_name => $function_name,
        start         => $start,
        step_sub      => $step_sub,
        step_value    => $steps[-1],
        step_number   => $last_step_number,
    );
}

# One step, in the caller's context. Perl's own errors from the step itself
# are croaked from the caller's line, naming the step; the rest pass untouched.
sub _take_step_in_context {
    my %args = @_;

    my $function_name = delete $args{function_name};
    my $start         = delete $args{start};
    my $step_sub      = delete $args{step_sub};
    my $step_value    = delete $args{step_value};
    my $step_number   = delete $args{step_number};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $wantarray = wantarray;
    my @result;
    my $error;

    # The caller's $@ is restored as the block ends; rethrown only after,
    # since before 5.14 a die while $@ is localized can lose the error
    my $lived = do {
        local $@ = '';

        my $step_lived = eval {
            if ($wantarray) {
                @result = $step_sub->( $start, $step_value );

            } elsif ( defined $wantarray ) {
                $result[0] = $step_sub->( $start, $step_value );

            } else {
                $step_sub->( $start, $step_value );
            }

            1;
        };

        $error = $@;

        $step_lived;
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

    return $wantarray ? @result : $result[0];
}

# Dies without a newline, like Perl's own errors, so _take_step_in_context
# croaks the message from the caller's line, after the function name and step
sub _step_all_types {
    my ( $start, $step_value ) = @_;

    my $ref = ref $start;

    # Non-reference is a class name to Perl, so can call methods too
    if ( !$ref || blessed $start ) {
        return $start->$step_value;
    }

    if ( $ref eq 'HASH' ) {
        return $start->{$step_value};
    }

    if ( $ref eq 'ARRAY' ) {
        if ( !_is_array_index($step_value) ) {
            die 'not an array index, and the value is an unblessed ARRAY reference';
        }

        return $start->[$step_value];
    }

    die "can't dig into an unblessed $ref reference";
}

sub _step_methods_and_arrays_only {
    my ( $start, $step_value ) = @_;

    if ( _is_array_index($step_value) ) {
        return $start->[$step_value];
    }

    return $start->$step_value;
}

sub _is_array_index {
    my ($step_value) = @_;

    my $is_array_index = $step_value =~ /\A-?[0-9]+\z/;

    return $is_array_index;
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

Walking a chain of accessors safely is usually written as a guarded chain,
C<$x && $x-E<gt>a && $x-E<gt>a-E<gt>b>, which calls each link again for every
step after it. C<dig> and C<dig_m> walk the chain once.

Both follow one rule: each step does what the plain chain,
C<$x-E<gt>a-E<gt>b>, would do, except that the walk returns nothing as soon as
a link is C<undef>. Unlike the guarded chain, only C<undef> stops it, even at
the start; see L</Stopping>.

They need no new syntax, and work on Perl 5.8.1 and later.

=head1 FUNCTIONS

Neither function is exported by default. Ask for them by name, or for both
with C<:all>. Importing is done by L<Exporter::Tiny>, so its options work too,
such as renaming C<dig> if it clashes with a sub of your own:

    use Data::Dig qw(:all);
    use Data::Dig dig => { -as => 'dig_into' };

Each takes a starting value and a list of steps. The list may be empty, and it
may come from data, as in C<dig( $obj, @$steps )>.

Either one also works as a method once imported into a class, since the
invocant is then the starting value: C<$obj-E<gt>dig(qw(a b c))>.

=head2 dig

    my $value = dig( $start, @steps );

Returns the last step's result, or nothing if the walk stops; see L</Stopping>.

The value in hand at each step, not only the starting one, decides what the
step does:

=over 4

=item * A blessed object, or a string, which Perl takes as a class name: the
step is a method call, C<$value-E<gt>$step>. A blessed hash is never read by
key.

=item * An unblessed HASH reference: the step is a key, C<$value-E<gt>{$step}>,
even when it looks like an integer. Walking never autovivifies.

=item * An unblessed ARRAY reference: the step must be an integer, which may be
negative, and is an index, C<$value-E<gt>[$step]>. Any other step croaks, where
Perl would quietly read index 0.

=item * Any other reference croaks.

=back

=head2 dig_m

    my $value = dig_m( $start, @steps );

Returns the last step's result, or nothing if the walk stops; see L</Stopping>.

Every step means the same thing whatever the data holds:

=over 4

=item * An integer step, which may be negative, such as C<0> or C<-1>, is
always an array index, C<$value-E<gt>[$step]>. This works on array
references, array-based objects and objects that overload C<@{}>.

=item * Any other step is always a method call, C<$value-E<gt>$step>.

=back

=head1 BEHAVIOR SHARED BY BOTH

=head2 Stopping

Only C<undef> stops the walk: an C<undef> start, or C<undef> from a step
before the last. The walk then returns nothing: an empty list in list context
and C<undef> in scalar context.

Unlike the guarded chain, a defined false value, such as C<0> or C<''>, is not
a stop: the next step is taken on it, and throws, as it would in the plain
chain.

With no steps, the start is returned, unless it is C<undef>.

=head2 Context

Every step before the last runs in scalar context. The last step runs in the
caller's context, so a method that returns a list still does.

When building a hash or a list of arguments, where a stop's empty list would
shift every pair after it, call it in scalar context:

    my %row = (
        city => scalar dig( $order, qw(customer address city) ),
        zip  => scalar dig( $order, qw(customer address zip) ),
    );

=head2 Exceptions

Each step is a plain call, so whatever the plain chain would throw, these
throw too. Nothing is trapped, and no step checks C<can> first, so C<AUTOLOAD>
methods work.

Perl's own errors from the step itself are rethrown with L<Carp/croak>, from
the caller's line, naming the function, the step's number, counting from 1,
and the step:

    dig: step 2, 'address': Can't locate object method "address" via package "My::Customer" at order.pl line 12.

Every other exception, such as a C<die> inside a method, or an exception
object, is rethrown untouched.

=head1 SEE ALSO

If you know Ruby's C<dig>, L<Data::Dig::FromRuby> lists where this one
differs, and why.

L<Syntax::Infix::OptionalChain> adds a C<?-E<gt>> operator for Perl 5.38 and
later.

L<Try::Chain> has one code-ref method per kind of step, and a block form.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Data-Dig/issues>.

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

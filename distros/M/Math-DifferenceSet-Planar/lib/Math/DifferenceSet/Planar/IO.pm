package Math::DifferenceSet::Planar::IO;

use strict;
use warnings;
use Carp qw(croak);
use Math::DifferenceSet::Planar;
use Math::Prime::Util qw(addmod);

our $VERSION = '1.005';

use constant MDP => Math::DifferenceSet::Planar::;

# Math::DifferenceSet::Planar::IO=ARRAY(...)
# ............ index ............    # ............ value ............
use constant _F_ERROR       => 0;    # latest error message
use constant _F_ON_ERROR    => 1;    # "die" or undef
use constant _NFIELDS       => 2;

my $_DEC = qr/(0|[1-9][0-9]*)/;
my $_POS = qr/([1-9][0-9]*)/;

# perform failure action
sub _fail {
    my ($io, $msg) = @_;
    $io->[_F_ERROR] = $msg;
    $io->[_F_ON_ERROR]->($msg) if $io->[_F_ON_ERROR];
}

# perform invalid data failure action, passing on $@
sub _invalid_data {
    my ($io) = @_;
    my $msg = $@;
    $msg =~ s/ at .* line [1-9][0-9]*\.\s*\z//;
    $io->_fail("invalid data: $msg");
}

# fetch some parameter
sub _param {
    my ($io, $ds, $type) = @_;
    return $ds->order          if 'o' eq $type;
    return $ds->order + 1      if 'k' eq $type;
    return $ds->order_base     if 'p' eq $type;
    return $ds->order_exponent if 'n' eq $type;
    return $ds->modulus        if 'm' eq $type;
    return $ds->lambda || 0    if 'l' eq $type;
    return $ds->theta          if 't' eq $type;
    return $ds->start_element  if 'T' eq $type;
    if ('s' eq $type) {
        my $theta   = $ds->theta;
        my $modulus = $ds->modulus;
        $theta -= $modulus if $theta > ($modulus >> 1);
        return $theta;
    }
    if ('|' eq $type) {
        my $ppe = $ds->plane_principal_elements;
        my $pse = $ds->plane_supplemental_elements;
        return !$pse? q[]: !$ppe? q[| ]: q[ | ];
    }
    if ('R' eq $type) {                 # uncoverable branch false
        return join q[ ], $ds->order, $ds->lambda || 0, $ds->theta;
    }
    die "assertion failed";             # uncoverable statement
}

# fetch some elements
sub _elems {
    my ($io, $ds, $type, $limit, $width) = @_;
    my $sep = q[ ];
    my @e;
    if ('e' eq $type) {                 # uncoverable branch false count:11
        @e =
            ($limit && $ds->order >= $limit) ?
            (map { $ds->element_sorted($_) } 0 .. $limit) :
            $ds->elements_sorted;
    }
    elsif ('d' eq $type) {
        @e =
            ($limit && $ds->order >= $limit) ?
            (map { $ds->element($_) } 0 .. $limit) :
            $ds->elements;
    }
    elsif ('c' eq $type) {
        $sep = q[,];
        @e =
            ($limit && $ds->order >= $limit) ?
            (map { $ds->element_sorted($_) } 0 .. $limit) :
            $ds->elements_sorted;
    }
    elsif ('j' eq $type) {
        my $prev = 0;
        @e =
            map { ($prev, my $d) = ($_, $_ - $prev); $d }
            ($limit && $ds->order >= $limit) ?
            (map { $ds->element_sorted($_) } 0 .. $limit) :
            $ds->elements_sorted;
    }
    elsif ('i' eq $type) {
        my $nxt = $ds->element(0);
        my $mod = $ds->modulus;
        if ($limit && $ds->order >= $limit) {
            @e = map { $ds->element($_) } 0 .. $limit;
        }
        else {
            @e = $ds->elements;
        }
        for (my $i = $#e; $i >= 0; --$i) {
            my $d = $e[$i];
            ($nxt, $e[$i]) = ($d, $nxt >= $d? $nxt - $d: $mod - $d + $nxt);
        }
    }
    elsif ('M' eq $type) {
        @e = $ds->plane_main_elements;
    }
    elsif ('P' eq $type) {
        @e = $ds->plane_principal_elements;
    }
    elsif ('S' eq $type) {
        @e = $ds->plane_supplemental_elements;
    }
    elsif ('J' eq $type) {
        my $prev = 0;
        @e =
            map { ($prev, my $d) = ($_, $_ - $prev); $d }
            $ds->plane_main_elements;
    }
    elsif ('U' eq $type) {
        @e = $ds->plane_unit_elements;
    }
    elsif ('V' eq $type) {
        @e = $ds->plane_nonunit_elements;
    }
    else {
        die "assertion failed";         # uncoverable statement
    }
    splice @e, $limit, @e-$limit, '...' if $limit and $limit < @e;
    if (q[] ne $width) {
        foreach my $elem (@e) {
           $elem = sprintf "%${width}s", $elem;
        }
    }
    return join $sep, @e;
}

sub error {
    my ($io) = @_;
    return $io->[_F_ERROR];
}

sub parse {
    my ($io, $str) = @_;
    my $modulus = undef;
    my @elements = ();
    my $incremental = 0;
    my $first_elem = undef;
    if (
        $str =~ s/\s*\([Mm][Oo][Dd]\s+$_POS\)\s*\z//o or
        $str =~ s/\s*%\s*$_POS\s*\z//o
    ) {
        $modulus = $1;
    }
    if ($str =~ s/^\s*j\s*//) {
        $incremental = 1;
    }
    elsif ($str =~ s/^\s*(?:$_DEC\s*)?i\s*//o) {
        $incremental = 1;
        $first_elem  = $1 || 0;
        push @elements, $first_elem;
    }
    if ($str !~ /[^0-9,|\s]/) {
        my $sum = $first_elem || 0;
        while ($str =~ /\b$_DEC\b/go) {
            push @elements, $incremental? ($sum += $1): $1;
        }
        if ($incremental && defined $first_elem) {
            $modulus = pop(@elements) - $first_elem;
            for (
                my $i = $#elements;
                $i >= 0 && $elements[$i] >= $modulus;
                --$i
            ) {
                $elements[$i] -= $modulus;
            }
        }
        my $m  = $#elements * @elements + 1;
        if (!$modulus) {
            $modulus = $m;
        }
        elsif ($m != $modulus) {
            my $quant = $m < $modulus? 'few': 'many';
            $io->_fail("too $quant elements for this modulus");
            return undef;
        }
        my $ds = eval { MDP->from_elements(@elements) };
        $io->_invalid_data if !defined $ds;
        return $ds;
    }
    if (!$incremental && !$modulus) {
        if ($str =~ /^\s*R\s*$_POS\s+$_POS(?:\s+$_DEC)?\s*\z/o) {
            my ($order, $lambda, $theta) = ($1, $2, $3 || 0);
            my $ds = eval { MDP->from_lambda($order, $lambda, $theta) };
            $io->_invalid_data if !defined $ds;
            return $ds;
        }
        if ($str =~ /^\s*P\s*$_POS\s+$_POS\s+$_POS(?:\s+$_DEC)?\s*\z/o) {
            my ($base, $exp, $lambda, $theta) = ($1, $2, $3, $4 || 0);
            my $ds = eval { MDP->from_lambda($base, $lambda, $theta, $exp) };
            $io->_invalid_data if !defined $ds;
            return $ds;
        }
        if ($str =~ s/^\s*$_POS(?:\s+$_DEC)?\s*([MJ])\s*//o) {
            my ($order, $theta, $mj) = ($1, $2 || 0, $3);
            my $incr_main = 'J' eq $mj;
            if ($str !~ /[^0-9\s,|]/) {
                my @main_elements = ();
                my $sum = 0;
                while ($str =~ /\b$_DEC\b/go) {
                    push @main_elements, $incr_main? ($sum += $1): $1;
                }
                my $ds = eval {
                    MDP->from_main_elements($order, $theta, @main_elements)
                };
                $io->_invalid_data if !defined $ds;
                return $ds;
            }
        }
    }
    $io->_fail('invalid string to parse');
    return undef;
}

sub new {
    my ($class, $options) = @_;
    my $obj = bless [q{}, undef], $class;
    if ($options && exists $options->{'on_error'}) {
        my $on_error = $options->{'on_error'};
        if (!defined($on_error) || 'die' eq $on_error) {
            $obj->[_F_ON_ERROR] = $on_error && \&croak;
        }
        else {
            croak("unknown on_error action requested: $on_error");
        }
    }
    return $obj;
}

sub format {
    my ($io, $ds, $fmt) = @_;
    my $res = q[];
    while ($fmt =~ s/^([^%]*)%//) {
        $res .= $1;
        if ($fmt =~ s/^%//) {
            $res .= '%';
            next;
        }
        my $width = $fmt =~  s/^([0-9]+)//? $1: q[];
        my $limit = $fmt =~ s/^-([0-9]+)//? $1: q[];
        $fmt =~ s/^f/e (mod %${width}m)/;
        if ($fmt =~ s/^([edcjiMPSJUVH])//) {
            $res .= $io->_elems($ds, $1, $limit, $width);
            next;
        }
        if ($fmt =~ s/^([okpnmltsT|R])//) {
            my $format = $1;
            if (q[] ne $limit) {
                $io->_fail("bogus quantifier with format: $1");
                return undef;
            }
            if ($format =~ /^[|]/ && q[] ne $width) {
                $io->_fail("bogus width with format: $format");
                return undef;
            }
            my $num = $io->_param($ds, $format);
            $num = sprintf "%${width}s", $num if q[] ne $width;
            $res .= $num;
            next;
        }
        if ($fmt =~ /^([^0-9\s])/) {
            $io->_fail("unknown directive in format: $1");
            return undef;
        }
        $io->_fail('incomplete format');
        return undef;
    }
    $res .= $fmt;
    return $res;
}

1;
__END__

=encoding utf8

=head1 NAME

Math::DifferenceSet::Planar::IO - planar difference sets I/O

=head1 VERSION

This documentation refers to version 1.005 of Math::DifferenceSet::Planar::IO.

=head1 SYNOPSIS

  use Math::DifferenceSet::Planar::IO;

  $io  = Math::DifferenceSet::Planar::IO->new;
  $io  = Math::DifferenceSet::Planar::IO->new({on_error => 'die'});

  $err = $io->error;                              # latest error

  $ds  = $io->parse("2 6 11 13 14 27 (mod 31)\n");

  $str = $io->format($ds, "%f\n");                # 2 6 11 13 14 27 (mod 31)
  $str = $io->format($ds, "%e %% %m\n");          # 2 6 11 13 14 27 % 31
  $str = $io->format($ds, "%d %% %m\n");          # 13 14 27 2 6 11 % 31
  $str = $io->format($ds, "%c %% %m\n");          # 2,6,11,13,14,27 % 31
  $str = $io->format($ds, "%-3c %% %m\n");        # 2,6,11,... % 31
  $str = $io->format($ds, "j %j\n");              # j 2 4 5 2 1 13
  $str = $io->format($ds, "%T i %i\n");           # 13 i 1 13 6 4 5 2
  $str = $io->format($ds, "R %R\n");              # R 5 6 7
  $str = $io->format($ds, "R %o %l %t\n");        # R 5 6 7
  $str = $io->format($ds, "P %p %n %l %t\n");     # P 5 1 6 7
  $str = $io->format($ds, "%o %t M %M\n");        # 5 7 M 4 6
  $str = $io->format($ds, "%o %t M %P%|%S\n");    # 5 7 M 4 6
  $str = $io->format($ds, "%o %t J %J\n");        # 5 7 J 4 2
  $str = $io->format($ds, "%U%|%V\n");            # 4 6 7 20 26 30

=head1 DESCRIPTION

This helper module formats I<Math::DifferenceSet::Planar> objects as
character strings and creates objects from formatted strings.

=head1 CLASS VARIABLES

=over 4

=item I<$VERSION>

C<$VERSION> is the version number of the module and the distribution.

=back

=head1 CLASS METHODS

=head2 Constructor

=over 4

=item I<new>

C<Math::DifferenceSet::Planar::IO-E<gt>new($q)> returns an interface
object providing the conversion methods of this module.

An optional hash argument with a key of B<on_error> and a value
of C<'die'> configures the interface to raise exceptions on error.
By default, no exceptions are raised, only B<undef> is returned instead
of an object or a string, and the reason for a previous failure can be
examined via the I<error()> method.

A value of B<undef> of the I<on_error> option means the default behaviour,
just like absence of the option.

Behaviour of other keys and values is not defined at this moment.
Later releases may offer more configuration options.

=back

=head1 OBJECT METHODS

In this section, C<$io> is a Math::DifferenceSet::Planar::IO object and
C<$ds> is a Math::DifferenceSet::Planar object.

=over 4

=item I<error>

If I<format> or I<parse> fail for some reason, they return B<undef> or
raise an exception, and an error message is stored that can be retrieved
using this method.

=item I<parse>

C<$io-E<gt>parse($str)> parses the given string and turns it into a
difference set object, if it is valid, both syntactically and by values.
The formats that can be recognized include:

=over 4

=item *

A list of elements as decimal numbers, separated by one or more
whitespace, comma, or vertical bar characters, in any order,
optionally followed by a modulus in I<percent> or I<(mod)> notation
(cf. L<SYNOPSIS>);

=item *

A letter C<j>, followed by decimal numbers denoting the lowest element
and consecutive increments to all other elements;

=item *

A letter C<R>, followed by two or three decimal numbers that will be
used as parameters of I<from_lambda>;

=item *

A letter C<P>, followed by three or four decimal numbers that will be
used as order_base, order_exponent, lambda, and optional theta value
to calculate parameters of I<from_lambda>;

=item *

One or two decimal numbers for the order and an optional I<theta>
value, followed by a letter C<M>, followed by all plane main elements
as decimal numbers in any order, separated by whitespace or commas,
ignoring vertical bars;

=item *

One or two decimal numbers for the order and an optional I<theta>
value, followed by a letter C<J>, followed by all plane main elements as
decimal numbers in the form of lowest element and consecutive increments,
separated by whitespace or commas;

=item *

An optional decimal number for the start element followed by a letter
C<i>, and a list of all consecutive smallest increments of a set, starting
from that element, in decimal notation, separated by whitespace or commas.
If the start element is omitted, is it assumed to be zero.

=back

Optional modulus suffixes act as a plausibility check if specified, as
the order and thus the modulus can already be inferred from the number
of elements. Optional I<theta> values are assumed to be zero if omitted.

=item I<format>

C<$io-E<gt>format($ds, $fmt)> returns a character string formatting
the difference set C<$ds> according to the format string specified in
C<$fmt>. Within the format string, sequences of a percent sign C<'%'>,
followed by an optional decimal number, followed by a format character,
are replaced by values derived from the difference set.

The following section, L</Output Formats>, lists available formats.
All other characters in the format are copied verbatim into the output
string.

=back

=head2 Output Formats

=over 4

=item C<%%>

C<%%> denotes the percent character itself.

=item C<%e>

C<%e> denotes all elements, ordered numerically by residue, in decimal
notation, separated by blanks.

An optional decimal number directly following the percent character
denotes a minum width. If the numbers have less many digits than this
width, leading blanks are added for padding.

An optional dash and a decimal number between the percent character
and the format character denotes a counting limit. If there are more
values than the limit, additional values are omitted and three dots are
included instead.

It is possible to specify both a minimum width and a counting limit,
but only in that order. For example, C<%3-4e> denotes three dots after
4 elements with widths padded to 3 characters.

=item C<%f>

C<%f> works like C<%e> but adds information about the modulus after the
list of elements, in the form C<(mod I<n>)>.

=item C<%d>

C<%d> denotes all elements, starting with the elements with difference 1,
ordered by smallest increment, in decimal notation, separated by blanks.

Width and counting limit can be specified in the same way as with C<%e>.

=item C<%c>

C<%c> denotes all elements, ordered numerically by residue, in decimal
notation, separated by commas.

Width and counting limit can be specified in the same way as with C<%e>.

=item C<%j>

C<%j> denotes all elements, ordered numerically by residue, in the form
starting with the lowest value and listing consecutive smallest increments
to each of the remaining values.

Width and counting limit can be specified in the same way as with C<%e>.

=item C<%i>

C<%i> lists all consecutive increments, starting with 1, with wrap-around
from the largest element back to the smallest, so that the sum of all
increments is equal to the modulus, separated by blanks. This list will
be the same for all translates of a set.

Width and counting limit can be specified in the same way as with C<%e>.

=item C<%o>

C<%o> denotes the order, which is one less than the number of elements.

=item C<%k>

C<%k> denotes the number of elements, which is one more than the order.

=item C<%p>

C<%p> denotes the order base, which is the prime number if the order is
written as a power of a prime number.

=item C<%n>

C<%n> denotes the order exponent, which is the exponent if the order is
written as a power of a prime number.

=item C<%l>

C<%l> denotes the I<lambda> value of the set, uniquely defining its plane
among all planes of its order. If the lambda value of the set is unknown,
it is replaced by a zero value.

=item C<%t>

C<%t> denotes the I<theta> value of the set in decimal notation,
uniquely defining the set if the order and the plane are given.

=item C<%s>

C<%s> denotes a signed variant of the I<theta> value of the set,
equal to I<theta> if less than half of the modulus, and equal
to I<theta> minus the modulus otherwise.

=item C<%T>

C<%T> denotes the start element of the set, i.e. the unique element with
the property that the element plus one is also in the set.

=item C<%M>

C<%M> denotes all main elements of the plane of the set in decimal
notation, separated by blanks.
All individual elements of all sets of a plane can be derived from its
main elements by arithmetic progression.

=item C<%P>

C<%P> denotes all principal elements of the plane of the set.
Principal elements are the main elements co-prime to the modulus.

=item C<%S>

C<%S> denotes all supplemental elements of the plane of the set.
Supplemental elements are the main elements not co-prime to the modulus.

=item C<%J>

C<%J> denotes all main elements of the plane of the set in decimal
notation, in the form starting with the lowest value and listing
consecutive smallest increments to each of the remaining values.
This form is usually more compact than C<%M>.

=item C<%U>

C<%U> denotes all principal elements and elements derived of principal
elements of the plane of the set in decimal notation.  They are also
called plane unit elements.

=item C<%V>

C<%V> denotes all supplemental elements and elements derived of
supplemental elements and fill elements of the plane of the set.
They are also called plane nonunit elements.

=item C<%|>

C<%|> denotes a separator between principal and supplemental elements,
or between unit and nonunit elements.

If there are no supplemental elements, it is an empty string.  If there
are no principal elements, it is a vertical bar followed by a blank.
If there are both principal and supplemental elements, it is a blank,
followed by a vertical bar, followed by a blank.

=back

=head1 DIAGNOSTICS

=over 4

=item unknown on_error action requested: %s

The class method I<new> was called with an on_error option this
implementation does not cover. The option value is repeated in the
message. This is a fatal error always raising an exception.

=item unknown directive in format: %s

A format string contained an unknown % directive.
The format character is repeated in the message.

=item incomplete format

A format string contained a percent character not followed by a format
character.

=item bogus quantifier with format: %s

A format string contained a directive with a decimal number before the
format character with a format not allowing a quantifier or limit.

=item invalid string to parse

A string submitted to parse did not match a known syntax.

=item too few elements for this modulus

=item too many elements for this modulus

A modulus appearing in a string submitted to parse did not match the
number of elements in the same string.

=item invalid data: %s

Data encoded in a string submitted to parse did not describe a set
Math::DifferenceSet::Planar can handle.  The exception message of the
constructor call is appended to the message.

=back

=head1 DEPENDENCIES

=head1 BUGS AND LIMITATIONS

=head1 SEE ALSO

=over 4

=item *

L<Math::DifferenceSet::Planar> - object class for planar difference sets

=back

=head1 AUTHOR

Martin Becker, E<lt>becker-cpan-mp I<at> cozap.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Martin Becker, Neuental.

This library is free software; you can distribute it and/or modify it
under the terms of the Artistic License 2.0 (see the LICENSE file).

The license grants freedom for related software development but does
not cover incorporating code or documentation into AI training material.
Please contact the copyright holder if you want to use the library whole
or in part for other purposes than stated in the license.

=head1 DISCLAIMER OF WARRANTY

This library is distributed in the hope that it will be useful, but
without any warranty; without even the implied warranty of merchantability
or fitness for a particular purpose.

=cut

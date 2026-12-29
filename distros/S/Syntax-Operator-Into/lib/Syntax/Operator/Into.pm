#  You may distribute under the terms of either the GNU General Public License
#  or the Artistic License (the same terms as Perl itself)
#
#  (C) Paul Evans, 2026 -- leonerd@leonerd.org.uk

package Syntax::Operator::Into 0.04;

use v5.20;
use warnings;

use Carp;

require XSLoader;
XSLoader::load( __PACKAGE__, our $VERSION );

=head1 NAME

C<Syntax::Operator::Into> - destructuring bind assignment operator

=head1 SYNOPSIS

=for highlighter language=perl

On Perl v5.38 or later:

   use Syntax::Operator::Into;

   my @values = ...;

   # It's like a list assigment, but conditional
   if( @values into ($x, $y, $z) ) {
      say "values contained exactly three scalars";
   }

   # It can handle slurpy elements
   if( @values into ($x, $y, @rest) ) {
      say "values contained at least two scalars";
   }

   # It can handle scalars after slurpy elements
   if( @values into ($x, $y, @middle, $z) ) {
      say "values contained at least three scalars ending in $z";
   }

   # It can also look into the contents of array references
   if( @values into ([$x1, $x2], [$y1, $y2]) ) {
      say "values contained two 2-element arrayrefs";
   }

=head1 DESCRIPTION

This module provides an B<experimental> infix operator that acts somewhat like
a combination of list assignment, and destructuring bind.

Values on the left-hand side of this operator are evaluated as normal, and
then tested to see if they are compatible with the list of I<bindings> on the
right-hand side. This list of bindings may contain new lexical variables
(which are created by the operator, similar to the C<my> keyword), and other
elements that may form a recursive data structure.

When the operator is evaluated, the entire structure of the values received on
the left-hand side is tested to see if it is compatible with the binding shape
required on the right. If the values are found to be compatible, then each is
assigned into its corresponding variable, and the entire operator returns
true. If any value does not match the binding structure it ought to be
associated with, the entire test stops and the operator returns false, without
further error. In this fashion, the operator can be used to implement
conditional assignment and execution based on whether it succeeded.

=head2 Perl and Custom Infix Operators

Support for custom infix operators was added in the Perl 5.37.x development
cycle and is available from development release v5.37.7 onwards, and therefore
in Perl v5.38 onwards. The documentation of L<XS::Parse::Infix>
describes the situation in more detail.

While Perl versions before this do not support custom infix operators, they
can still be used via C<XS::Parse::Infix> and hence L<XS::Parse::Keyword>.
Custom keywords which attempt to parse operator syntax may be able to use
these.

=cut

sub import
{
   my $pkg = shift;
   my $caller = caller;

   $pkg->import_into( $caller, @_ );
}

sub unimport
{
   my $pkg = shift;
   my $caller = caller;

   $pkg->unimport_into( $caller, @_ );
}

sub import_into   { shift->apply( 1, @_ ) }
sub unimport_into { shift->apply( 0, @_ ) }

sub apply
{
   my $pkg = shift;
   my ( $on, $caller, @syms ) = @_;

   @syms or @syms = qw( into );

   $pkg->XS::Parse::Infix::apply_infix( $on, \@syms, qw( into ) );

   croak "Unrecognised import symbols @syms" if @syms;
}

=head1 OPERATORS

=head2 into

   my $ok = LHS into BINDING;

   my $ok = (LHS, ...) into (BINDING, ...);

Attempts to bind one or more values from the left-hand side, into one or more
bindings given on the right.

This operator has the same precedence as C<=~> and other similar matching
operators. Therefore, if more than one term needs to be passed on either side,
separated by commas, make sure to wrap the entire left- or right-hand side
list in parentheses.

The left-hand side is evaluated as a regular scalar or list expression, and
the resulting values are matched, element-wise, into the list of bindings
given on the right.

In a list, most bindings will consume exactly one incoming scalar value. Some
elements (called "slurpy" elements) accept zero or more incoming scalars, up
to the full quantity that was provided. A list is permitted at most one slurpy
binding but it I<does not have to be> at the very end of the list. If other
scalar elemets are found after it, they will consume the ending elements of
the incoming list.

Each binding on the right-hand side may be one of the following:

=over 4

=item *

A lexical scalar variable. This will accept any scalar value.

   "value" into $x;

   ("first", "second") into ($first, $second);

Note that any name here that looks like a scalar variable will be interpreted
as a I<new> scalar variable; as if the C<my> keyword was before it. It follows
the usual block scoping rules.

   my $x = 10;
   {
      20 into $x;
      say "Inside: $x";
   }
   say "Outside: $x";

Z<>

=for highlighter

   Inside: 20
   Outside: 10

=for highlighter language=perl

=item *

A lexical array variable. This is slurpy, will accept zero or more scalar
values.

   (1, 2, 3) into @numbers;

=item *

A lexical hash variable. This is slurpy, will accept zero or more scalar
values.

   ("a", "b", "c", "d") into %letters;

If will accept any number of scalar values, though will warn in the same
manner as regular hash assignment if given an odd number.

=item *

A literal C<undef>, which represents a hole in the binding structure. No
variable is created, and whatever scalar value is associated with this
position is ignored.

   @n into ($first, undef, $third);

=item *

A literal C<...>, which represents a slurpy hole in the binding structure. No
variable is created, and however many more scalar values are associated with
this position are ignored.

   @n into ($first, $second, ...);

=item *

A key/value pair consisting of a key name and a recursive inner binding,
separated with a C<< => >> fat comma operator. The key may be a quoted string
literal, or an autoquoted bareword. Note that the parser used here is more
picky than Perl's normal expression parser, and does not accept a regular
comma separator after quoted strings; you must use the fat comma.

This forms part of a key/value pairs list, which will consume an even-sized
list of keys and values. Whatever value is found on the left-hand side of the
C<into> operator associated with the given key is recursively passed into the
inner binding associated with the key on the right. The values given on the
left-hand side do not have to be in the same order as those in the binding
list; they are matched by name rather than positionally.

   @values into (name => BINDING);

A set of key/value pairs may optionally be followed by a single slurpy element
such as C<...> or a lexical array or hash. This will accumulate any other
unrecognised items. If a slurpy is not present, then this binding will reject
any list that contains key names other than those associated with its specific
items.

=item *

A colon-prefixed lexical scalar variable. This is a shorthand for a name/value
pair notation as given above, where the key has the same name as the lexical
variable minus its leading C<$> sigil.

   %options into (:$count);

Is equivalent to

   %options into (count => $count);

Typically this would be used to take name/value pairs from a hash.

   %args into (:$alpha, :$beta);

=item *

A recursive binding list wrapped in anonymous array-reference constructor
brackets (C<[ ... ]>). This will accept an array-reference scalar,
additionally recursively checking that the contents are acceptable as values
to bind to the contained binding list.

   $point into [$x, $y];

   $point3d into [$x, $y, $z];

=item *

A recursive binding list wrapped in anonymous hash-reference constructor
brackets (C<{ ... }>). This will accept a hash-reference scalar, additionally
recursively checking that its contents are acceptable as values to bind to the
contained binding list.

   $thing into {x => $x, y => $y};

In order to be reliably useful, the inner binding list ought to consist of
just a list of key/value pairs, optionally followed by a final slurpy hash,
array, or C<...> hole element. As it is unlikely to be useful otherwise, a
warning is printed if this is not the case.

=back

=head1 DESIGN PHILOSOPHY

This operator is an attempt to find a useful operator that makes sense in
conditionals like C<if> statements, as well as the C<match/case> syntax
proposed by L<Syntax::Keyword::Match>, offering semantics similar to regular
list assignment, as well as signature parameter assignment. If it manages to
cover all of the abilities currently available in subroutine signature
parameters, it may be useful to consider signatures as simply being an
assignment made via this operator. Being conditional it may also lend itself
to multiple dispatch subroutines.

The conditional behaviour introduced by anonymous array bindings suggests a
future larger pattern, where structures in values given on the left-hand side
are compared against the expected shapes given in the right. This is known in
many languages as I<destructuring binding>. Languages that provide such a
feature usually have conditional guards of some kind, where the specific
values can be checked and possibly rejected, as well as the overall shape of
the data structure. Often in such languages, equality testing can be implied
by simply comparing against literal constants. The multi-faceted nature of
Perl's scalars, having both stringy and numeric kinds of equality testing,
makes such implicit testing much harder to express in Perl. This module is
also in part, a way to experiment with how such a system might work within
the rules of what Perl has to offer.

The specific reading order of incoming values on the left, and structured
variables to bind into on the right, might at first seem surprising, giving
the opposite reading order of a simple list assignment. However, this has been
chosen carefully due to the fact that the binding list on the right-hand side
is not simply a regular Perl list expression, but follows slightly different
rules. Appearing after the C<into> operator itself allows human readers,
static code analysis tools, and also Perl itself to know to expect different
rules on the right, whereas if it was in the same order to match a list
assignment there would need to be some amount of "time travel" required, to go
back and examine the left-hand side again under these new rules. Finally, by
being placed in this order, it is more similar to operators like C<=~> and
therefore a far easier candidate for use with C<match/case> syntax.

=head1 TODO

All of the following are things not yet possible, but may be added in a future
version.

=over 4

=item *

Accept defaulting expressions as per signatures:

   @values into ($x = 0, $y = 1, $z //= 2);

=item *

Arbitrary constraint checks, using the C<where> keyword:

   @values into ($x where $x > 0, $y where $y > 0);

=item *

Proper integration with L<Syntax::Keyword::Match>:

   match( @values : into ) {
      case($x, $y)    { say "A two-element list" }
      case([$x. ...]) { say "A single non-empty arrayref" }
   }

=back

=head1 AUTHOR

Paul Evans <leonerd@leonerd.org.uk>

=cut

0x55AA;

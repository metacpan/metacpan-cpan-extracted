#  You may distribute under the terms of either the GNU General Public License
#  or the Artistic License (the same terms as Perl itself)
#
#  (C) Paul Evans, 2024-- leonerd@leonerd.org.uk

package Syntax::Keyword::PhaserExpression 0.02;

use v5.18;
use warnings;

use Carp;

require XSLoader;
XSLoader::load( __PACKAGE__, our $VERSION );

=head1 NAME

C<Syntax::Keyword::PhaserExpression> - phasers as arbitrary expressions rather than blocks

=head1 SYNOPSIS

=for highlighter language=perl

   use Syntax::Keyword::PhaserExpression;

   if( BEGIN $ENV{DEBUG} ) {
      printf STDERR "Here's a debugging message> %s\n", gen_debug();
   }

=head1 DESCRIPTION

This module provides a syntax plugin that alters the behaviour of perl's
C<BEGIN>, C<CHECK> and C<INIT> keywords. This allows hoisting an expression to
be evaluated at compile-time, and replace its result into the compiled code.
This may be useful for performance, to avoid otherwise-expensive calls whose
value won't change, or to inline constants for other performance-related
benefits.

There may also be situations where it is useful to have expressions evaluated
early enough in compiletime so that their effects can influence the
compilation of later code.

=head2 Fair Warning

This module exists largely to experiment with the implications of the idea,
and I<syntax> it provides. The way it is implemented has to perform all manner
of dubious internal hackery on the perl interpreter, and should not be taken
as an example of good style in terms of its implemention. The intention here
is to experiment with the idea and demonstrate its usefulness, as part of the
Perl language design process. It really ought to be implemented better as part
of the core interpreter itself.

=cut

=head1 KEYWORDS

=cut

=head2 BEGIN

   BEGIN expr...

An expression prefixed with the C<BEGIN> keyword is evaluated as soon as it is
compiled. The scalar result is then captured and inlined, as a constant, into
the surrounding code.

As the expression is not a full block, it does not create a surrounding scope
that hides lexical variables inside it. This can be useful for assigning a
value to a variable at compiletime so that later compiletime expressions can
see its value.

   BEGIN my $arg = "the value";
   use Some::Module arg => $arg;

Note that the expression may not start with an open brace (C<{>) character, as
that is used by regular Perl's C<BEGIN> block. This module does not replace
that syntax.

=head2 CHECK

   CHECK expr...

Similar to C<BEGIN> expressions, but execution is deferred until C<CHECK> time.
In this case, remember that since the value of the expression is not known at
compiletime, it does not take part in constant folding or other compiletime
optimisations.

Further, remember that unlike C<BEGIN> or C<INIT> expressions and blocks,
C<CHECK> blocks (and therefore these expressions as well) will be executed in
last-in-first out (LIFO) order. This means that even though any C<my>
declarations are visible to code that appears lexically afterwards, they will
not yet have been executed if lexically-after code is also executed at
C<CHECK> time.

   CHECK my $ten = 10;
   CHECK say "Ten is $ten";
   ## will warn that $ten is uninitialised

=head2 INIT

   INIT expr...

Similar to C<BEGIN> expressions, but execution is deferred until C<INIT> time.
In this case, remember that since the value of the expression is not known at
compiletime, it does not take part in constant folding or other compiletime
optimisations.

=cut

=head1 TODO

=over 4

=item *

Implement the C<UNITCHECK> phaser. Not C<END> for obvious reasons. ;)

=item *

More robustness checking; memory leaks, compile-time errors that abort, and
so on.

=back

=cut

=head1 AUTHOR

Paul Evans <leonerd@leonerd.org.uk>

=cut

0x55AA;

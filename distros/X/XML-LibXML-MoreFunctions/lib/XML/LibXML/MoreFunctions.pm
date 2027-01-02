package XML::LibXML::MoreFunctions;

use 5.030000;
use strict;
use warnings;

use XML::LibXML;
use XML::LibXML::MoreFunctions::Regexp;

our $VERSION = '0.04';

require XSLoader;
XSLoader::load ('XML::LibXML::MoreFunctions', $VERSION);

# The contexts of XML::LibXML are used directly: this crashes if there are two versions of libxml2

sub _checkVersion
{
  my ($ours, $theirs) = map { m/^(\d+)/ ? $1 : $_ } @_;

  die ("XML::LibXML::MoreFunctions uses libxml2 $ours, but XML::LibXML uses libxml2 $theirs: " .
       "please reinstall XML::LibXML, then XML::LibXML::MoreFunctions\n") if ($ours ne $theirs);
}

&_checkVersion (&_libxml2Version (), &XML::LibXML::LIBXML_RUNTIME_VERSION ());

# Functions which rely on Perl for regular expressions and Unicode; called from MoreFunctions.xs

my %function = 
(
  'matches'    => \&XML::LibXML::MoreFunctions::Regexp::matches,
  'replace'    => \&XML::LibXML::MoreFunctions::Regexp::replace,
  'lower-case' => sub { use feature 'unicode_strings'; return lc ($_[0]) },
  'upper-case' => sub { use feature 'unicode_strings'; return uc ($_[0]) },
);

# Exceptions must not go through libxml2: return (1, result) or (0, error message)

sub _dispatch
{
  my ($name, @args) = @_;

  local $@;
  local $SIG{__DIE__};

  my $res = eval { $function{$name}->(@args) };

  return (1, $res) if (defined ($res));

  (my $err = "$name: $@") =~ s/\s*$/\n/;

  return (0, $err);
}

1;

__END__

=encoding utf8

=head1 NAME

XML::LibXML::MoreFunctions - More XPath functions for XML::LibXML

=head1 SYNOPSIS

  use XML::LibXML;
  use XML::LibXML::MoreFunctions;

  my $xpc = 'XML::LibXML::XPathContext'->new ();
  $xpc->registerNs (f => 'http://fxtran.net/#syntax');

  &XML::LibXML::MoreFunctions::registerFunctions ($xpc);

  my @stmt = $xpc->findnodes ('.//f:*[ends-with (name (),"-stmt")]', $doc);
  my @expr = $xpc->findnodes ('.//f:named-E[string-join (./f:N/f:n/text ())="PQLCONV"]', $doc);

=head1 DESCRIPTION

libxml2 implements XPath 1.0. This module adds some functions of later versions
of XPath to an C<XML::LibXML::XPathContext>.

=head2 registerFunctions ($xpc)

Make the functions below available, without a prefix, in the expressions evaluated
with C<$xpc>. This has to be done for each context. Dies if C<$xpc> is not an
C<XML::LibXML::XPathContext>. Nothing is exported.

=head1 XPATH FUNCTIONS

The functions follow XPath and XQuery Functions and Operators 3.1, within the limits of 
XPath 1.0, which only has node-sets, strings, numbers and booleans:

=over 4

=item *

Where a string or a number is expected, the arguments are converted like those of the XPath 1.0 
functions: the value of a node-set is the value of its first node, and an empty node-set
is the empty string, or NaN.

=item *

Strings are compared by code point. The optional collation arguments of the standard are not 
supported.

=back

=head2 Strings

=head3 matches (string, pattern, flags?)

True if some part of the string matches the regular expression. See L</REGULAR EXPRESSIONS>.

=head3 replace (string, pattern, replacement, flags?)

Replace all the matches of the regular expression. In the replacement, C<$1>, C<$2>... are the 
captured groups, C<$0> is the whole match, C<\$> is a dollar and C<\\> a backslash.
It is an error if the pattern matches the empty string.

=head3 lower-case (string), upper-case (string)

Convert the case of all letters, not only ASCII ones.

=head3 compare (string, string)

-1, 0 or 1, if the first string is before, equal to, or after the second one.

=head3 contains-token (node-set or string, token)

True if the token is one of the words, separated by white space, of the string, or of any of the
nodes: C<//*[contains-token (@class,"note")]>.

=head3 ends-with (string, string)

True if the first string ends with the second one. Always true if the second one is empty.

=head3 string-join (node-set, string?)

Concatenate the string values of the nodes, in document order, separated by the second
argument (default is the empty string). All kinds of nodes are accepted: elements, attributes,
text, etc. Nodes whose value is empty count as items, and get a separator.

=head2 Values and numbers

=head3 distinct-values (node-set)

The first node, in document order, for each different string value. The standard returns the values.

=head3 min (node-set), max (node-set), avg (node-set)

Minimum, maximum and average of the values of the nodes, converted to numbers. The result is NaN if 
the node-set is empty, or if one of the values is not a number. 
Strings and dates are not supported.

=head3 abs (number)

Absolute value.

=head3 round-half-to-even (number, precision?)

Round to C<precision> decimals (default is 0, may be negative); a number exactly in the middle is 
rounded to the even neighbour. Most decimal fractions are not exact in binary: the number
written 1.005 is in fact slightly smaller, and is rounded to 1 with two decimals.

=head1 REGULAR EXPRESSIONS

Regular expressions have the syntax of the standard, not the one of Perl. They are translated and
executed by Perl. The main differences are:

=over 4

=item *

C<\w> is any character except punctuation, separators and control characters. The underscore is punctuation,
and does not match C<\w>.

=item *

C<\i> and C<\c> are the first and the next characters of an XML name; C<\I> and C<\C> are the opposite.

=item *

C<[a-z-[aeiou]]> is a subtraction; C<\p{IsGreek}> is a Unicode block.

=item *

C<$> only matches at the very end of the string, unless the flag C<m> is set; C<.> matches neither line feed nor
carriage return, unless the flag C<s> is set.

=item *

Other Perl constructs (C<\b>, look-ahead, possessive quantifiers, etc.) are errors.

=back

The flags are C<i> (ignore case), C<m> (multi-line), C<s> (dot matches all), C<x> (ignore white space in the
pattern) and C<q> (no special characters: pattern and replacement are plain strings).

=head1 SEE ALSO

L<XML::LibXML>, L<XML::LibXML::XPathContext>,
L<https://www.w3.org/TR/xpath-functions/>

=head1 AUTHOR

Philippe Marguinaud, E<lt>PHILOU@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2021-2026 by Philippe Marguinaud

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself, either Perl version 5.30.0 or,
at your option, any later version of Perl 5 you may have available.

=cut

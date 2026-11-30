use strict;
use warnings;
use Test::More tests => 2;
use XML::Parser;

# XML 1.0 section 4.6 says redefinitions of the predefined entities
# (amp, apos, gt, lt, quot) must use specific forms, e.g.
# <!ENTITY lt "&#38;#60;">. Expat has always ignored such declarations,
# conforming or not, and deliberately keeps doing so for backwards
# compatibility (libexpat/libexpat#1453). samples/REC-xml-19980210.xml
# relies on this with its non-conforming <!ENTITY lt "<"> (GH#300).

my $xml = <<'XML';
<!DOCTYPE doc [
  <!ENTITY amp  "bad">
  <!ENTITY apos "bad">
  <!ENTITY gt   "bad">
  <!ENTITY lt   "bad">
  <!ENTITY quot "bad">
]>
<doc>&amp;&apos;&gt;&lt;&quot;</doc>
XML

my $text = '';
my $p = XML::Parser->new( Handlers => { Char => sub { $text .= $_[1] } } );
ok( eval { $p->parse($xml); 1 }, 'bad redefinitions of predefined entities do not cause a parse error' )
  or diag $@;
is( $text, q{&'><"}, 'predefined entities keep their built-in values' );

use strict;
use warnings;

use Test::More;
use HTML::Entities::Lite qw(decode_entities);

for my $case (
  [ 'A &amp; B', 'A & B' ],
  [ '&lt;&gt;&quot;&apos;', qq{<>"'} ],
  [ '&eacute;', chr(233) ],
  [ '&Alpha;', chr(913) ],
  [ '&#65; &#x41;', 'A A' ],
  [ '&#x1F600;', chr(0x1F600) ],
  [ '&unknown;', '&unknown;' ],
  [ '&amp;amp;', '&amp;' ],
  [ '&#x110000;', '&#x110000;' ],
  [ '&#55296;', '&#55296;' ],
  [ '&#999999999999999999999999999;', '&#999999999999999999999999999;' ],
  [ '', '' ],
) {
  is( decode_entities( $case->[0] ), $case->[1], $case->[0] );
}

my $text = '&amp;';
is( decode_entities($text), '&', 'decoded copy' );
is( $text, '&amp;', 'input unchanged' );

done_testing;

1;

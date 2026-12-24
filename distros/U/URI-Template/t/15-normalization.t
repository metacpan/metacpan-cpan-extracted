use strict;
use warnings;

use Test::More tests => 13;

use_ok( 'URI::Template' );

# CVE-2026-158693: values must be encoded as given. Unicode normalization
# could turn them into different (and significant) ASCII text.

my $admin = "\x{FF41}\x{FF44}\x{FF4D}\x{FF49}\x{FF4E}";
my $admin_enc = '%EF%BD%81%EF%BD%84%EF%BD%8D%EF%BD%89%EF%BD%8E';

my @cases = (
    [ '/a/{v}/b', "\x{2025}", '/a/%E2%80%A5/b', 'two dot leader' ],
    [ '{v}',  $admin,     $admin_enc,    'fullwidth letters' ],
    [ '{+v}', "\x{FF1F}a\x{FF1D}b", '%EF%BC%9Fa%EF%BC%9Db', 'fullwidth ? and = with {+var}' ],
    [ '{#v}', "\x{FF1F}", '#%EF%BC%9F',  'fullwidth ? with {#var}' ],
    [ '{+v}', "%2F\x{2025}", '%2F%E2%80%A5', 'pct-encoded value kept with {+var}' ],
    [ '{v}',  "e\x{301}", 'e%CC%81',     'decomposed character' ],
    [ '{v}',  "\x{E9}",   '%C3%A9',      'composed character' ],
    [ '{v}',  "\xB2",     '%C2%B2',      'latin-1 superscript two' ],
    [ '{v}',  "\x{212A}", '%E2%84%AA',   'kelvin sign' ],
    [ '{v}',  [ 'a', "\x{2025}" ], 'a,%E2%80%A5', 'list element' ],
    [ '{?v*}', { $admin => "\x{2025}" }, "?$admin_enc=%E2%80%A5", 'map key and value' ],
);

for my $case ( @cases ) {
    my ( $template, $value, $expect, $name ) = @$case;
    is( URI::Template->new( $template )->process_to_string( v => $value ),
        $expect, $name );
}

is( URI::Template->new( '/a/{v}/b' )->process( v => "\x{2025}" )->as_string,
    '/a/%E2%80%A5/b', 'process()' );

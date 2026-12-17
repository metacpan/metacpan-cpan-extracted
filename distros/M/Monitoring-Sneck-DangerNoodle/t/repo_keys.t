#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use MIME::Base64 qw(decode_base64);
use Digest::SHA  qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::RepoKeys;

my $K = 'Monitoring::Sneck::DangerNoodle::RepoKeys';

# A throwaway ed25519 key, and its fingerprint as gpg prints it.
my $ARMORED = <<'EOF';
-----BEGIN PGP PUBLIC KEY BLOCK-----

mDMEat+ZDBYJKwYBBAHaRw8BAQdA7uqkpKKhSZEkqBqJBwKYJy90HlvjWTODbX3N
NA6eXNu0HFRlc3QgUmVwbyA8cmVwb0BleGFtcGxlLmNvbT6IkAQTFgoAOBYhBFJb
rbn+MeLynp/AOrBWjsS73yW8BQJq35kMAhsDBQsJCAcCBhUKCQgLAgQWAgMBAh4B
AheAAAoJELBWjsS73yW8mBwA/2bqN5HoimycrtpBVIDtPm/qhvXDfwCGSfhwjNQc
CEU0AQDbbd2OeB11jWlPK3dmPPEbu4zTYQdxIuGHZ0vM2vDGCg==
=p3Bx
-----END PGP PUBLIC KEY BLOCK-----
EOF
my $FINGERPRINT = '525BADB9FE31E2F29E9FC03AB0568EC4BBDF25BC';
my $BINARY
	= decode_base64(
	'mDMEat+ZDBYJKwYBBAHaRw8BAQdA7uqkpKKhSZEkqBqJBwKYJy90HlvjWTODbX3NNA6eXNu0HFRlc3QgUmVwbyA8cmVwb0BleGFtcGxlLmNvbT6IkAQTFgoAOBYhBFJbrbn+MeLynp/AOrBWjsS73yW8BQJq35kMAhsDBQsJCAcCBhUKCQgLAgQWAgMBAh4BAheAAAoJELBWjsS73yW8mBwA/2bqN5HoimycrtpBVIDtPm/qhvXDfwCGSfhwjNQcCEU0AQDbbd2OeB11jWlPK3dmPPEbu4zTYQdxIuGHZ0vM2vDGCg=='
	);
my $PEM
	= "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqwerty==\n-----END PUBLIC KEY-----\n";

is( $K->can('key_kind')->($ARMORED),           'pgp', 'armored key' );
is( $K->can('key_kind')->($PEM),               'pem', 'PEM key' );
is( $K->can('key_kind')->( "x\n" . $ARMORED ), undef, 'junk before' );
is( $K->can('key_kind')->( $PEM . $PEM ),      undef, 'two keys' );

is( $K->can('dearmor')->($ARMORED),                 $BINARY,                'dearmor' );
is( $K->can('armor')->($BINARY),                    $ARMORED,               'armor, checksum included' );
is( $K->can('fingerprint')->($ARMORED),             $FINGERPRINT,           'v4 fingerprint' );
is( $K->can('fingerprint')->($PEM),                 uc( sha256_hex($PEM) ), 'PEM fingerprint is the file SHA256' );
is( $K->can('normalize_fingerprint')->('52:5b ad'), '525BAD',               'normalized' );

is( $K->can('to_text')->($BINARY),                    $ARMORED, 'binary armored' );
is( $K->can('to_text')->( $ARMORED =~ s/\n/\r\n/gr ), $ARMORED, 'CRLF made LF' );
ok( !eval { $K->can('to_text')->('hello');        1 }, 'not a key' );
ok( !eval { $K->can('to_text')->("\x88\x01\x02"); 1 }, 'not a public key packet' );

# load
my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>:raw', "$dir/key.gpg" ) or die($OS_ERROR);
print $fh $BINARY;
close($fh);
is( $K->can('load')->( file => "$dir/key.gpg" ), $ARMORED, 'file read and armored' );
is(
	$K->can('load')
		->( file => "$dir/key.gpg", fingerprint => '525B ADB9 FE31 E2F2 9E9F  C03A B056 8EC4 BBDF 25BC' ),
	$ARMORED,
	'fingerprint as gpg prints it'
);
ok( !eval { $K->can('load')->( file => "$dir/key.gpg", fingerprint => 'AAAA' ); 1 }, 'wrong fingerprint' );
like( $EVAL_ERROR, qr/fingerprint is 525BADB9/, 'saying what it is' );
ok( !eval { $K->can('load')->( url  => 'https://example.com/key' ); 1 }, 'a URL needs a fingerprint' );
ok( !eval { $K->can('load')->( file => "$dir/nope" );               1 }, 'missing file' );
{
	no warnings 'redefine';
	local *Monitoring::Sneck::DangerNoodle::RepoKeys::fetch = sub { return $BINARY };
	is( $K->can('load')->( url => 'https://example.com/key', fingerprint => lc($FINGERPRINT) ), $ARMORED, 'fetched' );
}
ok( !eval { $K->can('fetch')->('gopher://example.com/key'); 1 }, 'only http and https' );

done_testing;

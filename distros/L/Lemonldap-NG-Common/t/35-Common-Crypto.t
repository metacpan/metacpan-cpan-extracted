use warnings;

# Before `make install' is performed this script should be runnable with
# `make test'. After `make install' it should work as `perl Lemonldap-NG-Common.t'

#########################

# change 'tests => 1' to 'tests => last_test_to_print';

use Test::More tests => 43;
use Digest::MD5 qw(md5 md5_hex md5_base64);
use Encode;
use MIME::Base64;
use Digest::SHA qw(sha256);
use strict;

BEGIN {
    use_ok('Lemonldap::NG::Common::Crypto');
}

#########################

# Insert your test code below, the Test::More module is used here so read
# its man page ( perldoc Test::More ) for help writing this test script.

my $c;

ok(
    $c = Lemonldap::NG::Common::Crypto->new(
        'lemonldap-ng-key', Crypt::Rijndael::MODE_CBC()
    ),
    'New object'
);
foreach my $i ( 1 .. 17 ) {
    my $s = '';
    $s = join( '', map { chr( int( rand(94) ) + 33 ) } ( 1 .. $i ) );
    ok( $c->decrypt( $c->encrypt($s) ) eq $s,
        "Test of base64 encrypting with $i characters string" )
      or diagErr( $s, $c->decrypt( $c->encrypt($s) ), $c->encrypt($s) );
}

my $data      = md5_hex(rand);
my $secondKey = md5(rand);
ok(
    $c->decryptHex( $c->encryptHex( $data, $secondKey ), $secondKey ) eq $data,
    "Test of hexadecimal encrypting"
  )
  or diagErr(
    $data,
    $c->decryptHex( $c->encryptHex( $data, $secondKey ), $secondKey ),
    $c->encryptHex( $data, $secondKey )
  );

# Test a long value, and replace carriage return by %0A
my $long = Lemonldap::NG::Common::Crypto::srandom()->randpattern( "s" x 1000 );
ok( $c->decrypt( $c->encrypt($long) ) eq $long,
    "Test of long value encrypting" )
  or diagErr(
    $long,
    $c->decryptHex( $c->encryptHex($long) ),
    $c->encryptHex($long)
  );

sub diagErr {
    diag "Expect: $_[0]\nGet   : $_[1]\nCipher: $_[2]";
}

# Character strings are encrypted as UTF-8, whatever their length (#3796)
my $wide   = "\x{1be}\x{465}\x{34c}\x{5dd}\x{5ed}\x{1e8}\x{133}\x{21d}";
my $cipher = eval { $c->encrypt($wide) };
is( $@, '', 'encrypt() does not die on a wide character string' )
  or diag $@;
is(
    $c->decrypt($cipher),
    Encode::encode_utf8($wide),
    'Wide character string comes back as UTF-8'
);
is(
    $c->decrypt( $c->encrypt("\x{38c}") ),
    Encode::encode_utf8("\x{38c}"),
    'Short wide character string comes back as UTF-8'
);

# Values encrypted by older versions are still accepted (#4027)
# (generated with the 2.23 module and the key 'lemonldap-ng-key')
is(
    $c->decrypt(
'fxrrXpFMrXpOy8mOYig9TtDG6Vr+C22Xok0lydrTwr3Mb30Tv4O3J7J2BMXxjLJ95rGtHK+xv4GUPySBOB6UjQ=='
    ),
    'legacy secret',
    'Legacy value is still decrypted'
);
is(
    $c->decrypt(
'rKjhmcrI4TO8YQhlJPFv05IIZuy/YtY09M39I/83QkfsrJEuvCctm8eTtYNg70EMxCCzpzvL+J8lvRWYurfgz+OQGkp8b8d6MRVMaugqFvzLf7osjLFt1tuxgLLNpKZlWW4MpKPqDXV9Bak12Nby5w=='
    ),
    'legacy value longer than sixteen bytes: 0123456789',
    'Long legacy value is still decrypted'
);

# A legacy value with a modified last byte is refused (#4027)
{
    my $legacy = decode_base64(
'fxrrXpFMrXpOy8mOYig9TtDG6Vr+C22Xok0lydrTwr3Mb30Tv4O3J7J2BMXxjLJ95rGtHK+xv4GUPySBOB6UjQ=='
    );
    substr( $legacy, -1, 1 ) ^= "\x01";
    ok( !defined $c->decrypt( encode_base64( $legacy, '' ) ),
        'Tampered legacy value is refused' );
    is( $Lemonldap::NG::Common::Crypto::msg,
        'Bad MAC', 'Tampered legacy value: Bad MAC' );
}

# Empty string
is( $c->decrypt( $c->encrypt('') ), '', 'Empty string round-trips' );

# Tampering is refused (#4027)
my $good = decode_base64( $c->encrypt('some secret value') );
my $len  = length $good;
foreach my $t ( [ IV => 0 ], [ ciphertext => 16 ], [ tag => $len - 1 ] ) {
    my $bad = $good;
    substr( $bad, $t->[1], 1 ) ^= "\x01";
    my $r = $c->decrypt( encode_base64( $bad, '' ) );
    ok( !defined $r, "Tampered $t->[0] is refused" );
    is( $Lemonldap::NG::Common::Crypto::msg,
        'Bad MAC', "Tampered $t->[0]: Bad MAC" );
}

# Cut attack on the old unkeyed sha256 check (#4027): the tail of a value
# built from chosen data must not be accepted
my $x       = "1234567890 REST" . "\0";
my $raw     = decode_base64( $c->encrypt( sha256($x) . $x ) );
my $refused = 0;
my $tries   = 0;
for ( my $o = 16 ; $o < length($raw) ; $o += 16 ) {
    $tries++;
    $refused++
      unless defined $c->decrypt( encode_base64( substr( $raw, $o ), '' ) );
}
is( $refused, $tries, 'Cut attack: every tail is refused' );

# Another key does not decrypt
my $c2 = Lemonldap::NG::Common::Crypto->new('another-key');
ok( !defined $c2->decrypt( $c->encrypt('some secret value') ),
    'Another key does not decrypt a new value' );
is( $Lemonldap::NG::Common::Crypto::msg, 'Bad MAC', 'Another key: Bad MAC' );

# Invalid input gives undef without warning
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    ok( !defined $c->decrypt($_), 'Invalid input gives undef' )
      foreach ( undef, '', 'abc', 'AAAA' );
    is( scalar @w, 0, 'No warning on invalid input' ) or diag @w;
}

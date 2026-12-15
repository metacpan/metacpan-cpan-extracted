#!perl
BEGIN
{
    use strict;
    use warnings;
    use lib './lib';
    use Test::More;
};

BEGIN
{
    eval { require Crypt::Cipher; Crypt::Cipher->VERSION('0.074'); 1 } or plan( skip_all => 'CryptX is not available' );
    eval { require Crypt::Misc; 1 } or plan( skip_all => 'Crypt::Misc is not available' );
    eval { require Crypt::PRNG; 1 } or plan( skip_all => 'Crypt::PRNG is not available' );
}

BEGIN
{
    use_ok( 'Cookie::Crypto' );
    use Crypt::Cipher ();
    use Crypt::Misc qw( encode_b64u decode_b64u );
    use Crypt::PRNG ();
};

use strict;
use warnings;

my @algos = qw( AES Anubis Blowfish CAST5 Camellia DES DES_EDE KASUMI Khazad MULTI2 Noekeon RC2 RC5 RC6 SAFERP SAFER_K128 SAFER_K64 SAFER_SK128 SAFER_SK64 SEED Skipjack Twofish XTEA IDEA Serpent );
my $random = Crypt::PRNG->new;
foreach my $algo ( @algos )
{
    subtest $algo => sub
    {
        my $key = $random->bytes( Crypt::Cipher::max_keysize( $algo ) );
        my $value = "A\0\xffB" x 20;
        my $context = 'cookie:session';
        my $sealed = Cookie::Crypto->seal( $value, $key, $algo, $context );
        like( $sealed, qr/\AC1\.[A-Za-z0-9_-]+\z/, 'Versioned envelope' );
        is( Cookie::Crypto->unseal( $sealed, $key, $algo, $context ), $value, 'Round trip' );
        isnt( Cookie::Crypto->seal( $value, $key, $algo, $context ), $sealed, 'Fresh salt and IV' );
        my $empty = Cookie::Crypto->seal( '', $key, $algo, $context );
        is( Cookie::Crypto->unseal( $empty, $key, $algo, $context ), '', 'Authenticated empty value' );
        my $other_key = $key;
        substr( $other_key, -1, 1 ) ^= "\x01";
        ok( !defined( Cookie::Crypto->unseal( $sealed, $other_key, $algo, $context ) ), 'Wrong key rejected' );
        ok( !defined( Cookie::Crypto->unseal( $sealed, $key, $algo, 'cookie:other' ) ), 'Wrong context rejected' );
        my $encoded = substr( $sealed, 3 );
        my $raw = decode_b64u( $encoded );
        ok( defined( $raw ), 'Envelope decodes' ) or BAIL_OUT( 'Cannot test envelope tampering' );
        my $block_len = Crypt::Cipher::blocksize( $algo );
        foreach my $offset ( 0, 15, 16, 15 + $block_len, 16 + $block_len, length( $raw ) - 33, length( $raw ) - 1 )
        {
            my $modified = $raw;
            substr( $modified, $offset, 1 ) ^= "\x01";
            ok( !defined( Cookie::Crypto->unseal( 'C1.' . encode_b64u( $modified ), $key, $algo, $context ) ), "Tampering rejected at byte $offset" );
        }
    };
}
my $key = $random->bytes(32);
my $sealed = Cookie::Crypto->seal( 'private', $key, 'AES', 'jar:json' );
foreach my $invalid ( '', 'ordinary text', 'C0.' . substr( $sealed, 3 ), $sealed . '=', 'C1.A', substr( $sealed, 0, -5 ), $sealed . "\n" )
{
    ok( !defined( Cookie::Crypto->unseal( $invalid, $key, 'AES', 'jar:json' ) ), 'Invalid or legacy format rejected' );
}
ok( !defined( Cookie::Crypto->unseal( $sealed, $key, 'Camellia', 'jar:json' ) ), 'Wrong algorithm rejected' );
ok( !defined( Cookie::Crypto->unseal( $sealed, $key, 'AES', 'jar:lwp' ) ), 'Wrong file format rejected' );
ok( !defined( Cookie::Crypto->seal( 'private', 'short', 'AES', 'jar:json' ) ), 'Short key rejected' );

subtest 'Error contract' => sub
{
    my $result;
    my $ok = eval { $result = Cookie::Crypto->unseal( 'invalid', $key, 'AES', 'jar:json' ); 1 };
    ok( $ok, 'Invalid ciphertext does not throw' );
    ok( !defined( $result ), 'Failure returns undef' );
    isa_ok( scalar( Cookie::Crypto->error ), 'Module::Generic::Exception' );
    my @result = Cookie::Crypto->seal( 'value', 'short', 'AES', 'jar:json' );
    is( scalar( @result ), 0, 'Failure returns an empty list' );
    isa_ok( scalar( Cookie::Crypto->error ), 'Module::Generic::Exception' );
    $ok = eval { $result = Cookie::Crypto->seal( 'value', $key, 'invalid cipher', 'jar:json' ); 1 };
    ok( $ok, 'CryptX exceptions do not escape' );
    ok( !defined( $result ), 'Invalid cipher returns undef' );
    isa_ok( scalar( Cookie::Crypto->error ), 'Module::Generic::Exception' );
    ok( defined( Cookie::Crypto->seal( '', $key, 'AES', 'jar:json' ) ), 'Valid call after failure' );
    ok( !Cookie::Crypto->error, 'Previous error cleared' );
};

done_testing();

__END__

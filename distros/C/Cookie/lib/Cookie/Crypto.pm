##----------------------------------------------------------------------------
## Cookies API for Server & Client - ~/lib/Cookie/Crypto.pm
## Version v0.1.0
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/12/11
## Modified 2026/12/11
## You can use, copy, modify and  redistribute  this  package  and  associated
## files under the same terms as Perl itself.
##----------------------------------------------------------------------------
package Cookie::Crypto;
BEGIN
{
    use strict;
    use warnings;
    warnings::register_categories( 'Cookie' );
    use parent qw( Module::Generic );
    use Crypt::Cipher 0.074 ();
    use Crypt::KeyDerivation 0.074 qw( hkdf );
    use Crypt::Mac::HMAC 0.074 qw( hmac );
    use Crypt::Misc 0.074 qw( encode_b64u decode_b64u slow_eq );
    use Crypt::Mode::CBC 0.074 ();
    use Crypt::PRNG 0.074 ();
    our $VERSION = 'v0.1.0';
};

use strict;
use warnings;

sub seal { return( shift->_crypt( '_seal', @_ ) ); }

sub unseal { return( shift->_crypt( '_unseal', @_ ) ); }

# Convert exceptions from the cryptographic library to the usual error contract.
sub _crypt
{
    my( $self, $method, @args ) = @_;
    $self->clear_error;
    my $result;
    local $@;
    my $ok = eval
    {
        $result = $self->$method( @args );
        1;
    };
    if( !$ok )
    {
        return( $self->error( 'Cryptographic operation failed' ) );
    }
    return( $self->pass_error ) if( !defined( $result ) );
    return( $result );
}

# Each field is length-prefixed to distinguish algorithm and application context.
sub _frame
{
    shift( @_ );
    return( join( '', map { pack( 'N', length( $_ ) ) . $_ } @_ ) );
}

sub _keys
{
    my( $self, $key, $salt, $key_len, $info ) = @_;
    # HKDF separates the encryption key and the authentication key.
    my $material = hkdf( $key, $salt, 'SHA256', $key_len + 32, $info );
    return( substr( $material, 0, $key_len ), substr( $material, $key_len, 32 ) );
}

sub _octets
{
    my( $self, $value, $label ) = @_;
    if( !defined( $value ) )
    {
        return( $self->error( "$label is undefined" ) );
    }
    $value = "$value";
    if( !utf8::downgrade( $value, 1 ) )
    {
        return( $self->error( "$label must be an octet string" ) );
    }
    return( $value );
}

sub _parameters
{
    my( $self, $key, $algo, $context ) = @_;
    $key = $self->_octets( $key, 'Key' );
    return( $self->pass_error ) if( !defined( $key ) );
    $algo = $self->_octets( $algo, 'Algorithm' );
    return( $self->pass_error ) if( !defined( $algo ) );
    $context = $self->_octets( $context, 'Context' );
    return( $self->pass_error ) if( !defined( $context ) );
    my $cipher    = Crypt::Mode::CBC->new( $algo );
    my $key_len   = Crypt::Cipher::max_keysize( $algo );
    my $block_len = Crypt::Cipher::blocksize( $algo );
    if( length( $key ) < $key_len )
    {
        return( $self->error( "Key must contain at least $key_len octets for $algo" ) );
    }
    my $info = $self->_frame( 'Cookie authenticated encryption C1', $algo, $context );
    return( $cipher, $key, $key_len, $block_len, $info );
}

sub _seal
{
    my( $self, $value, $key, $algo, $context ) = @_;
    $value = $self->_octets( $value, 'Plaintext' );
    return( $self->pass_error ) if( !defined( $value ) );
    my( $cipher, $secret, $key_len, $block_len, $info ) = $self->_parameters( $key, $algo, $context );
    return( $self->pass_error ) if( !defined( $cipher ) );
    # A fresh generator avoids inheriting an already seeded generator after fork.
    my $random = Crypt::PRNG->new;
    my $salt = $random->bytes(16);
    my $iv = $random->bytes( $block_len );
    my( $enc_key, $mac_key ) = $self->_keys( $secret, $salt, $key_len, $info );
    my $body = $salt . $iv . $cipher->encrypt( $value, $enc_key, $iv );
    my $tag = hmac( 'SHA256', $mac_key, $info, $body );
    return( 'C1.' . encode_b64u( $body . $tag ) );
}

sub _unseal
{
    my( $self, $value, $key, $algo, $context ) = @_;
    $value = $self->_octets( $value, 'Ciphertext' );
    return( $self->pass_error ) if( !defined( $value ) );
    if( $value !~ /\AC1\.([A-Za-z0-9_-]+)\z/ )
    {
        return( $self->error( 'Unsupported or invalid encrypted data format' ) );
    }
    my $encoded = $1;
    my $data = decode_b64u( $encoded );
    if( !defined( $data ) || encode_b64u( $data ) ne $encoded )
    {
        return( $self->error( 'Invalid encrypted data format' ) );
    }
    my( $cipher, $secret, $key_len, $block_len, $info ) = $self->_parameters( $key, $algo, $context );
    return( $self->pass_error ) if( !defined( $cipher ) );
    my $cipher_len = length( $data ) - 16 - $block_len - 32;
    if( $cipher_len < $block_len || $cipher_len % $block_len )
    {
        return( $self->error( 'Invalid encrypted data format' ) );
    }
    my $salt = substr( $data, 0, 16 );
    my $iv   = substr( $data, 16, $block_len );
    my $tag  = substr( $data, -32 );
    my $body = substr( $data, 0, -32 );
    my( $enc_key, $mac_key ) = $self->_keys( $secret, $salt, $key_len, $info );
    # Authenticate the entire envelope before attempting CBC decryption.
    my $expected = hmac( 'SHA256', $mac_key, $info, $body );
    if( !slow_eq( $tag, $expected ) )
    {
        return( $self->error( 'Encrypted data authentication failed' ) );
    }
    my $ciphertext = substr( $body, 16 + $block_len );
    return( $cipher->decrypt( $ciphertext, $enc_key, $iv ) );
}

1;
# NOTE: POD
__END__

=encoding utf8

=head1 NAME

Cookie::Crypto - Internal authenticated encryption for Cookie and Cookie::Jar

=head1 SYNOPSIS

    use Cookie::Crypto ();
    use Crypt::PRNG ();

    my $key = Crypt::PRNG->new->bytes(32);
    my $sealed = Cookie::Crypto->seal( 'value', $key, 'AES', 'cookie:sid' );
    my $value = Cookie::Crypto->unseal( $sealed, $key, 'AES', 'cookie:sid' );

=head1 VERSION

    v0.1.0

=head1 DESCRIPTION

This internal module provides authenticated encryption for L<Cookie> and L<Cookie::Jar>. It uses CBC encryption with an encrypt-then-MAC construction. HKDF-SHA-256 derives separate encryption and authentication keys from the supplied key and a fresh random salt. A fresh random initialisation vector (IV) is generated for each encryption. HMAC-SHA-256 authenticates the version-specific context, salt, IV and ciphertext before any decryption is attempted.

The result is an ASCII string consisting of the prefix C<C1.> followed by the unpadded Base64URL encoding of the 16-octet salt, the algorithm-specific IV, the ciphertext and the 32-octet authentication tag, in that order.

This is an internal interface. Applications should ordinarily use the public interfaces provided by L<Cookie> and L<Cookie::Jar> instead.

=head1 FUNCTIONS

=head2 seal

    my $sealed = Cookie::Crypto->seal( $value, $key, $algo, $context );

Encrypts and authenticates the supplied value and returns the versioned envelope as an ASCII string. Empty values and arbitrary octet strings are supported. The key must be an octet string containing at least the maximum key size of the selected cipher, in octets. The entire supplied key is used by HKDF.

C<$algo> is an algorithm name supported by L<Crypt::Mode::CBC>. C<$context> is an octet string identifying the intended use of the encrypted data, such as a cookie name or jar format. The context is authenticated but is not stored in the envelope.

On failure, returns undef in scalar context or an empty list in list context and sets an exception object, accessible via C<Cookie::Crypto-E<gt>error>.

=head2 unseal

    my $value = Cookie::Crypto->unseal( $sealed, $key, $algo, $context );

Verifies the authentication tag and decrypts the supplied envelope. The key, algorithm name and context must match those used by L</seal>. Returns the original octet string, which may be empty.

On failure, returns undef in scalar context or an empty list in list context and sets an exception object, accessible via C<Cookie::Crypto-E<gt>error>. Legacy unauthenticated ciphertexts are not accepted.

=head1 SECURITY

Use a cryptographically random, application-specific key, and keep it secret. HKDF is not a password hashing function. AES is recommended for new applications. Support for legacy algorithms such as DES is retained for compatibility, but authentication does not remedy their inadequate confidentiality. Applications requiring textual Unicode data should encode it to octets before encryption and decode it after decryption.

The random IV is included in the authenticated envelope. A caller-supplied IV is neither required nor accepted by this interface. The legacy IV accessors of L<Cookie> remain available for API compatibility but no longer control encryption or decryption.

Previously encrypted cookies and jar files are incompatible with the new format and must be considered potentially compromised. Rotate affected keys, invalidate old cookies and recreate affected jars from trusted data. Do not fall back to unauthenticated decryption.

Authentication does not prevent replay of an otherwise valid envelope. Applications remain responsible for expiry and session invalidation.

=head1 AUTHOR

Jacques Deguest E<lt>jack@deguest.jpE<gt>

=head1 COPYRIGHT AND LICENCE

Copyright (c) 2026 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated files under the same terms as Perl itself.

=cut

##@file
# Extend Crypt::Rijndael to get several keys from a single secret key,
# add base64 encoding of binary data, and cipher hexadecimal data.

##@class
# Extend Crypt::Rijndael to get several keys from a single secret key,
# add base64 encoding of binary data, and cipher hexadecimal data.
# $Lemonldap::NG::Common::Crypto::msg contains Crypt::Rijndael errors.
package Lemonldap::NG::Common::Crypto;

use strict;
use Crypt::Rijndael;
use MIME::Base64;
use Digest::SHA;
use bytes;

our $VERSION = '2.24.0';
my ( $newIv, $randG, $hash );
$hash = \&Digest::SHA::sha256;

use constant HMAC_LENGTH => 32;
use constant IV_LENGTH   => 16;

# Build initialization vector subroutine
BEGIN {
    eval { require Crypt::URandom; Crypt::URandom::urandom(IV_LENGTH) };
    if ($@) {
        $newIv = sub {
            return bytes::substr( Digest::SHA::sha1( rand() . time . {} ),
                0, IV_LENGTH );
        };
        $randG = sub { return int( rand( $_[0] ) ) };
    }
    else {
        $newIv = sub { return Crypt::URandom::urandom(IV_LENGTH) };
        $randG = sub {
            return
              int( unpack( "C", Crypt::URandom::urandom(1) ) * $_[0] / 256 );
        };
    }
}

our $msg;

## @cmethod Lemonldap::NG::Common::Crypto new(string key, string mode)
# Constructor
# @param key key defined in LL::NG conf
# @param mode Crypt::Rijndael constant
# @return Lemonldap::NG::Common::Crypto object
sub new {
    my ( $class, $key, $mode ) = @_;
    $mode ||= Crypt::Rijndael::MODE_CBC();
    my $self = {
        key     => $key,
        mode    => $mode,
        ciphers => {}
    };
    return bless $self, $class;
}

## @method private Crypt::Rijndael _getCipher(string key)
# Returns a Crypt::Rijndael object whose key is mainKey ^ secondKey,
# where mainKey is defined in LL::NG conf,
# and secondKey is set in code so as to get different keys
# @param key that secondary key
# @return Crypt::Rijndael object
sub _getCipher {
    my ( $self, $key ) = @_;
    $key ||= "";
    $self->{ciphers}->{$key} ||=
      Crypt::Rijndael->new( $hash->( $self->{key}, $key ), $self->{mode} );
    return $self->{ciphers}->{$key};
}

## @method private list _v2Keys()
# Returns the Crypt::Rijndael object and the MAC key used by encrypt() and
# decrypt() (encrypt-then-MAC format, see #4027).
# Both keys are derived from the LL::NG key with HMAC-SHA256 and labels that
# are not used elsewhere. They differ from the legacy key (sha256(key . ''),
# see _getCipher), so a new value can never be read as a legacy one and a
# legacy value can never pass the MAC check.
# @return (Crypt::Rijndael object, MAC key)
sub _v2Keys {
    my ($self) = @_;
    my $key = $self->{key} // '';
    unless ( $self->{v2Cipher} ) {
        $self->{v2Cipher} =
          Crypt::Rijndael->new(
            Digest::SHA::hmac_sha256( 'LLNG encrypt v2', $key ),
            $self->{mode} );

        # Crypt::Rijndael->new cannot be resolved when first called from a
        # Safe compartment: Handler::Main::Jail calls encrypt() once outside
        # to build the cipher. Build the legacy one too, to read old values
        $self->_getCipher;
    }
    $self->{v2MacKey} //= Digest::SHA::hmac_sha256( 'LLNG mac v2', $key );
    return ( $self->{v2Cipher}, $self->{v2MacKey} );
}

## @method string encrypt(string data)
# Encrypt $data and return it in Base64 format
# Format: base64( IV(16) | CBC(zero padded data) | HMAC-SHA256(IV | CBC)(32) )
# (encrypt-then-MAC, with keys derived from the LL::NG key).
# A character string is encrypted as UTF-8: decrypt() returns its UTF-8
# bytes. Trailing NUL bytes of $data are not preserved (NUL padding)
# @param data data to encrypt
# @return encrypted data in Base64 format
sub encrypt {
    my ( $self, $data, $low ) = @_;

    # The cipher works on bytes
    $data //= '';
    utf8::encode($data) if utf8::is_utf8($data);

    # pad $data so that its length be multiple of 16 bytes
    my $l = bytes::length($data) % 16;
    $data .= "\0" x ( 16 - $l ) unless ( $l == 0 );

    my $iv =
      $low
      ? bytes::substr( Digest::SHA::sha1( rand() . time . {} ), 0, IV_LENGTH )
      : $newIv->();
    eval {
        my ( $cipher, $macKey ) = $self->_v2Keys;
        my $body = $iv . $cipher->set_iv($iv)->encrypt($data);
        $data =
          encode_base64( $body . Digest::SHA::hmac_sha256( $body, $macKey ),
            '' );
    };

    if ($@) {
        $msg = "Crypt::Rijndael error : $@";
        return undef;
    }
    else {
        $msg = '';
        chomp $data;
        return $data;
    }
}

## @method string decrypt(string data)
# Decrypt $data and return it
# Values in the encrypt-then-MAC format are checked before being decrypted.
# Values produced by older versions (IV | CBC(sha256(data) | data)) are still
# accepted.
# @param data data to decrypt in Base64 format
# @return decrypted data, or undef (see $msg)
sub decrypt {
    my ( $self, $data ) = @_;
    $data //= '';
    $data =~ s/%2B/\+/ig;
    $data =~ s/%2F/\//ig;
    $data =~ s/%3D/=/ig;
    $data =~ s/%0A/\n/ig;
    my $raw = decode_base64($data);

    if (   bytes::length($raw) < IV_LENGTH + HMAC_LENGTH
        or bytes::length($raw) % 16 )
    {
        $msg = "Bad MAC";
        return undef;
    }

    my ( $cipher, $macKey ) = eval { $self->_v2Keys };
    if ($@) {
        $msg = "Crypt::Rijndael error : $@";
        return undef;
    }
    my $body = bytes::substr( $raw, 0, bytes::length($raw) - HMAC_LENGTH );
    my $tag  = bytes::substr( $raw, -HMAC_LENGTH );

    # Constant time comparison: compare HMACs of both tags
    if (
        Digest::SHA::hmac_sha256( $tag, $macKey ) eq Digest::SHA::hmac_sha256(
            Digest::SHA::hmac_sha256( $body, $macKey ), $macKey
        )
      )
    {
        my $iv = bytes::substr( $body, 0, IV_LENGTH );
        my $out;
        eval {
            $out =
              $cipher->set_iv($iv)
              ->decrypt( bytes::substr( $body, IV_LENGTH ) );
        };
        if ($@) {
            $msg = "Crypt::Rijndael error : $@";
            return undef;
        }
        $msg = '';
        return _stripNul($out);
    }
    return $self->_decryptLegacy($raw);
}

## @method private string _decryptLegacy(string raw)
# Decrypt a value produced by versions older than 2.24:
# IV | CBC(sha256(data) | data)
# @param raw binary data (Base64 already decoded)
# @return decrypted data, or undef (see $msg)
sub _decryptLegacy {
    my ( $self, $data ) = @_;
    my $iv;
    $iv   = bytes::substr( $data, 0, IV_LENGTH );
    $data = bytes::substr( $data, IV_LENGTH );
    eval { $data = $self->_getCipher->set_iv($iv)->decrypt($data); };

    if ($@) {
        $msg = "Crypt::Rijndael error : $@";
        return undef;
    }
    my $hmac = bytes::substr( $data, 0, HMAC_LENGTH );
    $data = bytes::substr( $data, HMAC_LENGTH );
    if ( $hash->($data) ne $hmac ) {
        $msg = "Bad MAC";
        return undef;
    }
    $msg = '';
    return _stripNul($data);
}

# Remove the NUL padding
sub _stripNul {
    my ($data) = @_;

    # Obscure Perl re bug...
    $data .= "\0";
    $data =~ s/\0*$//;
    return $data;
}

## @method string encryptHex(string data, string key)
# Encrypt $data and return it in hexadecimal format
# Data must be hexadecimal and its length must be a multiple of 32
# the encrypted data have same length as the original data
# @param data data to encrypt
# @param key optional secondary key
# @return encrypted data in hexadecimal data
sub encryptHex {
    my ( $self, $data, $key ) = @_;
    return _cryptHex( $self, $data, $key, "encrypt" );
}

## @method string decryptHex(string data, string key)
# Decrypt $data and return it in hexadecimal format
# Data must be hexadecimal and its length must be a multiple of 32
# the decrypted data have same length as the encrypted data
# @param data data to decrypt
# @param key optional secondary key
# @return decrypted data in hexadecimal data
sub decryptHex {
    my ( $self, $data, $key ) = @_;
    return _cryptHex( $self, $data, $key, "decrypt" );
}

## @method private string _cryptHex (string data, string key, string sub)
# Auxiliary method to share code between encrypt and decrypt
# @param data data to decrypt
# @param key secondary key
# @param sub may be "encrypt" or "decrypt"
# @return decrypted data in hexadecimal data
sub _cryptHex {
    my ( $self, $data, $key, $sub ) = @_;
    unless ( $data =~ /^([0-9a-fA-F]{2})*$/ ) {
        $msg =
"Lemonldap::NG::Common::Crypto::${sub}Hex error : data is not hexadecimal";
        return undef;
    }

    # $data's length must be multiple of 32,
    # since Rijndael requires data length multiple of 16
    unless ( bytes::length($data) % 32 == 0 ) {
        $msg =
"Lemonldap::NG::Common::Crypto::${sub}Hex error : data length must be multiple of 32";
        return undef;
    }
    my $iv;
    if ( $sub eq 'encrypt' ) {
        $iv = $newIv->();
    }
    $data = pack "H*", $data;
    if ( $sub eq 'decrypt' ) {
        $iv   = bytes::substr( $data, 0, IV_LENGTH );
        $data = bytes::substr( $data, IV_LENGTH );
    }
    eval { $data = $self->_getCipher($key)->set_iv($iv)->$sub($data); };
    if ($@) {
        $msg = "Crypt::Rijndael error : $@";
        return undef;
    }
    if ( $sub eq 'encrypt' ) {
        $data = $iv . $data;
    }
    $msg  = "";
    $data = unpack "H*", $data;
    return $data;
}

sub srandom {
    eval { require String::Random };
    if ($@) {
        die 'Missing recommended dependency to String::Random';
    }
    return String::Random->new( rand_gen => $randG );
}

1;

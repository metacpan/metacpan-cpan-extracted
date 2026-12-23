package Lemonldap::NG::Common::JWT;
require Exporter;
our @ISA = qw(Exporter);
our @EXPORT_OK =
  qw(getAccessTokenSessionId getJWTHeader getJWTPayload getJWTSignature getJWTSignedData hashToken)
  ;    # symbols to export on request

use JSON;
use Digest::SHA  qw(sha256 sha384 sha512);
use MIME::Base64 qw/encode_base64 decode_base64 encode_base64url/;

our $VERSION = '2.24.0';

# Gets the Access Token session ID embedded in a LLNG-emitted JWT
sub getAccessTokenSessionId {
    my ($access_token) = @_;

    # Access Token is a JWT, extract the JTI field
    # and use it as session ID
    if ( index( $access_token, '.' ) > 0 ) {

        # Encrypted JWT: JTI is replicated in the JWE header
        my $data =
          ( ( $access_token =~ tr/.// ) == 4 )
          ? getJWTHeader($access_token)
          : getJWTPayload($access_token);
        if ( $data and $data->{jti} ) {
            return $data->{jti};
        }
        else {
            return;
        }
    }

    # Access Token is the session ID directly
    else {
        return $access_token;
    }
}

# Left half of the SHA-$level (256, 384 or 512) digest of $value, base64url
# encoded, as OIDC at_hash and c_hash: the portal stores it for JWT access
# tokens (sha256_hash) and the handler checks it, so they must compute it the
# same way. An unknown level gives an empty string
sub hashToken {
    my ( $value, $level ) = @_;
    my $digest = {
        256 => \&sha256,
        384 => \&sha384,
        512 => \&sha512,
    }->{ $level // 256 }
      or return '';
    my $hash = $digest->($value);
    return encode_base64url( substr( $hash, 0, length($hash) / 2 ), '' );
}

# Isolate and decode parts of a JWT
# @param jwt in serialized form
# @param part 0 for header, 1 for payload, 2 for signature
# @param json whether or not to decode as JSON
# @return JSON string
sub getJWTPart {
    my ( $jwt, $part ) = @_;
    my @jwt_parts = split( /\./, $jwt );
    return undef unless @jwt_parts > 1;
    my $json_hash;
    eval { $json_hash = from_json( decode_base64url( $jwt_parts[$part] ) ); };
    return undef if ($@);

    # JWT header and payload are JSON objects (RFC 7519 section 3). Refuse
    # scalar and array payloads instead of returning them to callers that
    # dereference the result as a hash
    return undef unless ref($json_hash) eq 'HASH';
    return $json_hash;
}

# Return the JWT data that has to be signed by the OP
# @param jwt serialized JWT
# @return the string data to pass to the signature method
sub getJWTSignedData {
    my ($jwt) = @_;
    my @jwt_parts = split( /\./, $jwt );
    return ( $jwt_parts[0] . "." . $jwt_parts[1] );
}

# Convenience method to get the decoded JWT header
# @param jwt JWT in serialized form
# @return Perl hash
sub getJWTHeader {
    my ($jwt) = @_;
    return getJWTPart( $jwt, 0 );
}

# Convenience method to get the decoded JWT payload
# @param jwt JWT in serialized form
# @return Perl hash
sub getJWTPayload {
    my ($jwt) = @_;
    return getJWTPart( $jwt, 1 );
}

sub getJWTSignature {
    my ($jwt) = @_;
    my @jwt_parts = split( /\./, $jwt );
    return $jwt_parts[2];
}

sub decode_base64url {
    my $s = shift;
    $s =~ tr[-_][+/];
    $s .= '=' while length($s) % 4;
    return decode_base64($s);
}

1;

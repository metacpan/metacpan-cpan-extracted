use strict;
use warnings;
use Test::More;
use MIME::Base64 qw(encode_base64url);
use Lemonldap::NG::Common::JWT
  qw(getJWTHeader getJWTPayload getAccessTokenSessionId hashToken);

sub jwt {
    my (@parts) = @_;
    return join( '.', map { encode_base64url($_) } @parts );
}

my $object_payload = jwt( '{"alg":"none"}', '{"sub":"dwho"}' );
is_deeply(
    getJWTPayload($object_payload),
    { sub => 'dwho' },
    'object payload is returned'
);

# Non-object JSON values are not valid JWT claims: callers dereference the
# result as a hash, so they must not be returned
for my $payload ( '[1,2,3]', '"openid"', '42', 'true', 'null' ) {
    my $token = jwt( '{"alg":"none"}', $payload );
    ok( !defined getJWTPayload($token), "payload $payload is refused" );
    ok(
        !defined getAccessTokenSessionId($token),
        "no session id for payload $payload"
    );
}

# The header must be a JSON object too
my $bad_header = jwt( '5', '{"sub":"dwho"}' );
ok( !defined getJWTHeader($bad_header),          'scalar header is refused' );
ok( !defined getJWTHeader( jwt( '[1]', '{}' ) ), 'array header is refused' );

# Access token session ID: jti of a JWS payload, or of a JWE header
is(
    getAccessTokenSessionId( jwt( '{"alg":"RS256"}', '{"jti":"abc"}', 'sig' ) ),
    'abc',
    'session id read from JWS payload'
);
is(
    getAccessTokenSessionId(
        jwt(
            '{"alg":"RSA-OAEP","enc":"A256GCM","jti":"def"}',
            'key', 'iv', 'ciphertext', 'tag'
        )
    ),
    'def',
    'session id read from JWE header'
);
is( getAccessTokenSessionId('ghi'), 'ghi', 'opaque access token' );

# Left half of the digest, base64url: OpenID Connect Core examples (at_hash,
# c_hash), then the other levels (computed independently)
is( hashToken( 'jHkWEdUXMU1BwAsC4vtUsZwnNvTIxEl0z9K3vx5KF0Y', 256 ),
    '77QmUPtjPfzWtF2AnpK9RQ', 'at_hash of the OIDC example' );
is(
    hashToken(
        'Qcb0Orv1zh30vL1MPRsbm-diHiMwcLyZvn1arpZv-Jxf_11jnpEX3Tgfvk', 256
    ),
    'LDktKdoQak3Pk0cnXxCltA',
    'c_hash of the OIDC example'
);
is( hashToken('jHkWEdUXMU1BwAsC4vtUsZwnNvTIxEl0z9K3vx5KF0Y'),
    '77QmUPtjPfzWtF2AnpK9RQ', 'SHA-256 by default' );
is( hashToken( 'abc', 384 ), 'ywB1P0WjXou1oD1pmsZQBycsMqsO3tFj', 'SHA-384' );
is( hashToken( 'abc', 512 ),
    '3a81oZNherrMQXNJriBBMRLm-k6JqX6iCp7u5ktV05o', 'SHA-512' );
is( hashToken( 'abc', 1 ), '', 'Unknown level' );

done_testing();

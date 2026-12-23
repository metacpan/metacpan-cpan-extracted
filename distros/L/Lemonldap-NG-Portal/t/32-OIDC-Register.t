use warnings;
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use JSON;

BEGIN {
    require 't/test-lib.pm';
    require 't/oidc-lib.pm';
}

my $debug = 'error';

# Dynamic registration resolves the hosts of the URIs that the portal
# requests: use a fake resolver, so that the tests need no DNS
require Lemonldap::NG::Portal::Plugins::OIDC::DynamicRegistration;
my $realResolveHost =
  \&Lemonldap::NG::Portal::Plugins::OIDC::DynamicRegistration::_resolveHost;
{
    no warnings 'redefine';
    my %hosts = (
        'localhost'          => [ '127.0.0.1', '::1' ],
        'client.example.org' => ['93.184.215.14'],
        'intranet.test'      => ['10.9.9.9'],
        'mixed.test'         => [ '93.184.215.14', '192.168.0.1' ],
    );
    *Lemonldap::NG::Portal::Plugins::OIDC::DynamicRegistration::_resolveHost =
      sub { @{ $hosts{ $_[0] } || [] } };
}
my $res;

# Helper to post registration data
sub post_register {
    my ( $op, $data ) = @_;
    my $json = JSON::to_json($data);
    return $op->_post(
        "/oauth2/register",
        IO::String->new($json),
        accept => 'application/json',
        length => length($json),
    );
}

# Helper to find the latest config file for a registered RP
sub get_registered_rp_conf {
    my ($conf_num) = @_;
    $conf_num //= 2;

    # Try requested number first, then fall back
    my $confFile;
    for my $n ( $conf_num, $conf_num - 1, $conf_num + 1 ) {
        my $f = "$main::tmpDir/lmConf-$n.json";
        if ( -f $f ) {
            $confFile = $f;
            last;
        }
    }
    die "No config file found" unless $confFile;
    my $conf = JSON::from_json(`cat $confFile`);
    my $rpId =
      ( grep { /^register-/ } keys %{ $conf->{oidcRPMetaDataOptions} } )[0];
    return ( $conf, $rpId, $confFile );
}

subtest "Confidential only mode (value=1)" => sub {

    ok( my $op = op(1), 'OP portal' );

    subtest "client_secret_basic registration" => sub {
        $res = post_register(
            $op,
            {
                application_type         => "web",
                redirect_uris            => [
                    "https://client.example.org/callback",
                    "https://client.example.org/callback2"
                ],
                client_name                => "My Example",
                logo_uri                   => "https://client.example.org/logo.png",
                subject_type               => "pairwise",
                token_endpoint_auth_method => "client_secret_basic",
            }
        );
        ok( $res->[0] == 201, "Return code is 201" );
        my $answer = JSON::from_json( $res->[2]->[0] );

        ok( defined $answer->{client_id},     "client_id in response" );
        ok( defined $answer->{client_secret},  "client_secret in response" );
        is( $answer->{token_endpoint_auth_method}, 'client_secret_basic',
            "token_endpoint_auth_method in response" );

        my ( $conf, $rpId, $confFile ) = get_registered_rp_conf(2);
        is( $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsClientID},
            $answer->{client_id}, "Client ID saved in configuration" );
        is( $conf->{oidcRPMetaDataOptionsExtraClaims}->{$rpId}
              ->{"extra_claim"},
            "extra_var", "Extra claim defined" );
        is( $conf->{oidcRPMetaDataExportedVars}->{$rpId}->{"extra_var"},
            "mail", "Extra variable defined" );
        is( $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsRequirePKCE},
            2, "RequirePKCE set to 2 (pkceOrSecret)" );
        unlink $confFile;
    };

    subtest "public client rejected" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "Public Client",
                token_endpoint_auth_method => "none",
            }
        );
        is( $res->[0], 400, "Public client rejected" );
    };

    subtest "private_key_jwt rejected" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "PKJ Client",
                token_endpoint_auth_method => "private_key_jwt",
                jwks_uri                   => "https://client.example.org/jwks",
            }
        );
        is( $res->[0], 400, "private_key_jwt rejected" );
    };

    subtest "unsupported auth method rejected" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "Bad Method",
                token_endpoint_auth_method => "tls_client_auth",
            }
        );
        is( $res->[0], 400, "Unsupported method rejected" );
    };

    # RFC 7591 section 2: request_uris is an array of strings
    subtest "malformed request_uris rejected" => sub {
        for my $request_uris ( "/", {}, [ [] ], [ {} ], [undef], [""] ) {
            my $desc = JSON::to_json( $request_uris, { allow_nonref => 1 } );
            $res = post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => "Bad request_uris",
                    request_uris  => $request_uris,
                }
            );
            is( $res->[0], 400, "request_uris $desc rejected" );
            like( $res->[2]->[0],
                qr/invalid_client_metadata/,
                "request_uris $desc: invalid_client_metadata" );
        }
    };

    subtest "valid request_uris accepted" => sub {
        my @request_uris = (
            "https://client.example.org/request1",
            "https://client.example.org/request2"
        );
        $res = post_register(
            $op,
            {
                redirect_uris => ["https://client.example.org/callback"],
                client_name   => "Good request_uris",
                request_uris  => \@request_uris,
            }
        );
        is( $res->[0], 201, "Return code is 201" );
        my $answer = JSON::from_json( $res->[2]->[0] );
        is_deeply( $answer->{request_uris},
            \@request_uris, "request_uris in response" );

        my ( $conf, $rpId, $confFile ) = get_registered_rp_conf(2);
        is(
            $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsRequestUris},
            join( ' ', @request_uris ),
            "request_uris saved in configuration"
        );
        unlink $confFile;
    };

    # RFC 7591 section 2: client metadata is a JSON object
    subtest "JSON array body rejected" => sub {
        foreach my $json ( '[]', '[{}]' ) {
            $res = $op->_post(
                "/oauth2/register",
                IO::String->new($json),
                accept => 'application/json',
                length => length($json),
            );
            is( $res->[0], 400, "$json rejected" );
            is( eval { JSON::from_json( $res->[2]->[0] )->{error} },
                'invalid_client_metadata',
                "$json: error is invalid_client_metadata" );
        }
    };
};

reset_tmpdir();

subtest "All clients mode (value=2)" => sub {

    ok( my $op = op(2), 'OP portal' );

    subtest "public client accepted" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "Public Client",
                token_endpoint_auth_method => "none",
            }
        );
        is( $res->[0], 201, "Public client accepted" );
        my $answer = JSON::from_json( $res->[2]->[0] );

        ok( !defined $answer->{client_secret}, "No client_secret" );
        is( $answer->{token_endpoint_auth_method}, 'none',
            "token_endpoint_auth_method=none" );

        my ( $conf, $rpId, $confFile ) = get_registered_rp_conf(2);
        is( $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsPublic},
            1, "Public flag set" );
        is( $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsRequirePKCE},
            2, "RequirePKCE set to 2" );
        unlink $confFile;
    };

    subtest "private_key_jwt without jwks_uri rejected" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "PKJ No JWKS",
                token_endpoint_auth_method => "private_key_jwt",
            }
        );
        is( $res->[0], 400, "Rejected without jwks_uri" );
    };

    subtest "private_key_jwt with jwks_uri accepted" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "PKJ Client",
                token_endpoint_auth_method => "private_key_jwt",
                jwks_uri                   => "https://client.example.org/jwks",
            }
        );
        is( $res->[0], 201, "Accepted with jwks_uri" );
        my $answer = JSON::from_json( $res->[2]->[0] );

        ok( !defined $answer->{client_secret}, "No client_secret" );
        is( $answer->{token_endpoint_auth_method}, 'private_key_jwt',
            "token_endpoint_auth_method=private_key_jwt" );

        my ( $conf, $rpId, $confFile ) = get_registered_rp_conf(3);
        is( $conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsJwksUri},
            'https://client.example.org/jwks', "jwks_uri saved" );
        ok( !$conf->{oidcRPMetaDataOptions}->{$rpId}
              ->{oidcRPMetaDataOptionsPublic},
            "Not marked as public" );
    };

    subtest "client_secret_jwt generates a secret" => sub {
        $res = post_register(
            $op,
            {
                redirect_uris            => ["https://client.example.org/callback"],
                client_name                => "CS JWT Client",
                token_endpoint_auth_method => "client_secret_jwt",
            }
        );
        is( $res->[0], 201, "Accepted" );
        my $answer = JSON::from_json( $res->[2]->[0] );

        ok( defined $answer->{client_secret}, "client_secret present" );
        is( $answer->{token_endpoint_auth_method}, 'client_secret_jwt',
            "token_endpoint_auth_method=client_secret_jwt" );
    };

    subtest "logout, logo and JWKS URIs must be http(s) URLs" => sub {
        my @bad = (
            [ frontchannel_logout_uri => 'https://client.example.org/"><b>' ],
            [ frontchannel_logout_uri => 'https://client.example.org/<b>' ],
            [ frontchannel_logout_uri => 'javascript:alert(1)' ],
            [ frontchannel_logout_uri => ['https://client.example.org/'] ],
            [ frontchannel_logout_uri => 'https://client.example.org;a/' ],
            [ frontchannel_logout_uri => 'https://client.example.org,a/' ],
            [ frontchannel_logout_uri => 'https://client.example.org%3Ba/' ],
            [ backchannel_logout_uri  => 'file:///etc/passwd' ],
            [ logo_uri                => 'data:image/png;base64,AAAA' ],
            [ jwks_uri                => { url => 'https://x/' } ],
        );
        foreach (@bad) {
            my ( $field, $value ) = @$_;
            $res = post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => "Bad URI",
                    $field        => $value,
                }
            );
            is( $res->[0], 400, "Bad $field rejected" );
            like(
                $res->[2]->[0],
                qr/invalid_client_metadata/,
                "Error is invalid_client_metadata"
            );
        }

        $res = post_register(
            $op,
            {
                redirect_uris => ["https://client.example.org/callback"],
                client_name   => "Front-channel logout",
                frontchannel_logout_uri =>
                  "https://client.example.org/logout;x?a=1&b=2,3",
            }
        );
        is( $res->[0], 201, "Valid frontchannel_logout_uri accepted" );
    };

    # #3858
    subtest "client_name must be a string without control characters" => sub {
        foreach my $name ( ["x"], { x => 1 }, "a\nb", "a\x00b" ) {
            my $desc = JSON::to_json( $name, { allow_nonref => 1 } );
            $res = post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => $name,
                }
            );
            is( $res->[0], 400, "client_name $desc rejected" );
            like( $res->[2]->[0],
                qr/invalid_client_metadata/,
                "client_name $desc: invalid_client_metadata" );
        }

        # Legitimate names (apostrophe, ampersand, accents) must be accepted:
        # this is why checkXSSAttack is not applied to client_name
        foreach my $name ( "Joe's app", "Caf\x{e9} & Co" ) {
            $res = post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => $name,
                }
            );
            is( $res->[0], 201, "client_name '$name' accepted" );
        }
    };

    # #3838: the portal requests these URIs itself
    subtest "URIs requested by the portal: no wildcard, no internal host" =>
      sub {
        my @bad = (
            [ request_uris => ['*'] ],
            [ request_uris => ['https://client.example.org/*'] ],
            [ request_uris => ['/relative'] ],
            [ request_uris => [ ['https://client.example.org/'] ] ],
            [ request_uris => ['http://10.0.0.5/request.jwt'] ],
            [ request_uris => ['http://2130706433/request.jwt'] ],
            [ request_uris => ['http://0x7f.1/request.jwt'] ],
            [ request_uris => ['http://user@192.168.1.1/request.jwt'] ],
            [ jwks_uri     => 'http://169.254.169.254/latest' ],
            [ jwks_uri     => 'http://[::1]/jwks' ],
            [ jwks_uri     => 'http://[::ffff:10.0.0.5]/jwks' ],
            [ jwks_uri     => 'http://[fd00::1]/jwks' ],
            [ backchannel_logout_uri => 'http://localhost:8080/logout' ],
            [ backchannel_logout_uri => 'http://127.0.0.1/logout' ],
            [ backchannel_logout_uri => 'http://172.16.0.1/logout' ],
            [ jwks_uri               => 'http://[2001:db8::1]/jwks' ],
            [ jwks_uri               => 'http://[2001:2::1]/jwks' ],
            [ jwks_uri               => 'http://[3fff::1]/jwks' ],
            [ jwks_uri               => 'http://[5f00::1]/jwks' ],
            [ jwks_uri               => 'https://intranet.test/jwks' ],
            [ jwks_uri               => 'https://mixed.test/jwks' ],
            [ jwks_uri               => 'https://nxdomain.test/jwks' ],
            [ jwks_uri               => "https://client.example.org/\n" ],
            [ jwks_uri               => "https://client.example.org/\njwks" ],
            [ jwks_uri               => "https://client.example.org/'jwks" ],
            [ jwks_uri               => 'https://client.example.org/%3Cjwks' ],
            [ jwks_uri     => 'https://client.example.org/%253Cjwks' ],
            [ jwks_uri     => 'https://client.example.org/%00jwks' ],
            [ request_uris => [ ('https://client.example.org/r') x 21 ] ],
        );
        foreach (@bad) {
            my ( $field, $value ) = @$_;
            my $desc = JSON::to_json( $value, { allow_nonref => 1 } );
            $res = post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => "Internal URI",
                    $field        => $value,
                }
            );
            is( $res->[0], 400, "$field $desc rejected" );
            like( $res->[2]->[0],
                qr/invalid_client_metadata/,
                "$field $desc: invalid_client_metadata" );
        }

        # Browser-side URIs may target the loopback interface (native apps)
        $res = post_register(
            $op,
            {
                redirect_uris           => ["http://127.0.0.1/callback"],
                client_name             => "Native app",
                frontchannel_logout_uri => "http://127.0.0.1/logout",
                request_uris            => ["https://8.8.8.8/request.jwt"],
            }
        );
        is( $res->[0], 201,
            "Loopback redirect and front-channel URIs, public IP accepted" );

        # A userinfo is not a problem: LWP requests the same host
        $res = post_register(
            $op,
            {
                redirect_uris => ["https://client.example.org/callback"],
                client_name   => "Userinfo",
                jwks_uri      => 'https://user@client.example.org/jwks',
                request_uris  =>
                  [ map { "https://client.example.org/r$_" } 1 .. 20 ],
            }
        );
        is( $res->[0], 201, "Userinfo on a public host, 20 request_uris" );
      };
};

subtest "Allowed networks" => sub {
    my $register = sub {
        my ( $op, $field, $value ) = @_;
        return post_register(
            $op,
            {
                redirect_uris => ["https://client.example.org/callback"],
                client_name   => "Allowed networks",
                $field        => $value,
            }
        )->[0];
    };

    ok(
        my $op = op(
            2,
            oidcServiceDynamicRegistrationAllowedNetworks =>
              'public 10.1.0.0/16 192.168.1.10 fd00::/8',
        ),
        'OP portal with public and internal networks'
    );
    is( $register->( $op, jwks_uri => 'https://8.8.8.8/jwks' ),
        201, 'Public address accepted' );
    is( $register->( $op, jwks_uri => 'https://client.example.org/jwks' ),
        201, 'Name resolving to a public address accepted' );
    is( $register->( $op, jwks_uri => 'https://10.1.2.3/jwks' ),
        201, 'Address in an allowed network accepted' );
    is( $register->( $op, jwks_uri => 'https://192.168.1.10/jwks' ),
        201, 'Allowed single address accepted' );
    is( $register->( $op, backchannel_logout_uri => 'http://[fd00::1]/logout' ),
        201, 'Allowed IPv6 network accepted' );
    is( $register->( $op, jwks_uri => 'https://10.2.0.1/jwks' ),
        400, 'Other private address refused' );
    is( $register->( $op, jwks_uri => 'https://192.168.1.11/jwks' ),
        400, 'Neighbour of an allowed address refused' );
    is( $register->( $op, jwks_uri => 'http://localhost/jwks' ),
        400, 'localhost refused' );
    is( $register->( $op, request_uris => ['https://10.1.2.3/*'] ),
        400, 'Wildcard refused even in an allowed network' );

    ok(
        $op = op( 2, oidcServiceDynamicRegistrationAllowedNetworks => '10.0.0.0/8' ),
        'OP portal with an internal network only'
    );
    is( $register->( $op, jwks_uri => 'https://intranet.test/jwks' ),
        201, 'Name resolving to the allowed network accepted' );
    is( $register->( $op, jwks_uri => 'https://8.8.8.8/jwks' ),
        400, 'Public address refused without "public"' );
    is( $register->( $op, jwks_uri => 'https://client.example.org/jwks' ),
        400, 'Name resolving to a public address refused' );

    ok(
        $op = op(
            2, oidcServiceDynamicRegistrationAllowedNetworks => '0.0.0.0/0 ::/0'
        ),
        'OP portal allowing every network'
    );
    is( $register->( $op, request_uris => ['http://127.0.0.1/req'] ),
        201, 'Loopback accepted' );
    is( $register->( $op, jwks_uri => 'http://localhost/jwks' ),
        201, 'localhost accepted' );
    is( $register->( $op, jwks_uri => 'http://[::ffff:10.0.0.5]/jwks' ),
        201, 'IPv4-mapped address accepted' );
    is( $register->( $op, jwks_uri => 'https://nxdomain.test/jwks' ),
        400, 'Unresolvable name refused' );
    is( $register->( $op, request_uris => ['*'] ),
        400, 'Wildcard still refused' );

    ok( $op = op( 2, oidcServiceDynamicRegistrationAllowedNetworks => '' ),
        'OP portal allowing no network' );
    is( $register->( $op, jwks_uri => 'https://8.8.8.8/jwks' ),
        400, 'Public address refused' );
    is(
        post_register(
            $op,
            {
                redirect_uris => ["http://127.0.0.1/callback"],
                client_name   => "No fetched URI",
            }
        )->[0],
        201,
        'Client without fetched URI accepted'
    );
};

# The characters of these URIs are checked even if checkXSS is disabled
subtest "Fetched URIs checked without checkXSS" => sub {
    ok( my $op = op( 2, checkXSS => 0 ), 'OP portal without checkXSS' );
    foreach my $uri (
        "https://client.example.org/'jwks",
        'https://client.example.org/%3Cjwks'
      )
    {
        is(
            post_register(
                $op,
                {
                    redirect_uris => ["https://client.example.org/callback"],
                    client_name   => "No checkXSS",
                    jwks_uri      => $uri,
                }
            )->[0],
            400,
            "$uri refused"
        );
    }
};

# Every special-purpose range is excluded from "public"
subtest "Special-purpose addresses" => sub {
    ok( my $op = op(2), 'OP portal' );
    my $plugin = $op->p->loadedModules->{
        'Lemonldap::NG::Portal::Plugins::OIDC::DynamicRegistration'};
    ok( $plugin, 'Got dynamic registration plugin' );
    foreach ( qw(
        0.1.2.3 10.1.2.3 100.64.0.1 127.0.0.1 169.254.169.254 172.16.0.1
        192.0.0.1 192.0.2.1 192.31.196.1 192.52.193.1 192.88.99.1 192.168.1.1
        192.175.48.1 198.18.0.1 198.51.100.1 203.0.113.1 224.0.0.1
        240.0.0.1 255.255.255.255
        ::1 :: ::ffff:8.8.8.8 64:ff9b::808:808 64:ff9b:1::1 100::1
        100:0:0:1::1 2001::1 2001:2::1 2001:db8::1 2002::1 2620:4f:8000::1
        3fff::1 5f00::1 fc00::1 fd00::1 fe80::1 fe80::1%eth0 fec0::1 ff02::1
        )
      )
    {
        ok( !$plugin->_isAllowedAddress($_), "$_ is not public" );
    }
    foreach ( qw(
        8.8.8.8 1.1.1.1 192.0.3.1 192.167.255.255 198.20.0.1 223.255.255.254
        2a00:1450::1 2001:200::1 2620:4f:8001::1 2003::1
        )
      )
    {
        ok( $plugin->_isAllowedAddress($_), "$_ is public" );
    }
};

# A malformed network is ignored (and logged), the other ones still apply
subtest "Malformed allowed network" => sub {
    ok(
        my $op = op(
            2,
            oidcServiceDynamicRegistrationAllowedNetworks =>
              'public 10.1.0.0/33 internal'
        ),
        'OP portal with malformed networks'
    );
    my $register = sub {
        post_register(
            $op,
            {
                redirect_uris => ["https://client.example.org/callback"],
                client_name   => "Malformed network",
                jwks_uri      => $_[0],
            }
        )->[0];
    };
    is( $register->('https://8.8.8.8/jwks'), 201, 'Public address accepted' );
    is( $register->('https://10.1.2.3/jwks'), 400,
        'Malformed network ignored' );
};

# The real resolver (the other tests use a fake one): no DNS query needed
subtest "Host resolution" => sub {
    my @ips = $realResolveHost->('localhost');
    ok(
        ( grep { $_ eq '127.0.0.1' or $_ eq '::1' } @ips ),
        'localhost resolves to a loopback address'
    ) or explain \@ips;
    is_deeply( [ $realResolveHost->('127.0.0.1') ],
        ['127.0.0.1'], 'An IPv4 address resolves to itself' );
    is_deeply( [ $realResolveHost->('::1') ],
        ['::1'], 'An IPv6 address resolves to itself' );
};

subtest "Dynamic registration disabled (value=0)" => sub {

    ok( my $op = op(0), 'OP portal' );

    $res = post_register(
        $op,
        {
            redirect_uris => ["https://client.example.org/callback"],
            client_name   => "Disabled registration",
        }
    );

    # RFC 7591 section 3.2.2 defines no error code for a disabled endpoint:
    # this is neither a client error nor a server failure
    is( $res->[0], 403, "Registration endpoint is forbidden" );
    like(
        $res->[2]->[0],
        qr/Dynamic registration is not allowed/,
        "Reason is given, no OAuth error code"
    );
};

# #3858: client metadata is displayed on the consent page and in the
# "Consents" tab of the menu, it must be HTML-escaped there
reset_tmpdir();

subtest "Registered client metadata is HTML-escaped" => sub {
    my $client_name = '<img src=x onerror=alert(1)>';

    # checkXSS=0 lets quotes through logo_uri, as for a client registered
    # before #3827
    my $logo_uri = 'https://client.example.org/logo.png?a="onerror="alert(1)';
    my $redirect_uri = 'https://client.example.org/callback';

    # Use only the RP stored in configuration, not the one given in ini
    ok(
        my $op = op(
            2,
            checkXSS                   => 0,
            oidcRPMetaDataOptions      => undef,
            oidcRPMetaDataExportedVars => undef,
            oidcRPMetaDataMacros       => undef,
        ),
        'OP portal'
    );

    $res = post_register(
        $op,
        {
            redirect_uris => [$redirect_uri],
            client_name   => $client_name,
            logo_uri      => $logo_uri,
        }
    );
    is( $res->[0], 201, "Client registered" );
    my $client_id = JSON::from_json( $res->[2]->[0] )->{client_id};
    $op->p->HANDLER->checkConf(1);

    my $id = login( $op, 'french' );
    $res = authorize(
        $op, $id,
        {
            response_type => 'code',
            scope         => 'openid',
            client_id     => $client_id,
            state         => 'xyz',
            redirect_uri  => $redirect_uri,
        }
    );
    expectOK($res);
    my $body = $res->[2]->[0];
    like(
        $body,
qr#<img src="https://client\.example\.org/logo\.png\?a=&quot;onerror=&quot;alert\(1\)"#,
        "Consent page: logo URL is escaped"
    );
    like(
        $body,
        qr/trspan="oidcConsent,&lt;img src=x onerror=alert\(1\)&gt;"/,
        "Consent page: client name is escaped"
    );
    unlike( $body, qr/a="onerror|<img src=x/, "Consent page: no injection" );

    # Accept consent
    my ( $host, $url, $query ) = expectForm( $res, '#', undef, 'confirm' );
    $res = $op->_post(
        "/oauth2/authorize",
        IO::String->new($query),
        accept => 'text/html',
        cookie => "lemonldap=$id",
        length => length($query),
    );
    expectRedirection( $res, qr#^\Q$redirect_uri\E\?.*code=# );

    # "Consents" tab of the menu
    $res = $op->_get( '/', accept => 'text/html', cookie => "lemonldap=$id" );
    expectOK($res);
    $body = $res->[2]->[0];
    like(
        $body,
        qr#<td>&lt;img src=x onerror=alert\(1\)&gt;</td>#,
        "Consents tab: client name is escaped"
    );
    unlike( $body, qr/<img src=x/, "Consents tab: no injection" );
};

clean_sessions();
done_testing();

sub op {
    my ( $dynreg_level, %override ) = @_;
    $dynreg_level //= 1;
    my $ini = {
        logLevel                        => $debug,
        domain                          => 'idp.com',
        portal                          => 'http://auth.op.com/',
        authentication                  => 'Demo',
        userDB                          => 'Same',
        issuerDBOpenIDConnectActivation => 1,
        issuerDBOpenIDConnectRule       => '$uid eq "french"',
        oidcRPMetaDataExportedVars      => {
            rp => {
                email       => "mail",
                family_name => "extract_sn",
                name        => "cn"
            }
        },
        oidcServiceDynamicRegistrationExportedVars => { "extra_var" => "mail" },
        oidcServiceDynamicRegistrationExtraClaims  =>
          { "extra_claim" => "extra_var" },
        oidcServiceAllowHybridFlow            => 1,
        oidcServiceAllowImplicitFlow          => 1,
        oidcServiceAllowDynamicRegistration   => $dynreg_level,
        oidcServiceAllowAuthorizationCodeFlow => 1,
        oidcRPMetaDataMacros                  => {
            rp => {
                extract_sn => '(split(/\s/, $cn))[1]',
            }
        },
        oidcRPMetaDataOptions => {
            rp => {
                oidcRPMetaDataOptionsDisplayName           => "RP",
                oidcRPMetaDataOptionsIDTokenExpiration     => 3600,
                oidcRPMetaDataOptionsClientID              => "rpid",
                oidcRPMetaDataOptionsIDTokenSignAlg        => "HS512",
                oidcRPMetaDataOptionsBypassConsent         => 1,
                oidcRPMetaDataOptionsClientSecret          => "rpsecret",
                oidcRPMetaDataOptionsUserIDAttr            => "",
                oidcRPMetaDataOptionsAccessTokenExpiration => 3600,
            }
        },
        oidcOPMetaDataOptions           => {},
        oidcOPMetaDataJSON              => {},
        oidcOPMetaDataJWKS              => {},
        oidcServiceMetaDataAuthnContext => {
            'loa-4' => 4,
            'loa-1' => 1,
            'loa-5' => 5,
            'loa-2' => 2,
            'loa-3' => 3
        },
        oidcServicePrivateKeySig => oidc_key_op_private_sig,
        oidcServicePublicKeySig  => oidc_cert_op_public_sig,
    };

    # undef removes a parameter from ini
    foreach ( keys %override ) {
        if ( defined $override{$_} ) { $ini->{$_} = $override{$_} }
        else                         { delete $ini->{$_} }
    }
    return LLNG::Manager::Test->new( { ini => $ini } );
}

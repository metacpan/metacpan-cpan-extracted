use warnings;
use Test::More;
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use XML::LibXML;
use POSIX                    qw(strftime);
use IO::Compress::RawDeflate qw(rawdeflate);

BEGIN {
    require 't/test-lib.pm';
    require 't/saml-lib.pm';
}

my $debug = 'error';
my ( $issuer, $sp, $res );

# Redefine LWP methods for tests
LWP::Protocol::PSGI->register( denyLwpRequests() );

SKIP: {
    eval "use Lasso";
    if ($@) {
        skip 'Lasso not found';
    }

    # Initialization
    $issuer = register( 'issuer', \&issuer );
    $sp     = register( 'sp',     \&sp );

    subtest "SP-initiated flow, unauthorized user" => sub {

        # SP-initiated flow
        my $res;
        ok(
            $res = $sp->_get(
                '/', accept => 'text/html',
            ),
            'Unauth SP request'
        );
        expectOK($res);
        my ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );
        my $pdata_hash = expectPdata($res);
        is( $pdata_hash->{genRequestHookCalled},
            1, 'samlGenerateRequestHook called' );

        # Push SAML request to IdP
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                length => length($s)
            ),
            'Post SAML request to IdP'
        );
        expectOK($res);
        my $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
        my $rawCookie = getHeader( $res, 'Set-Cookie' );
        ok( $rawCookie =~ /;\s*SameSite=None/, 'Found SameSite=None' );

        # Try to authenticate with an unauthorized user to IdP
        $s = "user=dwho&password=dwho&$s";
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => $pdata,
                length => length($s),
            ),
            'Post authentication'
        );
        ok( $res->[2]->[0] =~ /trmsg="89"/, 'Reject reason is 89' )
          or print STDERR Dumper( $res->[2]->[0] );
    };

    subtest "SP-initiated flow, authorized user" => sub {

        my $res;

        # Simple SP access
        ok(
            $res = $sp->_get(
                '/', accept => 'text/html',
            ),
            'Unauth SP request'
        );
        expectOK($res);
        my ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );

        # Push SAML request to IdP
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                length => length($s)
            ),
            'Post SAML request to IdP'
        );
        expectOK($res);
        my $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );

        # Try to authenticate with an authorized user to IdP
        $s = "user=french&password=french&$s";
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => $pdata,
                length => length($s),
            ),
            'Post authentication'
        );
        my $idpId = expectCookie($res);

        # Expect pdata to be cleared
        $pdata = expectCookie( $res, 'lemonldappdata' );
        ok( $pdata !~ 'issuerRequestsaml', 'SAML request cleared from pdata' )
          or explain( $pdata, 'not issuerRequestsaml' );

        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.sp.com', '/saml/proxySingleSignOnPost',
            'SAMLResponse' );

        my $resp = expectSamlResponse($s);
        like(
            $resp,
            qr/AuthnInstant="2000-01-01T00:00:01Z"/,
            "Found AuthnInstant modified by hook"
        );

        my $pdata_hash = expectPdata($res);
        is( $pdata_hash->{gotRequestHookCalled},
            1, 'samlGotRequestHookCalled called' );

        # Post SAML response to SP
        ok(
            $res = $sp->_post(
                $url, IO::String->new($s),
                accept => 'text/html',
                length => length($s),
            ),
            'Post SAML response to SP'
        );

        # Verify authentication on SP
        expectRedirection( $res, 'http://auth.sp.com/' );
        my $spId      = expectCookie($res);
        my $rawCookie = getHeader( $res, 'Set-Cookie' );
        ok( $rawCookie =~ /;\s*SameSite=None/, 'Found SameSite=None' );

        ok( $res = $sp->_get( '/', cookie => "lemonldap=$spId" ),
            'Get / on SP' );
        expectOK($res);
        expectAuthenticatedAs( $res, 'fa@badwolf.org@idp' );

        # Verify UTF-8
        $res = getSession($spId)->data;
        is( $res->{gotResponseHookCalled}, 1, 'samlGotResponseHook called' );
        ok( $res->{cn} eq 'Frédéric Accents', 'UTF-8 values' )
          or explain( $res, 'cn => Frédéric Accents' );

        # Logout initiated by SP
        ok(
            $res = $sp->_get(
                '/',
                query  => 'logout',
                cookie => "lemonldap=$spId",
                accept => 'text/html'
            ),
            'Query SP for logout'
        );
        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleLogout',
            'SAMLRequest' );

        # Push SAML logout request to IdP
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => "lemonldap=$idpId",
                length => length($s)
            ),
            'Post SAML logout request to IdP'
        );
        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.sp.com', '/saml/proxySingleLogoutReturn',
            'SAMLResponse' );

        my $removedCookie = expectCookie($res);
        is( $removedCookie, 0, "IDP Cookie removed" );

        # Post SAML response to SP
        ok(
            $res = $sp->_post(
                $url, IO::String->new($s),
                accept => 'text/html',
                length => length($s),
            ),
            'Post SAML response to SP'
        );
        expectRedirection( $res, 'http://auth.sp.com/?logout=1' );

        # Test if logout is done
        ok(
            $res = $issuer->_get(
                '/', cookie => "lemonldap=$idpId",
            ),
            'Test if user is reject on IdP'
        );
        expectReject($res);

        ok(
            $res = $sp->_get(
                '/',
                accept => 'text/html',
                cookie => "lemonldap=$spId"
            ),
            'Test if user is reject on SP'
        );
        expectOK($res);
        expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );
    };

    subtest "SP-initiated flow, authorized user, with redirection" => sub {

        my $res;

        # Simple SP access
        ok(
            $res = $sp->_get(
                '/', accept => 'text/html',
            ),
            'Unauth SP request'
        );
        expectOK($res);
        my ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );

        # Push SAML request to IdP
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                length => length($s)
            ),
            'Post SAML request to IdP'
        );
        expectOK($res);
        my $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
        is( expectPdata($res)->{targetAuthnLevel},
            1, "Expected target AuthnLevel" );

        # Try to authenticate with an authorized user to IdP
        $s = "user=french&password=french&$s";
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => $pdata,
                length => length($s),
            ),
            'Post authentication'
        );
        my $idpId = expectCookie($res);

        # Expect pdata to be cleared
        $pdata = expectCookie( $res, 'lemonldappdata' );
        ok( $pdata !~ 'issuerRequestsaml', 'SAML request cleared from pdata' )
          or explain( $pdata, 'not issuerRequestsaml' );

        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.sp.com', '/saml/proxySingleSignOnPost',
            'SAMLResponse' );

        my $resp = expectSamlResponse($s);
        like(
            $resp,
            qr/AuthnInstant="2000-01-01T00:00:01Z"/,
            "Found AuthnInstant modified by hook"
        );

        my $pdata_hash = expectPdata($res);
        is( $pdata_hash->{gotRequestHookCalled},
            1, 'samlGotRequestHookCalled called' );

        # Post SAML response to SP
        ok(
            $res = $sp->_post(
                $url, IO::String->new($s),
                accept => 'text/html',
                length => length($s),
            ),
            'Post SAML response to SP'
        );

        # Verify authentication on SP
        expectRedirection( $res, 'http://auth.sp.com/' );
        my $spId      = expectCookie($res);
        my $rawCookie = getHeader( $res, 'Set-Cookie' );
        ok( $rawCookie =~ /;\s*SameSite=None/, 'Found SameSite=None' );

        ok( $res = $sp->_get( '/', cookie => "lemonldap=$spId" ),
            'Get / on SP' );
        expectOK($res);
        expectAuthenticatedAs( $res, 'fa@badwolf.org@idp' );

        # Verify UTF-8
        $res = getSession($spId)->data;
        is( $res->{gotResponseHookCalled}, 1, 'samlGotResponseHook called' );
        ok( $res->{cn} eq 'Frédéric Accents', 'UTF-8 values' )
          or explain( $res, 'cn => Frédéric Accents' );

        # Logout initiated by SP
        ok(
            $res = $sp->_get(
                '/',
                query => buildForm( {
                        logout => 1,
                        url    => encodeUrl("http://test1.example.com")
                    }
                ),
                cookie => "lemonldap=$spId",
                accept => 'text/html'
            ),
            'Query SP for logout'
        );
        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleLogout',
            'SAMLRequest' );

        # Push SAML logout request to IdP
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => "lemonldap=$idpId",
                length => length($s)
            ),
            'Post SAML logout request to IdP'
        );
        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.sp.com', '/saml/proxySingleLogoutReturn',
            'SAMLResponse' );

        my $removedCookie = expectCookie($res);
        is( $removedCookie, 0, "IDP Cookie removed" );

        # Post SAML response to SP
        ok(
            $res = $sp->_post(
                $url, IO::String->new($s),
                accept => 'text/html',
                length => length($s),
            ),
            'Post SAML response to SP'
        );
        expectRedirection( $res, 'http://test1.example.com' );

        # Test if logout is done
        ok(
            $res = $issuer->_get(
                '/', cookie => "lemonldap=$idpId",
            ),
            'Test if user is reject on IdP'
        );
        expectReject($res);

        ok(
            $res = $sp->_get(
                '/',
                accept => 'text/html',
                cookie => "lemonldap=$spId"
            ),
            'Test if user is reject on SP'
        );
        expectOK($res);
        expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );

        subtest "Check dynamic required authentication level" => sub {
            $idpId = $issuer->login("rtyler");
            ok(
                $res = $sp->_get(
                    '/', accept => 'text/html',
                ),
                'Unauth SP request'
            );
            expectOK($res);
            ( $host, $url, $s ) =
              expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
                'SAMLRequest' );

            ok(
                $res = $issuer->_post(
                    $url,
                    IO::String->new($s),
                    accept => 'text/html',
                    length => length($s),
                    cookie => "lemonldap=$idpId",
                ),
                'Post SAML request to IdP'
            );
            expectXpath( $res, '//span[@trspan="askToUpgrade"]' );
            is( expectPdata($res)->{targetAuthnLevel}, 9,
                "Correct authnLevel" );
        };

        subtest "Check default authentication level" => sub {

            $issuer->ini( {
                    %{ $issuer->ini },
                    defaultAuthnLevel     => 3,
                    samlSPMetaDataOptions => {
                        'sp.com' => {
                            samlSPMetaDataOptionsAuthnLevel => 0,
                        }
                    }
                }
            );

            $idpId = $issuer->login("rtyler");
            ok(
                $res = $sp->_get(
                    '/', accept => 'text/html',
                ),
                'Unauth SP request'
            );
            expectOK($res);
            ( $host, $url, $s ) =
              expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
                'SAMLRequest' );

            ok(
                $res = $issuer->_post(
                    $url,
                    IO::String->new($s),
                    accept => 'text/html',
                    length => length($s),
                    cookie => "lemonldap=$idpId",
                ),
                'Post SAML request to IdP'
            );
            expectXpath( $res, '//span[@trspan="askToUpgrade"]' );
            is( expectPdata($res)->{targetAuthnLevel}, 3,
                "Correct authnLevel" );
        };
    };

    # #3817: a mandatory attribute missing from the assertion is requested to
    # the IdP with an AttributeQuery, and the session is refused if it cannot
    # be obtained. "mail" is not exported to this SP by the IdP, and its
    # Attribute Authority cannot be reached
    subtest "Missing mandatory attribute" => sub {

        # Previous subtests changed the IdP configuration
        $issuer = register( 'issuer', \&issuer );
        $sp     = register( 'sp',     sub { sp( mail => '1;mail;;' ) } );
        my $aaCalls = 0;
        my $guard   = LWP::Protocol::PSGI->register(
            sub {
                $aaCalls++;
                return [ 503, [ 'Content-Type' => 'text/plain' ], ['Down'] ];
            },
            host => 'auth.idp.com'
        );

        my $res;
        ok( $res = $sp->_get( '/', accept => 'text/html' ),
            'Unauth SP request' );
        my ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                length => length($s)
            ),
            'Post SAML request to IdP'
        );
        my $pdata = 'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
        $s = "user=french&password=french&$s";
        ok(
            $res = $issuer->_post(
                $url,
                IO::String->new($s),
                accept => 'text/html',
                cookie => $pdata,
                length => length($s),
            ),
            'Post authentication'
        );
        ( $host, $url, $s ) =
          expectAutoPost( $res, 'auth.sp.com', '/saml/proxySingleSignOnPost',
            'SAMLResponse' );
        ok(
            $res = $sp->_post(
                $url, IO::String->new($s),
                accept => 'text/html',
                length => length($s),
            ),
            'Post SAML response to SP'
        );
        is( $aaCalls, 1, 'Missing attribute requested to the IdP' );
        expectPortalError( $res, 61, 'Login refused' );
    };

    # #3844: when an AttributeQuery asks for explicit values of an attribute,
    # the session values are compared literally to the requested ones (they
    # used to be used as a regular expression)
    subtest "Requested attribute values are compared literally" => sub {

        # The IdP picks the first session found for a NameID: remove the
        # sessions of the previous subtests (but keep the configuration)
        foreach my $dir ( $main::tmpDir, "$main::tmpDir/saml" ) {
            unlink grep { m#/\w{64}$# } glob("$dir/*");
        }
        $issuer = register(
            'issuer',
            sub {
                issuer(
                    macros => {
                        _whatToTrace => '$uid',
                        dotted       => '"a.c"',
                        paren        => '"foo(bar"',
                    },
                    exported => {
                        dotted => '0;dotted;;',
                        paren  => '0;paren;;',
                    },
                );
            }
        );
        $sp = register( 'sp', sub { sp( mail => '1;mail;;' ) } );

        # Forward the AttributeQuery of the SP to the IdP and keep the answer
        my $answer;
        my $guard = LWP::Protocol::PSGI->register(
            sub {
                my $body = Plack::Request->new(@_)->content;
                my $r    = $issuer->_post(
                    '/saml/AA/SOAP',
                    IO::String->new($body),
                    length => length($body),
                    type   => 'application/xml',
                );
                $answer = join '', @{ $r->[2] };
                return $r;
            },
            host => 'auth.idp.com'
        );

        # The SP only asks for "mail" with no value: change the query just
        # before Lasso signs it to request "$name" with the given values
        my ( $name, @requested );
        my $orig = \&Lasso::AssertionQuery::build_request_msg;
        no warnings 'redefine';
        local *Lasso::AssertionQuery::build_request_msg = sub {
            my ($query) = @_;
            my ($attr)  = $query->request()->Attribute();
            $attr->Name($name);
            my @v;
            foreach my $value (@requested) {
                my $text = Lasso::MiscTextNode->new();
                $text->text_child(1);
                $text->content($value);
                my $v = Lasso::Saml2AttributeValue->new();
                $v->any($text);
                push @v, $v;
            }
            $attr->AttributeValue(@v);
            return $orig->(@_);
        };

        # Run the whole SSO flow and return the values released for $name
        my $ask = sub {
            ( $name, @requested ) = @_;
            $answer = undef;
            my $res;
            ok( $res = $sp->_get( '/', accept => 'text/html' ),
                'Unauth SP request' );
            my ( $host, $url, $s ) =
              expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
                'SAMLRequest' );
            ok(
                $res = $issuer->_post(
                    $url, IO::String->new($s),
                    accept => 'text/html',
                    length => length($s)
                ),
                'Post SAML request to IdP'
            );
            my $pdata =
              'lemonldappdata=' . expectCookie( $res, 'lemonldappdata' );
            $s = "user=french&password=french&$s";
            ok(
                $res = $issuer->_post(
                    $url, IO::String->new($s),
                    accept => 'text/html',
                    cookie => $pdata,
                    length => length($s),
                ),
                'Post authentication'
            );
            ( $host, $url, $s ) =
              expectAutoPost( $res, 'auth.sp.com',
                '/saml/proxySingleSignOnPost', 'SAMLResponse' );
            ok(
                $res = $sp->_post(
                    $url, IO::String->new($s),
                    accept => 'text/html',
                    length => length($s),
                ),
                'Post SAML response to SP'
            );
            ok( $answer, "Attribute response received for @requested" )
              or return;
            my $dom = XML::LibXML->load_xml( string => $answer );
            my $xpc = XML::LibXML::XPathContext->new($dom);
            $xpc->registerNs( 'saml', 'urn:oasis:names:tc:SAML:2.0:assertion' );
            return
              map { $_->textContent }
              $xpc->findnodes(
                '//saml:Attribute[@Name="' . $name . '"]/saml:AttributeValue' );
        };

        is_deeply( [ $ask->( 'dotted', 'a.c' ) ],
            ['a.c'], 'Exact requested value is released' );
        is_deeply( [ $ask->( 'dotted', 'abc' ) ],
            [], 'Value "a.c" is not a pattern matching "abc"' );
        is_deeply( [ $ask->( 'paren', 'foo(bar' ) ],
            ['foo(bar'], 'Exact value containing "(" is released' );
        is_deeply( [ $ask->( 'paren', 'other' ) ],
            [], 'Value containing "(" does not crash and is not released' );
    };

    # Lasso aborts the process when a LogoutRequest has not exactly one usable
    # NameID, BaseID or EncryptedID (#4002)
    subtest "LogoutRequest without a usable NameID is refused" => sub {
        my $logoutRequest = sub {
            my ( $from, $id ) = @_;
            return
                '<samlp:LogoutRequest'
              . ' xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"'
              . ' xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"'
              . ' ID="_4002" Version="2.0" IssueInstant="'
              . strftime( '%Y-%m-%dT%H:%M:%SZ', gmtime ) . '">'
              . "<saml:Issuer>http://auth.$from.com/saml/metadata</saml:Issuer>"
              . $id
              . '<samlp:SessionIndex>x</samlp:SessionIndex>'
              . '</samlp:LogoutRequest>';
        };
        my $post = sub {
            my ( $portal, $path, $xml ) = @_;
            my $s = buildForm( { SAMLRequest => encode_base64( $xml, '' ) } );
            return $portal->_post( $path, $s, accept => 'text/html' );
        };

        # HTTP-POST binding, SP and IdP
        foreach
          my $id ( '', '<saml:BaseID/>', '<saml:NameID><a/></saml:NameID>' )
        {
            $res = $post->(
                $sp, '/saml/proxySingleLogout', $logoutRequest->( 'idp', $id )
            );
            expectPortalError( $res, 56, "SP refuses LogoutRequest '$id'" );
            $res = $post->(
                $issuer, '/saml/singleLogout', $logoutRequest->( 'sp', $id )
            );
            is( $res->[0], 400, "IdP refuses LogoutRequest '$id'" );
        }

        # HTTP-Redirect binding
        my $deflated;
        rawdeflate( \$logoutRequest->( 'sp', '' ) => \$deflated );
        ok(
            $res = $issuer->_get(
                '/saml/singleLogout',
                query => buildForm(
                    { SAMLRequest => encode_base64( $deflated, '' ) }
                ),
                accept => 'text/html',
            ),
            'Redirect LogoutRequest without NameID to IdP'
        );
        is( $res->[0], 400, 'IdP refuses it' );

        # SOAP binding
        my $soapNs = 'http://schemas.xmlsoap.org/soap/envelope/';
        my $soap =
            "<soap:Envelope xmlns:soap=\"$soapNs\"><soap:Body>"
          . $logoutRequest->( 'sp', '' )
          . '</soap:Body></soap:Envelope>';
        ok(
            $res = $issuer->_post(
                '/saml/singleLogoutSOAP', $soap,
                accept => 'text/xml',
                type   => 'text/xml',
            ),
            'SOAP LogoutRequest without NameID to IdP'
        );
        is( $res->[0], 400, 'IdP refuses it' );

        # Portals are still alive
        ok( $res = $sp->_get( '/', accept => 'text/html' ), 'Query SP' );
        expectAutoPost( $res, 'auth.idp.com', '/saml/singleSignOn',
            'SAMLRequest' );
        ok( $res = $issuer->_get( '/', accept => 'text/html' ), 'Query IdP' );
        expectOK($res);
    };
}

clean_sessions();
done_testing();

sub issuer {
    my (%opts) = @_;
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel               => $debug,
                domain                 => 'idp.com',
                portal                 => 'http://auth.idp.com/',
                authentication         => 'Demo',
                userDB                 => 'Same',
                globalLogoutRule       => 1,
                globalLogoutTimer      => 0,
                issuerDBSAMLActivation => 1,
                ( $opts{macros} ? ( macros => $opts{macros} ) : () ),
                issuerDBSAMLRule      => '$uid eq "french" or $uid eq "rtyler"',
                samlSPMetaDataOptions => {
                    'sp.com' => {
                        samlSPMetaDataOptionsEncryptionMode           => 'none',
                        samlSPMetaDataOptionsSignSSOMessage           => 1,
                        samlSPMetaDataOptionsSignSLOMessage           => 1,
                        samlSPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlSPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlSPMetaDataOptionsAuthnLevel               =>
                          '$uid eq "rtyler" ? 9 : 1',
                    }
                },
                samlSPMetaDataExportedAttributes => {
                    'sp.com' => {
                        cn =>
'1;cn;urn:oasis:names:tc:SAML:2.0:attrname-format:basic',
                        uid =>
'1;uid;urn:oasis:names:tc:SAML:2.0:attrname-format:basic',
                        %{ $opts{exported} || {} },
                    }
                },
                samlOrganizationDisplayName => "IDP",
                samlOrganizationName        => "IDP",
                samlOrganizationURL         => "http://www.idp.com/",
                samlServicePrivateKeyEnc    => saml_key_idp_private_enc,
                samlServicePrivateKeySig    => saml_key_idp_private_sig,
                samlServicePublicKeyEnc     => saml_key_idp_public_enc,
                samlServicePublicKeySig     => saml_key_idp_public_sig,
                samlSPMetaDataXML           => {
                    "sp.com" => {
                        samlSPMetaDataXML =>
                          samlSPMetaDataXML( 'sp', 'HTTP-POST' )
                    },
                },
                customPlugins => 't::SamlHookPlugin',
            }
        }
    );
}

sub sp {
    my (%extraAttributes) = @_;
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel               => $debug,
                domain                 => 'sp.com',
                portal                 => 'http://auth.sp.com/',
                authentication         => 'SAML',
                userDB                 => 'Same',
                issuerDBSAMLActivation => 0,
                restSessionServer      => 1,
                samlIDPMetaDataOptions => {
                    idp => {
                        samlIDPMetaDataOptionsEncryptionMode => 'none',
                        samlIDPMetaDataOptionsSSOBinding     => 'post',
                        samlIDPMetaDataOptionsSLOBinding     => 'post',
                        samlIDPMetaDataOptionsSignSSOMessage => 1,
                        samlIDPMetaDataOptionsSignSLOMessage => 1,
                        samlIDPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlIDPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlIDPMetaDataOptionsForceUTF8                => 1,
                    }
                },
                samlIDPMetaDataExportedAttributes => {
                    idp => {
                        "uid" => "0;uid;;",
                        "cn"  => "1;cn;;",
                        %extraAttributes,
                    },
                },
                samlIDPMetaDataXML => {
                    idp => {
                        samlIDPMetaDataXML =>
                          samlIDPMetaDataXML( 'idp', 'HTTP-POST' )
                    }
                },
                samlOrganizationDisplayName => "SP",
                samlOrganizationName        => "SP",
                samlOrganizationURL         => "http://www.sp.com",
                samlServicePublicKeySig     => saml_key_sp_public_sig,
                samlServicePrivateKeyEnc    => saml_key_sp_private_enc,
                samlServicePrivateKeySig    => saml_key_sp_private_sig,
                samlServicePublicKeyEnc     => saml_key_sp_public_enc,
                samlSPSSODescriptorAuthnRequestsSigned => 1,
                customPlugins                          => 't::SamlHookPlugin',

            },
        }
    );
}

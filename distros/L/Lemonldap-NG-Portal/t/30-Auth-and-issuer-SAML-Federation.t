use warnings;
use Test::More;
use strict;
use IO::String;
use File::Copy "cp";
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use POSIX qw(strftime);

BEGIN {
    require 't/test-lib.pm';
    require 't/saml-lib.pm';
}

my $debug = $ENV{DEBUG} ? 'debug' : 'error';
my ( $issuer, $sp, $sp2, $res );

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
    $sp2    = register( 'sp2',    \&sp2 );

    subtest "Test logging in to a federated IDP" => sub {

        ok(
            $res = $sp->_get(
                '/',
                accept => 'text/html',
                query  => buildForm( {
                        idp =>
                          'https://auth.centrale-marseille.fr/idp/shibboleth'
                    }
                )
            )
        );
        my ( $host, $url, $query ) =
          expectAutoPost( $res, "auth.centrale-marseille.fr",
            "/idp/profile/SAML2/POST/SSO", "SAMLRequest" );
        my $sr = expectSamlRequest($query);

    };

    subtest "Responding to a federated SP" => sub {
        my $res;
        my $query = buildForm( {
                user     => 'french',
                password => 'french',
            }
        );
        $res = $issuer->_post(
            "/",
            IO::String->new($query),
            accept => 'text/html',
            length => length($query),
        );
        my $id = expectCookie($res);
        ok(
            $res = $issuer->_get(
                '/saml/singleSignOn',
                accept => 'text/html',
                cookie => "lemonldap=$id",
                query  => buildForm( {
                        IDPInitiated => 1,
                        sp           => "https://www.numistral.fr/shibboleth"
                    }
                )
            )
        );
        expectPortalError( $res, 107, "SAML service is not yet known" );

        cp( "t/main-sps-renater-metadata.xml",
            "$main::tmpDir/main-sps-renater-metadata.xml" );

        # After short TTL, service is still not valid
        Time::Fake->offset("+30s");
        ok(
            $res = $issuer->_get(
                '/saml/singleSignOn',
                accept => 'text/html',
                cookie => "lemonldap=$id",
                query  => buildForm( {
                        IDPInitiated => 1,
                        sp           => "https://www.numistral.fr/shibboleth"
                    }
                )
            )
        );
        expectPortalError( $res, 107, "SAML service is still not known" );

        # After long TTL, service is found
        Time::Fake->offset("+900s");
        ok(
            $res = $issuer->_get(
                '/saml/singleSignOn',
                accept => 'text/html',
                cookie => "lemonldap=$id",
                query  => buildForm( {
                        IDPInitiated => 1,
                        sp           => "https://www.numistral.fr/shibboleth"
                    }
                )
            )
        );

        my ( $host, $url, $s ) = expectAutoPost( $res, "www.numistral.fr",
            "/Shibboleth.sso/SAML2/POST", "SAMLResponse" );
        my $sr = expectSamlResponse($s);
        expectXPath(
            $sr,
'//saml:Attribute[@Name="urn:oid:0.9.2342.19200300.100.1.3"]/saml:AttributeValue/text()',
            'fa@badwolf.org',
            'Found attribute'
        );

        my $nameIdValue = getXPath( $sr,
'//saml:Subject//saml:NameID[@Format="urn:oasis:names:tc:SAML:2.0:nameid-format:persistent"]/text()'
        );
        ok( $nameIdValue, "Found persistent NameID" );

        expectXPath(
            $sr,
'//saml:Attribute[@Name="urn:oid:1.3.6.1.4.1.5923.1.1.1.10"]/saml:AttributeValue/saml:NameID/text()',
            $nameIdValue,
            'eduPersonTargetedID matches NameID'
        );
    };

    # #3872: a federated IDP loaded without any template must get secure
    # defaults: an unsigned (forged) response must be rejected
    subtest "Unsigned response from a federated IDP without template" => sub {
        my $idp = 'https://idp4.crous-lorraine.fr/idp/shibboleth';
        ok(
            $res = $sp2->_get(
                '/',
                accept => 'text/html',
                query  => buildForm( { idp => $idp } )
            ),
            'Start login to federated IDP'
        );
        my ( $host, $url, $query ) =
          expectAutoPost( $res, "idp4.crous-lorraine.fr",
            "/idp/profile/SAML2/POST/SSO", "SAMLRequest" );
        my $requestId =
          expectXPath( expectSamlRequest($query), '/samlp:AuthnRequest/@ID' );
        is(
            $sp2->p->loadedModules->{'Lemonldap::NG::Portal::Auth::SAML'}
              ->idpOptions->{$idp}
              ->{samlIDPMetaDataOptionsCheckSSOMessageSignature},
            1, 'Signature check enabled by default'
        );

        # Forge an unsigned response for this request (large validity window
        # because Lasso does not see the Time::Fake offset)
        my $now      = strftime( "%Y-%m-%dT%H:%M:%SZ", gmtime(time) );
        my $before   = strftime( "%Y-%m-%dT%H:%M:%SZ", gmtime( time - 3600 ) );
        my $later    = strftime( "%Y-%m-%dT%H:%M:%SZ", gmtime( time + 3600 ) );
        my $acs      = 'http://auth.sp2.com/saml/proxySingleSignOnPost';
        my $entityID = 'http://auth.sp2.com/saml/metadata';
        my $forged   = <<"EOT";
<samlp:Response xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol" xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion" ID="_forgedresponse" Version="2.0" IssueInstant="$now" Destination="$acs" InResponseTo="$requestId">
<saml:Issuer>$idp</saml:Issuer>
<samlp:Status><samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/></samlp:Status>
<saml:Assertion ID="_forgedassertion" Version="2.0" IssueInstant="$now">
<saml:Issuer>$idp</saml:Issuer>
<saml:Subject>
<saml:NameID Format="urn:oasis:names:tc:SAML:2.0:nameid-format:transient">dwho</saml:NameID>
<saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">
<saml:SubjectConfirmationData NotOnOrAfter="$later" Recipient="$acs" InResponseTo="$requestId"/>
</saml:SubjectConfirmation>
</saml:Subject>
<saml:Conditions NotBefore="$before" NotOnOrAfter="$later">
<saml:AudienceRestriction><saml:Audience>$entityID</saml:Audience></saml:AudienceRestriction>
</saml:Conditions>
<saml:AuthnStatement AuthnInstant="$now" SessionIndex="_forgedsession">
<saml:AuthnContext><saml:AuthnContextClassRef>urn:oasis:names:tc:SAML:2.0:ac:classes:PasswordProtectedTransport</saml:AuthnContextClassRef></saml:AuthnContext>
</saml:AuthnStatement>
</saml:Assertion>
</samlp:Response>
EOT
        my $body =
          buildForm( { SAMLResponse => encode_base64( $forged, '' ) } );
        ok(
            $res = $sp2->_post(
                '/saml/proxySingleSignOnPost', IO::String->new($body),
                accept => 'text/html',
                length => length($body),
            ),
            'Post forged SAML response'
        );
        expectPortalError( $res, 57, 'Unsigned response is rejected' );
        ok( !getCookies($res)->{lemonldap}, 'No session created' );
    };
}

clean_sessions();
done_testing();

sub issuer {
    return LLNG::Manager::Test->new( {
            ini => {
                samlFederationFiles =>
                  "$main::tmpDir/main-sps-renater-metadata.xml",
                logLevel         => $debug,
                domain           => 'idp.com',
                portal           => 'http://auth.idp.com/',
                authentication   => 'Demo',
                userDB           => 'Same',
                demoExportedVars => {
                    "cn"                     => "cn",
                    "eduPersonPrincipalName" => "mail",
                    "displayName"            => "cn",
                },
                issuerDBSAMLActivation => 1,
                issuerDBSAMLRule       => '$uid eq "french"',
                samlSPMetaDataOptions  => {
                    'mysp' => {
                        samlSPMetaDataOptionsSignSSOMessage           => 1,
                        samlSPMetaDataOptionsSignSLOMessage           => 1,
                        samlSPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlSPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlSPMetaDataOptionsFederationEntityID       =>
                          'https://podcast.mines-nantes.fr/shibboleth',
                    },
                    'fed' => {
                        samlSPMetaDataOptionsEncryptionMode           => 'none',
                        samlSPMetaDataOptionsSignSSOMessage           => 1,
                        samlSPMetaDataOptionsSignSLOMessage           => 1,
                        samlSPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlSPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlSPMetaDataOptionsEnableIDPInitiatedURL    => 1,
                        samlSPMetaDataOptionsFederationEntityID       =>
                          'https://federation.renater.fr/',
                    },
                },
                samlOrganizationDisplayName => "IDP",
                samlOrganizationName        => "IDP",
                samlOrganizationURL         => "http://www.idp.com/",
                samlServicePrivateKeyEnc    => saml_key_idp_private_enc,
                samlServicePrivateKeySig    => saml_key_idp_private_sig,
                samlServicePublicKeyEnc     => saml_key_idp_public_enc,
                samlServicePublicKeySig     => saml_key_idp_public_sig,
            }
        }
    );
}

sub sp {
    return LLNG::Manager::Test->new( {
            ini => {
                samlFederationFiles =>
"t/main-idps-renater-metadata.xml t/main-sps-renater-metadata.xml",
                logLevel               => $debug,
                domain                 => 'sp.com',
                portal                 => 'http://auth.sp.com/',
                authentication         => 'SAML',
                userDB                 => 'Same',
                issuerDBSAMLActivation => 0,
                restSessionServer      => 1,
                samlIDPMetaDataOptions => {
                    fed => {
                        samlIDPMetaDataOptionsEncryptionMode => 'none',
                        samlIDPMetaDataOptionsSSOBinding     => 'redirect',
                        samlIDPMetaDataOptionsSLOBinding     => 'redirect',
                        samlIDPMetaDataOptionsSignSSOMessage => 1,
                        samlIDPMetaDataOptionsSignSLOMessage => 1,
                        samlIDPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlIDPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlIDPMetaDataOptionsForceUTF8                => 0,
                        samlIDPMetaDataOptionsFederationEntityID       =>
                          'https://federation.renater.fr/',
                    },
                    myidp => {
                        samlIDPMetaDataOptionsEncryptionMode => 'none',
                        samlIDPMetaDataOptionsSSOBinding     => 'post',
                        samlIDPMetaDataOptionsSLOBinding     => 'post',
                        samlIDPMetaDataOptionsSignSSOMessage => 1,
                        samlIDPMetaDataOptionsSignSLOMessage => 1,
                        samlIDPMetaDataOptionsCheckSSOMessageSignature => 1,
                        samlIDPMetaDataOptionsCheckSLOMessageSignature => 1,
                        samlIDPMetaDataOptionsForceUTF8                => 1,
                        samlIDPMetaDataOptionsFederationEntityID       =>
                          'https://auth.centrale-marseille.fr/idp/shibboleth',
                    },
                },
                samlIDPMetaDataExportedAttributes => {},
                samlOrganizationDisplayName       => "SP",
                samlOrganizationName              => "SP",
                samlOrganizationURL               => "http://www.sp.com",
                samlServicePublicKeySig           => saml_key_sp_public_sig,
                samlServicePrivateKeyEnc          => saml_key_sp_private_enc,
                samlServicePrivateKeySig          => saml_key_sp_private_sig,
                samlServicePublicKeyEnc           => saml_key_sp_public_enc,
                samlSPSSODescriptorAuthnRequestsSigned => 1,
            },
        }
    );
}

# SP using SAML federation metadata, without any template
sub sp2 {
    return LLNG::Manager::Test->new( {
            ini => {
                samlFederationFiles    => "t/main-idps-renater-metadata.xml",
                logLevel               => $debug,
                domain                 => 'sp2.com',
                portal                 => 'http://auth.sp2.com/',
                authentication         => 'SAML',
                userDB                 => 'Same',
                issuerDBSAMLActivation => 0,
                samlIDPMetaDataOptions => {},
                samlIDPMetaDataExportedAttributes => {},
                samlOrganizationDisplayName       => "SP",
                samlOrganizationName              => "SP",
                samlOrganizationURL               => "http://www.sp2.com",
                samlServicePublicKeySig           => saml_key_sp_public_sig,
                samlServicePrivateKeyEnc          => saml_key_sp_private_enc,
                samlServicePrivateKeySig          => saml_key_sp_private_sig,
                samlServicePublicKeyEnc           => saml_key_sp_public_enc,
                samlSPSSODescriptorAuthnRequestsSigned => 1,
            },
        }
    );
}

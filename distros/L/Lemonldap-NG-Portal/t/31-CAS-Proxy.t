use warnings;
use Test::More;    # skip_all => 'CAS is in rebuild';
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;
use XML::LibXML;

use LWP::UserAgent;
use LWP::Protocol::PSGI;

our $PGTs = {};

LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        my $iou = $req->param("pgtIou");
        my $pgt = $req->param("pgtId");
        $PGTs->{$iou} = $pgt;
        return [ 200, [], [] ];
    }
);

BEGIN {
    require 't/test-lib.pm';
}

my $debug = 'error';
my ( $issuer, $res );

foreach my $policy (qw(error none)) {
    ok( $issuer = issuer($policy), "Issuer portal (policy $policy)" );
    count(1);

    my $s = "user=french&password=french";

    # Login
    ok(
        $res = $issuer->_post(
            '/',
            IO::String->new($s),
            accept => 'text/html',
            length => length($s),
        ),
        'Post authentication'
    );
    count(1);
    my $idpId = expectCookie($res);

    if ( $policy eq 'error' ) {

        # Request to an unknown service is rejected
        ok(
            $res = $issuer->_get(
                '/cas/login',
                cookie => "lemonldap=$idpId",
                query  => 'service=http://auth.sp3.com/',
                accept => 'text/html'
            ),
            'Query CAS server'
        );
        count(1);

        expectPortalError( $res, 107, "Unknown CAS service" );
    }

    my $ticket;
    my $iou;

    # Get a ticket for CAS application
    $ticket = casGetTicket( $issuer, $idpId, "http://casapp.com/" );

    # CAS application gets PGT
    my $pgt = casGetPgt( $issuer, $ticket, "http://casapp.com/",
        "http://casapp.com/proxy" );

    # CAS application gets PT for web service
    my $pt = casGetProxyTicket( $issuer, $pgt, "http://service.com/srv" );

    # Service validate PT and gets PGT (proxy URL with XML characters, #3879)
    my $pgt2 = casGetPgt( $issuer, $pt, "http://service.com/srv",
        "http://service.com/proxy?a=1&b=<2>" );

    # Service gets PT for sub-service
    my $pt2 = casGetProxyTicket( $issuer, $pgt2, "http://subservice.com/srv" );

    # Sub-service validates PT
    $res = casGetProxyResponse( $issuer, $pt2, "http://subservice.com/srv" );
    expectCasSuccess($res);

    is_deeply( [
            map { $_->data } casXPathAll(
                $res->[2]->[0],
                '/cas:serviceResponse/cas:authenticationSuccess'
                  . '/cas:proxies/cas:proxy/text()'
            )
        ],
        [ "http://service.com/proxy?a=1&b=<2>", "http://casapp.com/proxy" ],
        "Found proxies in correct order"
    );
    count(1);

    # A service ticket can't be used as a proxy granting ticket, even for
    # an application which isn't allowed to proxy
    $ticket = casGetTicket( $issuer, $idpId, "http://casnoproxy.com/" );
    ( my $stId = $ticket ) =~ s/^ST-//;
    foreach my $fakePgt ( "PGT-$stId", $stId, $ticket ) {
        casExpectProxyFailure( $issuer,
            { pgt => $fakePgt, targetService => "http://service.com/srv" },
            'BAD_PGT', "Service ticket refused as PGT ($fakePgt)" );
    }

    # The service ticket is still usable by its own service
    $res = casServiceValidate(
        $issuer, '/cas/p3/serviceValidate',
        $ticket, "http://casnoproxy.com/"
    );
    expectCasSuccess($res);

    # Neither can a proxy ticket
    $pt = casGetProxyTicket( $issuer, $pgt, "http://service.com/srv" );
    ( my $ptId = $pt ) =~ s/^PT-//;
    casExpectProxyFailure( $issuer,
        { pgt => "PGT-$ptId", targetService => "http://service.com/srv" },
        'BAD_PGT', "Proxy ticket refused as PGT" );

    # Unknown PGT
    casExpectProxyFailure( $issuer,
        { pgt => "PGT-unknown", targetService => "http://service.com/srv" },
        'BAD_PGT', "Unknown PGT refused" );

    # Missing targetService
    casExpectProxyFailure( $issuer, { pgt => $pgt },
        'INVALID_REQUEST', "Missing targetService refused" );

    # A proxy ticket presented as a service ticket is refused by service
    # validation URLs
    foreach my $url (qw(/cas/serviceValidate /cas/p3/serviceValidate)) {
        $res =
          casServiceValidate( $issuer, $url, "ST-$ptId",
            "http://service.com/srv" );
        casExpectValidateFailure( $res, 'INVALID_TICKET',
            "Proxy ticket refused as service ticket by $url" );
    }
    $res = casServiceValidate( $issuer, '/cas/validate', "ST-$ptId",
        "http://service.com/srv" );
    is( $res->[2]->[0],
        "no\n\n", "Proxy ticket refused as service ticket by /cas/validate" );
    count(1);

    # A proxy ticket presented as a service ticket is refused by
    # proxyValidate too
    $res = casServiceValidate(
        $issuer,    '/cas/p3/proxyValidate',
        "ST-$ptId", "http://service.com/srv"
    );
    casExpectValidateFailure( $res, 'INVALID_TICKET',
        "Proxy ticket refused as service ticket by proxyValidate" );

    # but it is still accepted as a proxy ticket
    expectCasSuccess(
        casGetProxyResponse( $issuer, $pt, "http://service.com/srv" ) );

    # A PGT is neither a service ticket nor a proxy ticket
    ( my $pgtId = $pgt ) =~ s/^PGT-//;
    $res = casServiceValidate(
        $issuer,     '/cas/p3/serviceValidate',
        "ST-$pgtId", "http://casapp.com/"
    );
    casExpectValidateFailure( $res, 'INVALID_TICKET',
        "PGT refused by serviceValidate" );
    $res = casServiceValidate( $issuer, '/cas/p3/proxyValidate',
        "PT-$pgtId", "http://casapp.com/" );
    casExpectValidateFailure( $res, 'INVALID_TICKET',
        "PGT refused by proxyValidate" );

    # Make sure PGT is still valid a long time later
    Time::Fake->offset("+10h");
    $pt = casGetProxyTicket( $issuer, $pgt, "http://service.com/srv" );
    expectCasSuccess(
        casGetProxyResponse( $issuer, $pt, "http://service.com/srv" ) );

    # Try to get a proxy ticket for an app that doesn't support them
    $ticket = casGetTicket( $issuer, $idpId, "http://casnoproxy.com/" );
    casGetPgtNotAllowed( $issuer, $ticket, "http://casnoproxy.com/",
        "http://casnoproxy.com/proxy" );

    # PGT expires with the session timeout
    Time::Fake->offset("+21h");
    casExpectProxyFailure( $issuer,
        { pgt => $pgt, targetService => "http://service.com/srv" },
        'BAD_PGT', "Expired PGT refused" );

    Time::Fake->reset;
}

clean_sessions();
done_testing( count() );

sub issuer {
    my ($policy) = @_;
    return LLNG::Manager::Test->new( {
            ini => {
                logLevel              => $debug,
                domain                => 'idp.com',
                portal                => 'http://auth.idp.com/',
                authentication        => 'Demo',
                userDB                => 'Same',
                issuerDBCASActivation => 1,
                casAttr               => 'uid',
                casTicketExpiration   => '300',
                casAppMetaDataOptions => {
                    sp => {
                        casAppMetaDataOptionsService => 'http://casapp.com/',
                    },
                    spnoproxy => {
                        casAppMetaDataOptionsService =>
                          'http://casnoproxy.com/',
                        casAppMetaDataOptionsAllowProxy => 0,
                    },
                },
                casAppMetaDataExportedVars => {
                    sp => {
                        cn   => 'cn',
                        mail => 'mail',
                        uid  => 'uid',
                    },
                    sp2 => {
                        cn   => 'cn',
                        mail => 'mail',
                        uid  => 'uid',
                    },
                },
                casAccessControlPolicy => $policy,
                multiValuesSeparator   => ';',
            }
        }
    );
}

sub casGetTicket {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $id, $service ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/login',
            cookie => "lemonldap=$id",
            query  => 'service=' . $service,
            accept => 'text/html'
        ),
        'Query CAS server'
    );
    count(1);
    my ($ticket) =
      expectRedirection( $res, qr#^http://[^/]*/\?.*ticket=([^&]+)# );

    return $ticket;
}

sub casGetPgtNotAllowed {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $ticket, $service, $pgtUrl ) = @_;
    my $pgtResponse = casTryGetPgt( $issuer, $ticket, "http://casnoproxy.com/",
        "http://casnoproxy.com/proxy" );

    ok(
        my $codexml = casXPath(
            $pgtResponse->[2]->[0],
            '/cas:serviceResponse/cas:authenticationFailure/@code'
        ),
        "Found error code"
    );
    is( $codexml->value, "UNAUTHORIZED_SERVICE_PROXY", "Correct error code" );
    count(2);
}

sub casGetPgt {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $ticket, $service, $pgtUrl ) = @_;
    my $res = casTryGetPgt( $issuer, $ticket, $service, $pgtUrl );

    expectOK($res);
    my $pgt = casXPath( $res->[2]->[0], '//cas:proxyGrantingTicket/text()' );
    return $PGTs->{$pgt};
}

sub casTryGetPgt {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $ticket, $service, $pgtUrl ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/p3/proxyValidate',
            query => buildForm( {
                    service => $service,
                    ticket  => $ticket,
                    pgtUrl  => $pgtUrl,
                }
            ),
            accept => 'text/html'
        ),
        'Query CAS server'
    );
    count(1);

    return $res;
}

sub casGetProxyResponse {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $ticket, $service ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/p3/proxyValidate',
            query  => buildForm( { service => $service, ticket => $ticket } ),
            accept => 'text/html'
        ),
        'Query CAS server'
    );

    expectOK($res);
    count(1);
    return $res;
}

sub casServiceValidate {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $url, $ticket, $service ) = @_;
    ok(
        my $res = $issuer->_get(
            $url,
            query  => buildForm( { service => $service, ticket => $ticket } ),
            accept => 'text/html'
        ),
        "Query CAS server ($url)"
    );

    expectOK($res);
    count(1);
    return $res;
}

sub casExpectValidateFailure {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $res, $code, $msg ) = @_;
    my @success = casXPathAll( $res->[2]->[0],
        '/cas:serviceResponse/cas:authenticationSuccess' );
    ok( !@success, "$msg: no authenticationSuccess" );
    my $codexml = casXPath( $res->[2]->[0],
        '/cas:serviceResponse/cas:authenticationFailure/@code' );
    is( $codexml && $codexml->value, $code, "$msg: correct error code" );
    count(2);
}

sub casGetProxyTicket {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $pgt, $service ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/proxy',
            query => buildForm( {
                    pgt           => $pgt,
                    targetService => $service,
                }
            ),
            accept => 'text/html'
        ),
        'Query CAS server'
    );
    count(1);

    my $pt = casXPath( $res->[2]->[0],
        '/cas:serviceResponse/cas:proxySuccess/cas:proxyTicket/text()' );
    return $pt;
}

sub casExpectProxyFailure {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $issuer, $query, $code, $msg ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/proxy',
            query  => buildForm($query),
            accept => 'text/html'
        ),
        'Query CAS server'
    );
    expectOK($res);
    my @pt = casXPathAll( $res->[2]->[0],
        '/cas:serviceResponse/cas:proxySuccess/cas:proxyTicket' );
    ok( !@pt, "$msg: no proxy ticket" );
    my $codexml =
      casXPath( $res->[2]->[0], '/cas:serviceResponse/cas:proxyFailure/@code' );
    is( $codexml && $codexml->value, $code, "$msg: correct error code" );
    count(3);
}

sub expectCasSuccess {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ($res) = @_;
    my $content = $res->[2]->[0];
    ok(
        casXPath( $content, '/cas:serviceResponse/cas:authenticationSuccess' ),
        "Cas response contains authenticationSuccess"
    );
    count(1);
}

sub casXPath {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $xmlString, $expr ) = @_;

    my $dom = XML::LibXML->load_xml( string => $xmlString );
    my $xpc = XML::LibXML::XPathContext->new($dom);
    $xpc->registerNs( 'cas', 'http://www.yale.edu/tp/cas' );
    my ($match) = $xpc->findnodes($expr);
    ok($match);
    count(1);
    return $match;
}

sub casXPathAll {
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    my ( $xmlString, $expr ) = @_;

    my $dom = XML::LibXML->load_xml( string => $xmlString );
    my $xpc = XML::LibXML::XPathContext->new($dom);
    $xpc->registerNs( 'cas', 'http://www.yale.edu/tp/cas' );
    return $xpc->findnodes($expr);
}

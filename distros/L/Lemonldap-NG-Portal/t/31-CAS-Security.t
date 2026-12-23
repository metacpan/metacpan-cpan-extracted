use warnings;
use Test::More;    # skip_all => 'CAS is in rebuild';
use strict;
use IO::String;
use LWP::UserAgent;
use LWP::Protocol::PSGI;
use MIME::Base64;

BEGIN {
    require 't/test-lib.pm';
}

my $debug = 'error';
my ( $issuer, $res );
my $pad = '<!--' . ( 'a' x 262144 ) . '-->';

# Fake CAS server used by the client side tests: /big/proxy returns a
# response bigger than casMaxMessageSize
LWP::Protocol::PSGI->register(
    sub {
        my $req = Plack::Request->new(@_);
        return [
            200,
            [ 'Content-Type' => 'text/xml' ],
            [
                '<cas:serviceResponse xmlns:cas="http://www.yale.edu/tp/cas">'
                  . '<cas:proxySuccess><cas:proxyTicket>PT-1</cas:proxyTicket>'
                  . '</cas:proxySuccess>'
                  . ( $req->path =~ m#^/big/# ? $pad : '' )
                  . '</cas:serviceResponse>'
            ]
        ];
    }
);

ok( $issuer = issuer(), 'Issuer portal' );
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

# Request to malformed URL is rejected
ok(
    $res = $issuer->_get(
        '/cas/login',
        cookie => "lemonldap=$idpId",
        query  => 'service=htp:invalid',
        accept => 'text/html'
    ),
    'Query CAS server'
);
count(1);

expectPortalError( $res, 37, "Unknown CAS service" );

my $ticket;

# Ticket cannot be validated against wrong service
$ticket = casGetTicket( $issuer, $idpId, "http://auth.sp.com/" );
expectCasFail( casGetResponse( $issuer, $ticket, "http://auth.sp2.com/" ),
    "INVALID_SERVICE" );

# Tickets are invalidated after success response
$ticket = casGetTicket( $issuer, $idpId, "http://auth.sp.com/" );
expectCasSuccess( casGetResponse( $issuer, $ticket, "http://auth.sp.com/" ) );
expectCasFail( casGetResponse( $issuer, $ticket, "http://auth.sp.com/" ) );

# Tickets are invalidated after failure response
$ticket = casGetTicket( $issuer, $idpId, "http://auth.sp.com/" );
expectCasFail( casGetResponse( $issuer, $ticket, "http://auth.sp2.com/" ),
    "INVALID_SERVICE" );
expectCasFail( casGetResponse( $issuer, $ticket, "http://auth.sp.com/" ) );

# Ticket are no longer valid after TTL
$ticket = casGetTicket( $issuer, $idpId, "http://auth.sp.com/" );
Time::Fake->offset("+10m");
expectCasFail( casGetResponse( $issuer, $ticket, "http://auth.sp.com/" ) );

# Too big messages received as CAS client are rejected
my $cas = $issuer->p->loadedModules->{'Lemonldap::NG::Portal::Issuer::CAS'};

subtest 'Too big validation responses' => sub {
    my $xml =
        '<cas:serviceResponse xmlns:cas="http://www.yale.edu/tp/cas">'
      . '<cas:authenticationSuccess><cas:user>dwho</cas:user>'
      . '</cas:authenticationSuccess></cas:serviceResponse>';
    ok( $cas->getAttributesFromServiceValidateResponse($xml)->{success},
        'Small serviceValidate response accepted' );
    $xml =~ s#(</cas:serviceResponse>)#$pad$1#;
    is_deeply(
        $cas->getAttributesFromServiceValidateResponse($xml),
        { success => 0, message => 'serviceValidate response too big' },
        'Too big serviceValidate response rejected'
    );
    is_deeply(
        $cas->getAttributesFromSamlValidateResponse( '<x>' . $pad . '</x>' ),
        { success => 0, message => 'samlValidate response too big' },
        'Too big samlValidate response rejected'
    );
};
count(1);

subtest 'Too big proxy response' => sub {
    is(
        $cas->retrievePT(
            'http://app.example.com/', 'PGT-1',
            { casSrvMetaDataOptionsUrl => 'http://cas.example.com/small' }
        ),
        'PT-1',
        'Small proxy response accepted'
    );
    is(
        $cas->retrievePT(
            'http://app.example.com/', 'PGT-1',
            { casSrvMetaDataOptionsUrl => 'http://cas.example.com/big' }
        ),
        0,
        'Too big proxy response rejected'
    );
};
count(1);

clean_sessions();
done_testing( count() );

sub issuer {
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
                        casAppMetaDataOptionsService => 'http://auth.sp.com/',
                    },
                    sp2 => {
                        casAppMetaDataOptionsService => 'http://auth.sp2.com/',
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
                casAccessControlPolicy => 'error',
                multiValuesSeparator   => ';',
            }
        }
    );
}

sub casGetTicket {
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
      expectRedirection( $res, qr#^http://auth.sp.com/\?.*(ticket=[^&]+)# );

    return $ticket;
}

sub casGetResponse {
    my ( $issuer, $ticket, $service ) = @_;
    ok(
        my $res = $issuer->_get(
            '/cas/p3/serviceValidate',
            query  => 'service=' . $service . '&' . $ticket,
            accept => 'text/html'
        ),
        'Query CAS server'
    );

    expectOK($res);
    count(1);
    return $res;
}

sub expectCasFail {
    my ( $res, $code ) = @_;
    $code ||= "INVALID_TICKET";
    my $content = $res->[2]->[0];
    like(
        $content,
        qr,authenticationFailure code="([^"]+)",,
        "CAS response indicates success"
    );
    my ($response_code) = $content =~ qr,authenticationFailure code="([^"]+)",;
    is( $response_code, $code, "Incorrect CAS error code" );
    count(2);
}

sub expectCasSuccess {
    my ($res) = @_;
    my $content = $res->[2]->[0];
    like( $content, qr,cas:authenticationSuccess,,
        "CAS response indicates success" );
    count(1);
}

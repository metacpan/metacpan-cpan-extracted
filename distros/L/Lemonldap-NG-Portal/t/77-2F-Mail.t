use warnings;
use Test::More;
use strict;
use IO::String;
use Data::Dumper;

require 't/test-lib.pm';
require 't/smtp.pm';

use_ok('Lemonldap::NG::Common::FormEncode');

sub validateCode {
    my ( $res, $client, $code ) = @_;

    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/mail2fcheck?skin=bootstrap', 'token', 'code' );

    $query =~ s/code=/code=${code}/;
    ok(
        $res = $client->_post(
            '/mail2fcheck',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );
    return $res;

}

sub resendCode {
    my ( $res, $client ) = @_;

    clear_mail();
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/mail2fcheck?skin=bootstrap', 'token', 'code' );

    like(
        $res->[2]->[0],
        qr,formaction=\"/mail2fresend\?skin=bootstrap\",,
        "Found resend button"
    );

    ok(
        $res = $client->_post(
            '/mail2fresend',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Post code'
    );

    return ($res);
}

sub expectTooSoon {
    my ($res) = @_;
    like( $res->[2]->[0],
        qr,trspan=\"resendTooSoon\",, "Received invitation to try later" );
    ok( !mail(), "No mail sent" );
}

sub expectSentCode {
    my ($res) = @_;
    like(
        $res->[2]->[0],
        qr,trspan=\"enterMail2fCode\",,
        "Prompt indicates success"
    );

    like( mail(), qr%Doctor Who%,     'Found session attribute in mail' );
    like( mail(), qr%<b>(\d{4})</b>%, 'Found 2F code in mail' );

    mail() =~ qr%<b>(\d{4})</b>%;
    return $1;
}

sub init_login {

    my ( $client, $user ) = @_;
    $user ||= 'dwho';
    my $query = "user=$user&password=$user";
    ok(
        my $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        'Auth query'
    );
    return $res;
}

# Post the token of the current form to another 2F route
sub postTokenTo {
    my ( $res, $client, $form, $route, $params ) = @_;
    my ( $host, $url, $query ) = expectForm( $res, undef, $form, 'token' );
    $query .= "&$params" if $params;
    ok(
        $res = $client->_post(
            $route,
            IO::String->new($query),
            length => length($query),
            accept => 'text/html',
        ),
        "Post token to $route"
    );
    return $res;
}

my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel             => 'error',
            mail2fActivation     => 1,
            mail2fCodeRegex      => '\d{4}',
            mail2fResendInterval => 30,
            mail2fTimeout        => 600,

            # Ext2F is allowed to rtyler only, and accepts any code
            ext2fActivation      => '$uid eq "rtyler"',
            ext2fCodeActivation  => 0,
            ext2FSendCommand     => '/bin/true',
            ext2FValidateCommand => '/bin/true',
            authentication       => 'Demo',
            userDB               => 'Same',
        }
    }
);

# Try to authenticate
# -------------------

subtest 'Login on first try' => sub {
    Time::Fake->reset;

    # Login on first try
    my $res  = init_login($client);
    my $code = expectSentCode($res);
    Time::Fake->offset('+5m');
    $res = validateCode( $res, $client, $code );
    my $id = expectCookie($res);
    $client->logout($id);
};

subtest 'Login after several resend' => sub {
    Time::Fake->reset;
    my $res  = init_login($client);
    my $code = expectSentCode($res);

    $res = resendCode( $res, $client );
    expectTooSoon($res);

    Time::Fake->offset("+8m");

    $res = resendCode( $res, $client );
    my $new_code = expectSentCode($res);
    is( $new_code, $code, "Code hasn't changed" );

    $res = validateCode( $res, $client, $code );
    my $id = expectCookie($res);
    $client->logout($id);
};

subtest 'Timeout after several resend' => sub {
    Time::Fake->reset;
    my $res  = init_login($client);
    my $code = expectSentCode($res);

    $res = resendCode( $res, $client );
    expectTooSoon($res);

    Time::Fake->offset("+8m");

    $res = resendCode( $res, $client );

    Time::Fake->offset("+16m");
    $res = resendCode( $res, $client );
    expectPortalError( $res, 82 );
};

subtest 'Second factor refused by its activation rule' => sub {
    Time::Fake->reset;

    # Mail2F token posted to the Ext2F check route
    my $res = init_login($client);
    expectSentCode($res);
    $res = postTokenTo( $res, $client, '/mail2fcheck?skin=bootstrap',
        '/ext2fcheck', 'code=123456' );
    expectPortalError( $res, 24 );

    # Mail2F token posted to the 2F choice route
    $res = init_login($client);
    expectSentCode($res);
    $res = postTokenTo( $res, $client, '/mail2fcheck?skin=bootstrap',
        '/2fchoice', 'sf=ext' );
    expectPortalError( $res, 24 );

    # The allowed module still works
    $res = init_login($client);
    my $code = expectSentCode($res);
    $res = validateCode( $res, $client, $code );
    my $id = expectCookie($res);
    $client->logout($id);
};

subtest 'Choice restricted to the chosen module' => sub {
    Time::Fake->reset;

    # rtyler may use both modules
    my $res = init_login( $client, 'rtyler' );
    my ( $host, $url, $query ) =
      expectForm( $res, undef, '/2fchoice', 'token' );
    like( $res->[2]->[0], qr/value="mail"/, 'Mail2F is proposed' );
    like( $res->[2]->[0], qr/value="ext"/,  'Ext2F is proposed' );

    # Choose Mail2F, then post its token to the Ext2F check route
    $res = postTokenTo( $res, $client, '/2fchoice', '/2fchoice', 'sf=mail' );
    like( $res->[2]->[0], qr,trspan="enterMail2fCode",, 'Mail2F selected' );
    $res = postTokenTo( $res, $client, '/mail2fcheck?skin=bootstrap',
        '/ext2fcheck', 'code=123456' );
    expectPortalError( $res, 24 );

    # Choose Ext2F and use it
    $res = init_login( $client, 'rtyler' );
    $res = postTokenTo( $res, $client, '/2fchoice', '/2fchoice', 'sf=ext' );
    $res = postTokenTo( $res, $client, '/ext2fcheck?skin=bootstrap',
        '/ext2fcheck', 'code=123456' );
    my $id = expectCookie($res);
    $client->logout($id);
};

clean_sessions();

done_testing();


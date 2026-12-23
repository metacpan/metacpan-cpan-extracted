use warnings;
use Test::More;
use strict;
use IO::String;
use JSON;
use Lemonldap::NG::Portal::Main::Constants qw(PE_NOTOKEN PE_BADCREDENTIALS);

require 't/test-lib.pm';

my $res;

my $client = LLNG::Manager::Test->new( {
        ini => {
            logLevel     => 'error',
            useSafeJail  => 1,
            requireToken => '"Bad rule"',
        }
    }
);

# Test normal first access
# ------------------------
ok( $res = $client->_get( '/', accept => 'text/html' ), 'Unauth request' );
count(1);

my ( $host, $url, $query ) = expectForm( $res, '#', undef, 'token' );
ok( $res->[2]->[0] =~ m%<input[^>]*name="password"%,
    'Password: Found password input' );
count(1);

$query =~ s/.*\b(token=[^&]+).*/$1/;

# Templates are cached (#3850): a new display must not show the previous token
ok( $res = $client->_get( '/', accept => 'text/html' ),
    'Unauth request again' );
my ( undef, undef, $query2 ) = expectForm( $res, '#', undef, 'token' );
$query2 =~ s/.*\b(token=[^&]+).*/$1/;
ok( $query2 ne $query, 'Login form contains a new token' );
count(2);

# Try to auth without token
ok(
    $res = $client->_post(
        '/',
        IO::String->new('user=dwho&password=dwho'),
        length => 23
    ),
    'Try to auth without token'
);
count(1);
expectReject($res);

my $json;
ok( $json = eval { from_json( $res->[2]->[0] ) }, 'Response is JSON' )
  or print STDERR "$@\n" . Dumper($res);
ok( $json->{error} == PE_NOTOKEN, 'Response is PE_NOTOKEN' )
  or explain( $json, "error => 81" );
count(2);

# Try to auth with token
$query .= '&user=dwho&password=dwho';
ok(
    $res =
      $client->_post( '/', IO::String->new($query), length => length($query) ),
    'Try to auth with token'
);
count(1);
expectOK($res);
my $id = expectCookie($res);

# Verify auth
ok( $res = $client->_get( '/', cookie => "lemonldap=$id" ), 'Verify auth' );
count(1);
expectOK($res);

# Try to reuse the same token
ok(
    $res =
      $client->_post( '/', IO::String->new($query), length => length($query) ),
    'Try to reuse the same token'
);
expectReject($res);
ok(
    $res = $client->_post(
        '/', IO::String->new($query),
        length => length($query),
        accept => 'text/html'
    ),
    'Verify that there is a new token'
);
expectForm( $res, '#', undef, 'token' );
count(2);

sub getToken {
    my $res = $client->_get( '/', accept => 'text/html' );
    my ( $host, $url, $query ) = expectForm( $res, '#', undef, 'token' );
    $query =~ s/.*\b(token=[^&]+).*/$1/;
    return $query;
}

# Logger capturing messages
my @logs;
{

    package t::CaptureLogger;
    sub new { bless {}, shift }
    foreach my $level (qw(error warn notice info debug)) {
        no strict 'refs';
        *$level = sub { push @logs, [ $level, $_[1] ] };
    }
}

my $origLogger = $client->p->logger;
$client->p->logger( t::CaptureLogger->new );

# Unknown user: UserDB failure regenerates the token (#3828)
$query = getToken() . '&user=unknown&password=unknown';
ok(
    $res = $client->_post(
        '/', IO::String->new($query),
        length => length($query),
        accept => 'text/html'
    ),
    'Try to auth with an unknown user'
);
expectForm( $res, '#', undef, 'token' );
ok( !( grep { $_->[0] eq 'error' } @logs ), 'No error logged' )
  or explain( \@logs );
count(2);

# setSecurity() failure is logged and does not change the result (#3828)
$query = getToken() . '&user=unknown&password=unknown';
@logs  = ();
{
    no warnings qw(once redefine);
    local *Lemonldap::NG::Portal::Lib::OneTimeToken::setToken =
      sub { die "Token storage unavailable\n" };
    ok(
        $res = $client->_post(
            '/',
            IO::String->new($query),
            length => length($query),
        ),
        'Try to auth with an unknown user while token storage fails'
    );
}
expectReject( $res, 401, PE_BADCREDENTIALS );
ok( (
        grep {
                  $_->[0] eq 'error'
              and $_->[1] =~
              /Unable to set login form security: Token storage unavailable/
        } @logs
    ),
    'setSecurity() error is logged'
) or explain( \@logs );
count(2);

# Modules without setSecurity() are silently skipped
@logs = ();
$client->p->setAuthSecurity( undef, bless( {}, 't::NoSecurity' ) );
ok( !@logs, 'Nothing logged for a module without setSecurity()' )
  or explain( \@logs );
count(1);

$client->p->logger($origLogger);

clean_sessions();

done_testing( count() );

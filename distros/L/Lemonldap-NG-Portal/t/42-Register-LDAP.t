use warnings;
use Test::More;
use strict;
use IO::String;
use Net::LDAP::Util qw(ldap_explode_dn);
use Lemonldap::NG::Portal::Register::LDAP;

no warnings 'once';

BEGIN {
    eval {
        require 't/test-lib.pm';
        require 't/smtp.pm';
    };
}

my $maintests = 13;
my ( $res, $user, $pwd );

SKIP: {
    skip 'LLNGTESTLDAP is not set', $maintests unless ( $ENV{LLNGTESTLDAP} );
    require 't/test-ldap.pm';

    eval 'require Email::Sender::Simple';
    if ($@) {
        skip 'Missing dependencies', $maintests;
    }

    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel                 => 'error',
                useSafeJail              => 1,
                portalDisplayRegister    => 1,
                authentication           => 'LDAP',
                userDB                   => 'Same',
                registerDB               => 'LDAP',
                captcha_register_enabled => 0,

                # Allow a character that is special in LDAP filters so that
                # the login uniqueness search exercises filter escaping
                userControl => '^[\w\.\-@()]+$',
                ldapServer  => $main::slapd_url,
                ldapBase                 => 'ou=users,dc=example,dc=com',
                managerDn                => 'cn=admin,dc=example,dc=com',
                managerPassword          => 'admin',
            }
        }
    );

    # Test normal first access
    # ------------------------
    ok(
        $res = $client->_get( '/register', accept => 'text/html' ),
        'Unauth request',
    );
    my ( $host, $url, $query ) =
      expectForm( $res, '#', undef, 'firstname', 'lastname', 'mail' );

    ok(
        $res = $client->_post(
            '/register',
            IO::String->new(
                'firstname=fôo&lastname=bar&mail=foobar%40badwolf.org'),
            length => 53,
            accept => 'text/html'
        ),
        'Ask to create account'
    );
    expectOK($res);

    my $mail = mail();
    ok( $mail =~ m#a href="http://auth.example.com/register\?(.*?)"#,
        'Found register token' );
    $query = $1;
    ok( $query =~ /register_token=/, 'Found register_token' );
    ok( $mail  =~ /fôo/,             'UTF-8 works' ) or explain( $mail, 'fôo' );

    ok(
        $res =
          $client->_get( '/register', query => $query, accept => 'text/html' ),
        'Push register_token'
    );
    expectOK($res);

    ok(
        mail() =~
          m#Your login is.+?<b>(\w+)</b>.*?Your password is.+?<b>(.*?)</b>#s,
        'Found user and password'
    );
    $user = $1;
    $pwd  = $2;
    ok( $user eq 'fbar', 'Get good login' );

    my $postString = 'user=' . $user . '&password=' . $pwd;
    ok(
        $res = $client->_post(
            '/', IO::String->new($postString),
            length => length($postString),
            accept => 'text/html'
        ),
        'Try to authenticate'
    );
    expectCookie($res);

    # A last name containing a filter character must not break the uniqueness
    # search. userControl allows it here, so the login is kept as-is and the
    # filter built by isLoginUsed() must escape it.
    ok(
        $res = $client->_post(
            '/register',
            IO::String->new(
                'firstname=a&lastname=%28&mail=paren%40badwolf.org'),
            length => 49,
            accept => 'text/html'
        ),
        'Ask to create account with a special character'
    );
    expectOK($res);

    $mail = mail();
    ok( $mail =~ m#a href="http://auth.example.com/register\?(.*?)"#,
        'Found register token for special character' );
    $query = $1;

    my $get_res = eval {
        local $SIG{ALRM} = sub { die "Timeout while computing login\n" };
        alarm 10;
        my $r = $client->_get(
            '/register',
            query  => $query,
            accept => 'text/html'
        );
        alarm 0;
        $r;
    };
    alarm 0;
    my $get_error = $@;
    ok(
        $res = $get_res,
        'Validate account with a special character without looping'
    ) or diag $get_error;
    expectOK($res) if $res;

    $mail = mail();
    my ($login) = $mail =~ /Your login is.+?<b>(.*?)<\/b>/s;
    is( $login, 'a(', 'Special characters are kept in the login' );
}

clean_sessions();

# Unit tests for the DN built by createUser(): a login containing DN special
# characters must be escaped in the new entry's RDN, so that the DN explodes
# back to the login stored in uid. Such logins require a userControl that
# allows these characters, but createUser() must escape them whatever the
# configuration is.
package RegisterLDAPTest::Logger;
sub new      { bless {}, shift }
sub AUTOLOAD { }
sub DESTROY  { }

package RegisterLDAPTest::Portal;
my $l = RegisterLDAPTest::Logger->new;
sub new        { bless {}, shift }
sub logger     { $l }
sub userLogger { $l }

package RegisterLDAPTest::Message;
sub new      { bless {}, shift }
sub is_error { 0 }
sub code     { 0 }
sub error    { '' }

package RegisterLDAPTest::Ldap;
our $dn;
sub new { bless {}, shift }
sub add { $dn = $_[1]; RegisterLDAPTest::Message->new }

package main;

my $base = 'ou=users,dc=example,dc=com';
my $conf = { ldapBase => $base };
my $p    = RegisterLDAPTest::Portal->new;
my $reg  = Lemonldap::NG::Portal::Register::LDAP->new( p => $p, conf => $conf );
$reg->ldap( RegisterLDAPTest::Ldap->new );

for my $login ( ',', 'ab,c', 'a+cn=x', '*"a=', 'a;b', 'a=b', ' a ' ) {
    my $req = bless {
        data => {
            registerInfo => {
                login     => $login,
                firstname => 'a',
                lastname  => 'b',
                mail      => 'a@b.c',
                password  => 'x',
            }
        }
      },
      'Lemonldap::NG::Common::PSGI::Request';

    $reg->createUser($req);

    my $rdns =
      ldap_explode_dn( $RegisterLDAPTest::Ldap::dn, casefold => 'none' );
    ok( $rdns, "DN for '$login' parses" );
    is_deeply(
        $rdns ? $rdns->[0] : undef,
        { uid => $login },
        "RDN is uid=<login> for '$login'"
    );
    is( $rdns->[-1]->{dc}, 'com', "base is kept for '$login'" )
      if $rdns;
}

done_testing();


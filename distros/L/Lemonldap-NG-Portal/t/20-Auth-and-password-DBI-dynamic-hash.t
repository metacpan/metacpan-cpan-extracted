use warnings;
use MIME::Base64;

use Test::More;
use strict;
use IO::String;
use Digest::SHA;

require 't/test-lib.pm';
my $maintests = 13;

# Hook SHA512 function into all new DBI connections
sub hook {
    my $old_connect = \&DBI::connect;
    no warnings 'redefine';
    *DBI::connect = sub {
        my $connection = $old_connect->(@_) or return;

        $connection->sqlite_create_function(
            'sha256', 1,
            sub {
                my $p = shift;
                return
                  unpack( 'H*',
                    Digest::SHA->new(256)->add( pack( 'H*', $p ) )->digest );
            }
        );
        $connection->sqlite_create_function(
            'sha512', 1,
            sub {
                my $p = shift;
                return
                  unpack( 'H*',
                    Digest::SHA->new(512)->add( pack( 'H*', $p ) )->digest );
            }
        );

        return $connection;
    }
}

my $res;

my $userdb = tempdb();

SKIP: {
    eval
'require DBD::SQLite; use Digest::SHA; use Lemonldap::NG::Portal::Lib::DBI';
    if ($@) {
        skip 'DBI/DBD::SQLite not found', $maintests;
    }
    hook();

    my $dbh = DBI->connect("dbi:SQLite:dbname=$userdb");

    $dbh->do('CREATE TABLE users (user text,password text,name text)');

    # password secret1
    $dbh->do("INSERT INTO users VALUES ('dwho','secret1','Doctor who')");

    # password secret2
    $dbh->do(
"INSERT INTO users VALUES ('rtyler','{sha256}NSJNDTRl106FX41poTbnnHROo1pnXTOTNgoyfL9jWaI=','Rose Tyler')"
    );

    # password secret3
    $dbh->do(
"INSERT INTO users VALUES ('jsmith','{ssha512}wr0zU/I6f7U4bVoeOlJnNFbhF0a9np59LUeNnhokohVI/wiNzt8Y4JujfOfNQiGuiVgY+xrYggfmgpke6KdjxKS7W0GR1ZCe','John Smith')"
    );

    #_password secret4
    $dbh->do(
"INSERT INTO users VALUES ('jenny','\$6\$LvcDEZkf9SAFXpnQ\$Dzy6.c.dxPfZ1IvE.xdIYVu7iX9ia8BYhPbR9SKv7.u1WWCd0AIFIM4eVd7q24CElR.NkGA.zlK86q48n7IUL1','The Doctors Daughter')"
    );

    # password secret2, stored with a scheme that is a regexp matching an
    # allowed scheme and an SQL expression: it must not be accepted
    $dbh->do(
        "INSERT INTO users VALUES (?,?,?)",
        undef,
        'badscheme',
"{ssha256('00')||sha256}bjQLnP+zepicpUTmu3gKLHiQHT+zNzh2hRGjBhevoB1SiRwA4pQDVutrgUzuREzAqpy1GCizkYdv+prMAs3mEDEyMzQ1Njc4",
        'Bad Scheme'
    );
    my $client = LLNG::Manager::Test->new( {
            ini => {
                logLevel                         => 'error',
                useSafeJail                      => 1,
                authentication                   => 'DBI',
                userDB                           => 'Same',
                dbiAuthChain                     => "dbi:SQLite:dbname=$userdb",
                dbiAuthUser                      => '',
                dbiAuthPassword                  => '',
                dbiAuthTable                     => 'users',
                dbiAuthLoginCol                  => 'user',
                dbiAuthPasswordCol               => 'password',
                dbiAuthPasswordHash              => '',
                dbiDynamicHashEnabled            => 1,
                dbiDynamicHashValidSchemes       => 'sha sha256 sha512',
                dbiDynamicHashValidSaltedSchemes =>
                  'ssha ssha256 ssha512 unixcrypt6',
                dbiDynamicHashNewPasswordScheme => 'ssha256',
                passwordDB                      => 'DBI',
                portalRequireOldPassword        => 1,
            }
        }
    );

    # Try to authenticate against plaintext password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=dwho&password=secret1'),
            length => 26
        ),
        'Authentication against plaintext password'
    );
    expectOK($res);
    my $id = expectCookie($res);
    $client->logout($id);

    # Try to authenticate against static hashed password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=rtyler&password=secret2'),
            length => 28
        ),
        'Authentication against static SHA-256 hashed password'
    );
    expectOK($res);
    $id = expectCookie($res);
    $client->logout($id);

    # Scheme stored in database must match an allowed scheme literally
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=badscheme&password=secret2'),
            length => 31
        ),
        'Authentication against password with a crafted hash scheme'
    );
    expectReject( $res, 401, 5 );

    # Try to authenticate against unix password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=jenny&password=secret4'),
            length => 27
        ),
        'Authentication against salted unix SHA-512 password'
    );
    expectOK($res);
    $id = expectCookie($res);

    $client->p->conf->{dbiDynamicHashNewPasswordScheme} = 'unixcrypt6';

    # Try to modify password
    ok(
        $res = $client->_post(
            '/',
            IO::String->new(
'oldpassword=secret4&newpassword=secret5&confirmpassword=secret5'
            ),
            cookie => "lemonldap=$id",
            accept => 'application/json',
            length => 63
        ),
        'Change password'
    );
    expectOK($res);
    $client->logout($id);

    my $sth = $dbh->prepare("SELECT password FROM users WHERE user='jenny';");
    $sth->execute();
    my $row = $sth->fetchrow_array;
    ok( $row =~ /^\$6/, 'Verify that password is hashed with correct scheme' );

    # Try to authenticate against new salted unix password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=jenny&password=secret5'),
            length => 27
        ),
        'Authentication against newly-modified unix password'
    );
    expectOK($res);
    $id = expectCookie($res);

    $client->logout($id);

    # Try to authenticate against salted password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=jsmith&password=secret3'),
            length => 28
        ),
        'Authentication against salted SHA-512 password'
    );
    expectOK($res);
    $id = expectCookie($res);

    $client->p->conf->{dbiDynamicHashNewPasswordScheme} = 'ssha256';

    # Try to modify password
    ok(
        $res = $client->_post(
            '/',
            IO::String->new(
'oldpassword=secret3&newpassword=secret4&confirmpassword=secret4'
            ),
            cookie => "lemonldap=$id",
            accept => 'application/json',
            length => 63
        ),
        'Change password'
    );
    expectOK($res);
    $client->logout($id);

    # Try to authenticate against new salted password
    ok(
        $res = $client->_post(
            '/', IO::String->new('user=jsmith&password=secret4'),
            length => 28
        ),
        'Authentication against newly-modified password'
    );
    expectOK($res);
    $id = expectCookie($res);

# Verify that password is hashed with correct scheme (dbiDynamicHashNewPasswordScheme)
    $sth = $dbh->prepare("SELECT password FROM users WHERE user='jsmith';");
    $sth->execute();
    $row = $sth->fetchrow_array;
    ok( $row =~ /^{ssha256}/,
        'Verify that password is hashed with correct scheme' );

    # The salt is made of 8 random bytes
    my ($b64) = $row =~ /^\{ssha256\}(.*)$/;
    ok(
        length( decode_base64($b64) ) == 40,
        'SHA-256 hash is followed by a 8 bytes salt'
    );
    {
        no warnings 'redefine';
        local *Crypt::URandom::urandom = sub { "\x01\xab" x ( $_[0] / 2 ) };
        my $salt = Lemonldap::NG::Portal::Lib::DBI->gen_salt;
        is( $salt, '01AB01AB01AB01AB',
            'gen_salt uses 8 bytes from Crypt::URandom' );
    }

    clean_sessions();
}
count($maintests);
done_testing( count() );

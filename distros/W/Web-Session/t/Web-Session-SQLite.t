# First test with SQLite: Basic Apache::Session usage
#!/usr/bin/perl

use strict;
use Test::More;
use File::Temp qw(mktemp);

my $dbfile = mktemp('tmp.db_XXXX');

plan skip_all => "DBD::SQLite is needed for this test"
  unless eval {
    require DBI;
    require DBD::SQLite;
    1;
  };

plan skip_all => "DBD::SQLite error : $@"
  unless eval {
    my $dbh;
    $dbh = DBI->connect( "dbi:SQLite:dbname=$dbfile", "", "" )
      or die $dbh->errstr;
    $dbh->do(
'CREATE TABLE sessions(id char(32) not null primary key,a_session text);'
    ) or die $dbh->errstr;
    $dbh->disconnect() or die $dbh->errstr;
  };

plan tests => 9;

use_ok('Web::Session::SQLite');

my %session;
ok(
    tie %session, 'Web::Session::SQLite',
    undef, { DataSource => "dbi:SQLite:$dbfile", Index => '' }
);

ok( $session{a} = 'foo' );
my $id = $session{_session_id};

untie %session;

ok(
    tie %session, 'Web::Session::SQLite',
    $id, { DataSource => "dbi:SQLite:$dbfile" }
);

ok( $session{a} eq 'foo' );
untie %session;

# Deleted while it is tied: not written back, update() dies
{
    my $args = { DataSource => "dbi:SQLite:$dbfile" };
    my ( %a, %b );
    tie %a, 'Web::Session::SQLite', $id, $args;
    tie %b, 'Web::Session::SQLite', $id, $args;
    tied(%b)->delete;
    untie %b;
    $a{a} = 'bar';
    ok( !eval { tied(%a)->save; 1 }, 'Deleted while tied: save() dies' );
    like( $@, qr/'\Q$id\E' was deleted or expired/,
        'Deleted while tied: error names the session' );
    ok( eval { untie %a; 1 }, "Deleted while tied: untie doesn't die" );
    my $dbh = DBI->connect( "dbi:SQLite:dbname=$dbfile", "", "" );
    ok( !$dbh->selectrow_array( 'SELECT 1 FROM sessions WHERE id = ?',
            undef, $id ),
        'Deleted while tied: not written back' );
    $dbh->disconnect;
}

unlink $dbfile if ( -e $dbfile );


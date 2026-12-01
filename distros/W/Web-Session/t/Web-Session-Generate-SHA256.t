use strict;
use warnings;
use File::Temp qw(tempdir);
use Test::More;

use_ok('Web::Session::Generate::SHA256');
use_ok('Web::Session::File');

sub newId {
    my $session = { args => {@_} };
    Web::Session::Generate::SHA256::generate($session);
    return $session->{data}->{_session_id};
}

like( newId(), qr/^[0-9a-f]{64}$/, '64 hexadecimal characters by default' );
isnt( newId(), newId(), 'two IDs differ' );
like( newId( IDLength => 32 ), qr/^[0-9a-f]{32}$/, 'IDLength' );
like( newId( IDLength => 33 ), qr/^[0-9a-f]{33}$/, 'odd IDLength' );

{
    no warnings qw(redefine once);
    local *Crypt::URandom::urandom = sub { die "no entropy\n" };

    my $session = { args => {} };
    ok( !eval { Web::Session::Generate::SHA256::generate($session); 1 },
        'generate() dies without random source' );
    like( $@, qr/no secure random source: no entropy/, 'error message' );
    ok( !exists $session->{data}, 'no predictable ID set' );

    my $dir = tempdir( CLEANUP => 1 );
    my %h;
    ok(
        !eval {
            tie %h, 'Web::Session::File', undef,
              { Directory => $dir, LockDirectory => $dir };
        },
        'File: a new session can not be tied'
    );
    opendir my $dh, $dir or die $!;
    is_deeply( [ grep { !/^\./ } readdir $dh ], [], 'File: nothing written' );

  SKIP: {
        skip 'DBD::SQLite not available', 3
          unless eval { require Web::Session::SQLite; require DBD::SQLite };
        my $dsn = "dbi:SQLite:dbname=$dir/sessions.db";
        DBI->connect( $dsn, '', '', { RaiseError => 1 } )
          ->do('CREATE TABLE sessions (id char(64) PRIMARY KEY, a_session text)');
        ok(
            !eval {
                tie %h, 'Web::Session::SQLite', undef,
                  { DataSource => $dsn, noreuse => 1 };
            },
            'SQLite: a new session can not be tied'
        );
        like( $@, qr/no secure random source/, 'SQLite: error of generate()' );
        is(
            DBI->connect( $dsn, '', '', { RaiseError => 1 } )
              ->selectrow_array('SELECT COUNT(*) FROM sessions'),
            0, 'SQLite: no row written'
        );
    }
}

for my $id ( 'abc123DEF', 'abc' ) {
    my $session = { data => { _session_id => $id } };
    ok( eval { Web::Session::Generate::SHA256::validate($session); 1 },
        "validate() accepts $id" );
}
for my $id ( '../etc/passwd', 'xyz', '' ) {
    my $session = { data => { _session_id => $id } };
    ok( !eval { Web::Session::Generate::SHA256::validate($session); 1 },
        'validate() rejects ' . quotemeta($id) );
}

done_testing();

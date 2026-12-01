use strict;
use warnings;
use Test::More;

# A new session written once, at untie, by the MySQL and MariaDBJSON stores
# (no database needed: the connection is faked)

plan skip_all => 'DBI is needed' unless eval { require DBI; 1 };

our ( @sql, @binds, $fail );

package FakeSth;
sub new        { my ( $class, $sql ) = @_; bless { sql => $sql }, $class }
sub bind_param { $_[0]->{binds}->[ $_[1] - 1 ] = $_[2] }
sub execute {
    die "Deadlock found\n" if ( $main::fail and $main::fail-- );
    push @main::sql,   $_[0]->{sql};
    push @main::binds, [ @{ $_[0]->{binds} || [] } ];
    1;
}
sub finish     { }
sub rows       { 1 }
sub fetchrow_arrayref { undef }

package FakeDbh;
sub new {
    bless { Driver => { Name => 'mysql' }, private_ws_pid => $$ }, shift;
}
sub prepare_cached   { FakeSth->new( $_[1] ) }
sub prepare          { FakeSth->new( $_[1] ) }
sub quote_identifier { "`$_[1]`" }
sub disconnect       { }

package main;

my @stores = ( 'Web::Session::Store::MySQL', 'Web::Session::Store::MariaDBJSON' );
foreach my $class (@stores) {
    eval "require $class; 1" or die $@;
    no strict 'refs';
    no warnings 'redefine';
    *{"${class}::connection"} = sub {
        my ( $self, $session ) = @_;
        return if ( $self->{dbh} );
        $self->{dbh} = $session->{args}->{Handle} // FakeDbh->new;
        $self->{table_name} = 'sessions';
    };
}

sub session {
    return {
        data       => { _session_id => 'id1' },
        serialized => '{"_session_id":"id1"}',
        args       => { @_ },
    };
}

foreach my $class (@stores) {
    my $name = $class =~ s/.*:://r;

    @sql = ();
    {
        my $store = $class->new;
        my $s     = session();
        $store->insert($s);
        is_deeply( \@sql, [], "$name: nothing written at tie" );
        $s->{data}->{uid} = 'dwho';
        $s->{serialized} = '{"_session_id":"id1","uid":"dwho"}';
        $store->update($s);
        is( scalar(@sql), 1, "$name: one statement at untie" );
        like( $sql[0], qr/^\s*INSERT INTO/, "$name: it is the INSERT" );
        $store->update($s);
        is( scalar(@sql), 1, "$name: saved again unchanged, not rewritten" );
    }
    is( scalar(@sql), 1, "$name: nothing written when freed" );

    @sql = ();
    { $class->new->insert( session() ) }
    is( scalar(@sql), 1, "$name: untied unmodified, inserted when freed" );
    like( $sql[0] // '', qr/^\s*INSERT INTO/,
        "$name: untied unmodified, it is the INSERT" );

    @sql = ();
    {
        my $store = $class->new;
        my $s     = session();
        $store->insert($s);
        is( $store->remove($s), 1, "$name: removed in its tie, true" );
    }
    is_deeply( \@sql, [], "$name: removed in its tie, nothing written" );

    @sql = ();
    {
        my $store = $class->new;
        $store->insert( session() );
        $store->{dbh}->{private_ws_pid} = -1;
    }
    is_deeply( \@sql, [], "$name: parent's new session left to the parent" );

    @sql = ();
    {
        my $store = $class->new;
        $store->insert( session( Handle => FakeDbh->new ) );
        is( scalar(@sql), 1, "$name: caller's Handle, inserted at tie" );
    }

    # A failed INSERT is tried again when the store is freed, with the data
    # of the failed save, not those of the tie
    @sql = @binds = ();
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        {
            my $store = $class->new;
            my $s     = session();
            $store->insert($s);
            $s->{data}->{uid} = 'dwho';
            $s->{serialized} = '{"_session_id":"id1","uid":"dwho"}';
            local $fail = 1;
            ok( !eval { $store->update($s); 1 },
                "$name: failed INSERT, update() dies" );
        }
        is( scalar(@sql), 1, "$name: failed INSERT, tried again when freed" );
        is( $binds[0]->[1], '{"_session_id":"id1","uid":"dwho"}',
            "$name: tried again with the data of the failed save" );
        is( $binds[0]->[0], 'id1', "$name: under the id of the tie" );
        is_deeply( \@warnings, [], "$name: written, no warning" );
    }
}

done_testing();

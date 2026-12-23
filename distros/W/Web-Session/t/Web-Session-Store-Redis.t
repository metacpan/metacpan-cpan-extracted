use strict;
use warnings;
use Test::More;

# Lets the HEXPIRE probe cache be tested across time
our $fakeTime;
BEGIN { *CORE::GLOBAL::time = sub () { $main::fakeTime // CORE::time } }

# Store::Redis::update with a mock Redis object (no server needed)
package MockRedis;
sub new { my ( $class, %res ) = @_; bless { calls => [], res => \%res }, $class }

sub AUTOLOAD {
    my $self = shift;
    our $AUTOLOAD;
    ( my $m = $AUTOLOAD ) =~ s/.*:://;
    return if $m eq 'DESTROY';

    # Pipelined command: the reply goes to the callback, called by
    # wait_all_responses()
    my $cb = ref( $_[-1] ) eq 'CODE' ? pop : undef;
    push @{ $self->{calls} }, [ $m, @_ ];
    $self->{trips}++ unless ($cb);
    my $res = $self->{res}->{$m};

    # A list of replies is consumed one by one, a code ref is called. A
    # reply MockRedis::Error->new($msg) is an error reply
    $res = shift @$res if ( ref($res) eq 'ARRAY' );
    $res = $res->(@_) if ( ref($res) eq 'CODE' );
    if ($cb) {
        push @{ $self->{cbs} },
          ref($res) eq 'MockRedis::Error'
          ? sub { $cb->( undef, $$res ) }
          : sub { $cb->($res) };
        return;
    }
    die "[$m] $$res\n" if ( ref($res) eq 'MockRedis::Error' );
    return $res;
}

sub wait_all_responses {
    my $cbs = delete $_[0]->{cbs} || [];
    $_[0]->{trips}++ if (@$cbs);
    $_->() foreach @$cbs;
}

package MockRedis::Error;
sub new { my ( $class, $msg ) = @_; bless \$msg, $class }

package main;

plan skip_all => 'Redis module is needed'
  unless eval { require Web::Session::Store::Redis; 1 };

# %res: replies of the mock, SET replies OK unless set => undef
sub run {
    my ( $index, $extra, %res ) = @_;
    %res = ( set => 'OK', %res );
    my $store = bless { cache => MockRedis->new(%res) },
      'Web::Session::Store::Redis';
    my $unserialized = 0;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $session = {
        data        => { _session_id => 'id1', uid => 'dwho' },
        serialized  => '{}',
        args        => { Index => $index, %{ $extra || {} } },
        unserialize => sub {
            $unserialized++;
            $_[0]->{data} = { _session_id => 'id1', uid => 'rtyler' };
        },
    };
    my $ret = eval { $store->update($session) };
    my $err = $@;
    return ( $store->{cache}->{calls}, $unserialized, \@warnings, $session,
        $ret, $err );
}

my $STATUS = Web::Session::Store::Redis::STATUS();
my $READ   = Web::Session::Store::Redis::READ();

# A new session: insert() at tie, written by update() at untie
sub created {
    my ( $store, $session ) = @_;
    $store->insert($session);
    return $store->update($session);
}

my ( $calls, $unser, $warn, $stored, $ret ) = run('');
is_deeply( $calls, [ [ 'set', 'id1', '{}', 'XX' ] ],
    'Without index: session overwritten, no read' );
is( $ret, 1, 'Without index: update() returns true' );
is( $stored->{$STATUS}, 'overwritten',
    'Without index, version unknown: status' );
is( $unser, 0, 'Without index: old session not decoded' );
is_deeply( $warn, [], 'Without index: no warning' );

( $calls, $unser ) = run( '', { TTL => 10 } );
is_deeply( $calls, [ [ 'set', 'id1', '{}', 'EX', 10, 'XX' ] ],
    'Without index: TTL is kept' );

( $calls, $unser ) = run( [] );
is_deeply( $calls, [ [ 'set', 'id1', '{}', 'XX' ] ], 'Empty index list' );

( $calls, $unser, $warn, $stored, $ret ) = run('uid');
is( $ret, 1, 'With index: update() returns true' );
is( $stored->{$STATUS}, 'overwritten', 'With index, version unknown: status' );
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(get set sadd)],
    'With index: old session read, index updated'
);
is_deeply( $calls->[1], [ 'set', 'id1', '{}', 'XX' ],
    'With index: session overwritten' );
is_deeply( $warn, [], 'With index: no warning' );

( $calls, $unser ) = run( 'uid', { TTL => 10 }, get => '{}' );
is_deeply(
    $calls,
    [
        [ 'get', 'id1' ],
        [ 'set', 'id1', '{}', 'EX', 10, 'XX' ],
        [ 'srem', 'uid_rtyler', 'id1' ],
        [ 'sadd', 'uid_dwho',   'id1' ],
    ],
    'With index and TTL: old index entry replaced'
);

# Session deleted or expired since it was read: SET XX replies nil
foreach my $case (
    [ 'without index',          '' ],
    [ 'without index, with TTL', '', { TTL => 10 } ],
    [ 'with index',             'uid' ],
    [ 'with index and TTL', 'uid', { TTL => 10 }, get => '{}' ],
  )
{
    my ( $name, $index, $extra, %res ) = @$case;
    my $err;
    ( $calls, $unser, $warn, $stored, $ret, $err ) =
      run( $index, $extra, %res, set => undef );
    like(
        $err,
        qr/'id1' was deleted or expired/,
        "Deleted session, $name: update() dies, naming the session"
    );
    is( $stored->{$STATUS}, 'deleted', "Deleted session, $name: status" );
    my @set = grep { $_->[0] eq 'set' } @$calls;
    is( scalar(@set), 1, "Deleted session, $name: one SET" );
    is( $set[0]->[-1], 'XX', "Deleted session, $name: SET XX" );
    is_deeply( [ grep { $_->[0] =~ /^s(?:add|rem)$/ } @$calls ],
        [], "Deleted session, $name: index sets untouched" );
    is_deeply( $warn, [], "Deleted session, $name: no warning" );
}

# utimeOffset: expiration computed from _utime
sub ttl {
    my ( $data, %args ) = @_;
    return Web::Session::Store::Redis::_ttl(
        { data => $data, args => \%args } );
}
my $now = time;
# time() may change during the test
sub near { ok( abs( $_[0] - $_[1] ) <= 1, $_[2] ) }
near( ttl( { _utime => $now }, utimeOffset => 3600 ),
    3600, 'utimeOffset: _utime + offset' );
near( ttl( { _utime => $now + 600 }, utimeOffset => 3600 ),
    4200, 'utimeOffset: _utime in the future (shifted by Lemonldap::NG)' );
is( ttl( { _utime => $now - 7200 }, utimeOffset => 3600 ),
    1, 'utimeOffset: expired session kept 1 second' );
near( ttl( { _utime => "$now.5" }, utimeOffset => 10 ),
    10, 'utimeOffset: decimal _utime' );
near( ttl( { _utime => $now }, utimeOffset => 3600, TTL => 10 ),
    3600, 'utimeOffset: preferred to TTL' );
is( ttl( { _utime => 'abc' }, utimeOffset => 3600, TTL => 10 ),
    10, 'utimeOffset: invalid _utime falls back to TTL' );
is( ttl( {}, utimeOffset => 3600 ), undef, 'utimeOffset: no _utime, no TTL' );
is(
    ttl(
        { _utime => $now, _session_kind => 'Persistent' },
        utimeOffset => 3600
    ),
    undef,
    'utimeOffset: persistent sessions never expire'
);
is(
    ttl(
        { _utime => $now, _session_kind => 'Persistent' },
        utimeOffset => 3600,
        TTL         => 10
    ),
    10,
    'utimeOffset: persistent sessions keep TTL'
);
is( ttl( { _utime => $now }, utimeOffset => '', TTL => 10 ),
    10, 'utimeOffset: empty value ignored' );
is( ttl( { _utime => $now }, utimeOffset => 0 ),
    undef, 'utimeOffset: 0 disables it' );
is( ttl( { _utime => $now }, utimeOffset => '00' ),
    undef, "utimeOffset: '00' disables it" );

# utimeOffset: session and index entries written in one pipelined transaction
{

    package MockTx;
    our ( %queueErr, %execErr, %croak, $execReply, @execReplies );
    sub new { bless { calls => [], cbs => [] }, shift }

    sub AUTOLOAD {
        my $self = shift;
        our $AUTOLOAD;
        ( my $m = $AUTOLOAD ) =~ s/.*:://;
        return if $m eq 'DESTROY';
        my $cb = ref( $_[-1] ) eq 'CODE' ? pop : undef;
        push @{ $self->{calls} }, [ $m, @_ ];
        $self->{trips}++ unless ($cb);
        die "[$m] Not connected\n" if ( $croak{$m} );
        return unless ($cb);
        # Commands of the transaction
        my ($multi) =
          grep { $self->{calls}->[$_]->[0] eq 'multi' }
          reverse 0 .. $#{ $self->{calls} };
        my @tx =
          $m eq 'exec'
          ? @{ $self->{calls} }[ $multi + 1 .. $#{ $self->{calls} } - 1 ]
          : ();
        push @{ $self->{cbs} }, sub {
            if ( $m eq 'exec' ) {

                # @execReplies: 'nil' for an EXEC aborted by WATCH
                if (@execReplies) {
                    my $res = shift @execReplies;
                    return $cb->( $res eq 'nil' ? undef : $res );
                }
                return $cb->($execReply) if ($execReply);
                return $cb->( undef, 'EXECABORT Transaction discarded' )
                  if ( grep { $queueErr{ $_->[0] } } @tx );
                $cb->( [ map { [ 1, $execErr{ $_->[0] } ] } @tx ] );
            }
            elsif ( $queueErr{$m} ) { $cb->( undef, $queueErr{$m} ) }
            else {
                $cb->( $m =~ /^(?:multi|watch|unwatch)\z/ ? 'OK' : 'QUEUED' );
            }
        };
    }

    sub wait_all_responses {
        $_[0]->{trips}++ if ( @{ $_[0]->{cbs} } );
        $_->() foreach @{ $_[0]->{cbs} };
        $_[0]->{cbs} = [];
    }

    # GET of the session, outside the transaction: $reply is computed when
    # the command is sent (it may die, as a client error)
    sub mockGet {
        my ( $self, $reply, @args ) = @_;
        my $cb = ref( $args[-1] ) eq 'CODE' ? pop @args : undef;
        push @{ $self->{calls} }, ['get'];
        $self->{trips}++ unless ($cb);
        my $res = ref($reply) eq 'CODE' ? $reply->() : $reply;
        return $res unless ($cb);
        push @{ $self->{cbs} }, sub { $cb->($res) };
        return;
    }
}

sub tx {
    my ( $method, $data, $old, %args ) = @_;
    my $store = bless { cache => MockTx->new }, 'Web::Session::Store::Redis';
    my $old_raw = $old ? 'old' : undef;
    no warnings qw(redefine once);
    local *MockTx::get = sub { shift->mockGet( $old_raw, @_ ) };
    my $session = {
        data        => { _session_id => 'id1', %$data },
        serialized  => '{}',
        args        => { Index => 'uid', utimeOffset => 60, %args },
        unserialize => sub { $_[0]->{data} = $old },
    };
    my $ret = eval {
        $method eq 'insert'
          ? created( $store, $session )
          : $store->$method($session);
    };
    my $err = $@;
    die $err if ( $err and !$MockTx::catch );
    my @calls =
      grep { $_->[0] !~ /^(?:get|watch)\z/ } @{ $store->{cache}->{calls} };

    # The expiration is checked apart
    my @ttl;
    foreach (@calls) {
        if ( $_->[0] eq 'set' and @$_ > 3 ) { push @ttl, splice( @$_, 4 ) }
        if ( $_->[0] eq 'hexpire' ) { push @ttl, splice( @$_, 2, 1, 'TTL' ) }
    }
    return ( \@calls, \@ttl, $session, $ret, $err );
}

{
    my ( $calls, $ttl ) = tx( 'insert', { uid => 'dwho', _utime => $now } );
    is_deeply(
        $calls,
        [
            ['multi'],
            [ 'set',     'id1',          '{}', 'EX' ],
            [ 'srem',    'uid_dwho',     'id1' ],
            [ 'hset',    'hidx:uid_dwho', 'id1', 1 ],
            [ 'hexpire', 'hidx:uid_dwho', 'TTL', 'FIELDS', 1, 'id1' ],
            ['exec'],
        ],
        'insert: session and index hash entry in one transaction'
    );
    near( $ttl->[0], 60, 'insert: session expiration' );
    is( $ttl->[1], $ttl->[0], 'insert: index entry expires with the session' );
    my ( undef, undef, $inserted, $insertRet ) =
      tx( 'insert', { uid => 'dwho', _utime => $now } );
    is( $insertRet, 1, 'insert: returns true' );
    is( $inserted->{$STATUS}, 'written', 'insert: status' );

    ( $calls, $ttl ) = tx( 'insert',
        { uid => 'dwho', _utime => $now, _session_kind => 'Persistent' } );
    is_deeply(
        $calls,
        [
            ['multi'],
            [ 'set',  'id1',           '{}' ],
            [ 'hdel', 'hidx:uid_dwho', 'id1' ],
            [ 'sadd', 'uid_dwho',      'id1' ],
            ['exec'],
        ],
        'insert: session without expiration indexed in the set'
    );

    ( $calls, $ttl ) = tx( 'update', { uid => 'new', _utime => $now },
        { uid => 'old', _utime => $now } );
    is_deeply(
        [ map { "$_->[0] $_->[1]" } @$calls[ 1 .. 5 ] ],
        [
            'set id1', 'srem uid_old', 'hdel hidx:uid_old', 'srem uid_new',
            'hset hidx:uid_new'
        ],
        'update: old value removed from both indexes'
    );

    ( $calls, $ttl ) = tx( 'update', { _utime => $now },
        { uid => 'old', _utime => $now } );
    is_deeply(
        [ map { join ' ', grep { defined } @$_[ 0, 1 ] } @$calls ],
        [ 'multi', 'set id1', 'srem uid_old', 'hdel hidx:uid_old', 'exec' ],
        'update: removed value'
    );

    my $same = { uid => 'new', _utime => $now };
    my ( $session, $ret );
    ( $calls, $ttl, $session, $ret ) = tx( 'update', $same, $same );
    is( $ttl->[1], 'XX', 'update: SET XX' );
    is( $ret, 1, 'update: returns true' );
    is( $session->{$STATUS}, 'overwritten', 'update, version unknown: status' );
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        local $MockTx::execReply = [ [undef], ( [1] ) x 3 ];
        local $MockTx::catch = 1;
        my $err;
        ( $calls, $ttl, $session, $ret, $err ) = tx( 'update', $same, $same );
        like( $err, qr/'id1' was deleted or expired/,
            'SET XX refused: update() dies' );
        is( $session->{$STATUS}, 'deleted', 'SET XX refused: status' );
        is_deeply(
            [ map { join ' ', grep { defined } @$_[ 0, 1 ] } @$calls ],
            [
                'multi',        'set id1',
                'srem uid_new', 'hset hidx:uid_new',
                'hexpire hidx:uid_new', 'exec',
                'hdel hidx:uid_new'
            ],
            'SET XX refused: added index entry removed'
        );
        is_deeply( \@warnings, [], 'SET XX refused: no warning' );
    }

    local $MockTx::queueErr{hexpire} =
      "ERR unknown command 'HEXPIRE', with args beginning with: ...";
    ok( !eval { tx( 'insert', { uid => 'dwho', _utime => $now } ); 1 },
        'Redis without HEXPIRE: write fails' );
    like( $@, qr/^utimeOffset needs Redis >= 7\.4 or Valkey >= 9: \[hexpire\]/,
        'Redis without HEXPIRE: explicit error' );

    local $MockTx::queueErr{hexpire} =
      "NOPERM User app has no permissions to run the 'hexpire' command";
    ok( !eval { tx( 'insert', { uid => 'dwho', _utime => $now } ); 1 },
        'HEXPIRE forbidden: write fails' );
    like( $@, qr/^\[hexpire\] NOPERM/, 'HEXPIRE forbidden: error of Redis' );
}
# set, srem, hset, hexpire
foreach my $bad ( [], ['OK'], [ ( [ 1, undef ] ) x 3, 'QUEUED' ], 'OK' ) {
    local $MockTx::execReply = $bad;
    ok( !eval { tx( 'insert', { uid => 'dwho', _utime => $now } ); 1 },
        'unexpected EXEC reply: write fails' );
    is( $@, "[exec] unexpected reply\n", 'unexpected EXEC reply: error' );
}
{
    my $store = bless { cache => MockRedis->new },
      'Web::Session::Store::Redis';
    created( $store,
        {
            data       => { _session_id => 'id1', _utime => $now },
            serialized => '{}',
            args       => { Index => '', utimeOffset => 60 },
        }
    );
    my $calls = $store->{cache}->{calls};
    my $ttl   = splice( @{ $calls->[0] }, 4 );
    is_deeply( $calls, [ [ 'set', 'id1', '{}', 'EX' ] ],
        'insert without index: no transaction' );
    near( $ttl, 60, 'insert without index: expiration' );
}
{
    local $MockTx::execErr{srem} = 'WRONGTYPE Operation against a key';
    ok( eval { tx( 'insert', { uid => 'dwho', _utime => $now } ); 1 },
        'error of a removal ignored' );
    local $MockTx::execErr{hset} = 'WRONGTYPE Operation against a key';
    ok( !eval { tx( 'insert', { uid => 'dwho', _utime => $now } ); 1 },
        'error of an addition fails the write' );
    like( $@, qr/^\[hset\] WRONGTYPE/, 'error of an addition: message' );
}
{
    local $MockTx::croak{hset} = 1;
    my $store = bless { cache => MockTx->new }, 'Web::Session::Store::Redis';
    ok(
        !eval {
            created( $store,
                {
                    data => { _session_id => 'id1', uid => 'a', _utime => $now },
                    serialized => '{}',
                    args       => { Index => 'uid', utimeOffset => 60 },
                }
            );
            1;
        },
        'client error in the transaction: write fails'
    );
    like( $@, qr/^\[hset\] Not connected/, 'client error: message' );
    is( $store->{cache}->{calls}->[-1]->[0],
        'discard', 'client error: transaction discarded' );
}
{
    my $store = bless { cache => MockRedis->new },
      'Web::Session::Store::Redis';
    $store->remove(
        {
            data => { _session_id => 'id1', uid => 'dwho' },
            args => { Index => 'uid', utimeOffset => 60 },
        }
    );
    is_deeply(
        $store->{cache}->{calls},
        [
            [ 'srem', 'uid_dwho',      'id1' ],
            [ 'hdel', 'hidx:uid_dwho', 'id1' ],
            [ 'del',  'id1' ]
        ],
        'remove: session removed from both indexes'
    );
}

# Index entries are written in the same round trip as the session (insert)
# or in one round trip after it (update); remove() needs one round trip
{
    my $pipe = sub {
        my ( $method, $session, %res ) = @_;
        my $store = bless { cache => MockRedis->new( set => 'OK', %res ) },
          'Web::Session::Store::Redis';
        my $ret = eval {
        $method eq 'insert'
          ? created( $store, $session )
          : $store->$method($session);
    };
        return ( $store->{cache}, $ret, $@ );
    };
    my $session = sub {
        return {
            data => { _session_id => 'id1', uid => 'dwho', mail => 'd@w' },
            serialized => '{}',
            args       => { Index => 'uid mail', @_ },
        };
    };

    my ($r) = $pipe->( 'insert', $session->() );
    is_deeply(
        $r->{calls},
        [
            [ 'set',  'id1',      '{}' ],
            [ 'sadd', 'uid_dwho', 'id1' ],
            [ 'sadd', 'mail_d@w', 'id1' ],
        ],
        'insert: session and index entries'
    );
    is( $r->{trips}, 1, 'insert: one round trip' );

    my $s = $session->();
    $s->{unserialize} =
      sub { $_[0]->{data} = { _session_id => 'id1', uid => 'old' } };
    ($r) = $pipe->( 'update', $s, get => '{}' );
    is_deeply(
        [ map { "$_->[0] $_->[1]" } @{ $r->{calls} } ],
        [ 'get id1', 'set id1', 'srem uid_old', 'sadd uid_dwho',
            'sadd mail_d@w' ],
        'update, version unknown: index entries replaced'
    );
    is( $r->{trips}, 3, 'update: index entries in one round trip' );

    ($r) = $pipe->( 'remove', $session->( utimeOffset => 60 ) );
    is_deeply(
        [ map { "$_->[0] $_->[1]" } @{ $r->{calls} } ],
        [
            'srem uid_dwho', 'hdel hidx:uid_dwho',
            'srem mail_d@w', 'hdel hidx:mail_d@w',
            'del id1'
        ],
        'remove: index entries and session'
    );
    is( $r->{trips}, 1, 'remove: one round trip' );

    my ( $ret, $err );
    ( $r, $ret, $err ) = $pipe->(
        'insert', $session->(),
        sadd => MockRedis::Error->new('OOM command not allowed')
    );
    is( $err, "[sadd] OOM command not allowed\n", 'insert: SADD error raised' );
    ( $r, $ret, $err ) = $pipe->(
        'remove', $session->(),
        srem => MockRedis::Error->new('WRONGTYPE Operation')
    );
    is( $err, '', 'remove: SREM error ignored' );
    is( $r->{calls}->[-1]->[0], 'del', 'remove: session deleted anyway' );
    ( $r, $ret, $err ) = $pipe->(
        'remove', $session->(),
        del => MockRedis::Error->new('READONLY replica')
    );
    is( $err, "[del] READONLY replica\n", 'remove: DEL error raised' );

    # A client error while sending: the replies already due are read, so
    # that they are not taken for those of the next commands
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        my $store = bless {
            cache => MockRedis->new(
                set  => 'OK',
                sadd => sub { die "Not connected\n" }
            )
          },
          'Web::Session::Store::Redis';
        $r = $store->{cache};
        my $s = $session->();
        $store->insert($s);
        ok( !eval { $store->update($s) }, 'new session, client error: dies' );
        is( $@, "Not connected\n", 'new session, client error: raised' );
        is( $r->{trips}, 1,
            'new session, client error: pending replies read' );
        is( $r->{cbs}, undef, 'new session, client error: no reply left' );
        $r->{res}->{sadd} = 1;
        is( $store->update($s), 1, 'new session, saved again: stored' );
        is_deeply(
            [ map { $_->[0] } @{ $r->{calls} }[ 2 .. 4 ] ],
            [qw(set sadd sadd)],
            'new session, saved again: written again, no version check'
        );
        undef $store;
        is( scalar( @{ $r->{calls} } ), 5, 'new session written: nothing left' );

        # Tried again when the store is freed, with the data of the failed
        # save: the tie's (an empty session) would replace what the failed
        # write may have stored
        ( $store, $s ) =
          ( bless( { cache => $r }, 'Web::Session::Store::Redis' ), $session->() );
        $r->{res}->{sadd} = sub { die "Not connected\n" };
        $store->insert($s);
        $s->{serialized} = '{"uid":"dwho"}';
        ok( !eval { $store->update($s) }, 'new session not written: dies' );
        is_deeply( \@warnings, [], 'new session not written: no warning yet' );
        undef $store;
        is( scalar( @{ $r->{calls} } ), 9,
            'new session not written: tried again when freed' );
        is_deeply(
            $r->{calls}->[7],
            [ 'set', 'id1', '{"uid":"dwho"}' ],
            'new session not written: with the data of the failed save'
        );
        is( scalar(@warnings), 1, 'new session not written again: warning' );
        like( $warnings[0] // '',
            qr/unable to store new session id1: Not connected/,
            'new session not written again: message' );

        # The failed write may have stored the session: remove() deletes it
        $store = bless( { cache => $r }, 'Web::Session::Store::Redis' );
        $store->insert($s);
        eval { $store->update($s) };
        $store->remove($s);
        is( $r->{calls}->[-1]->[0], 'del', 'tried, then removed: deleted' );
        undef $store;
        is( $r->{calls}->[-1]->[0], 'del', 'tried, then removed: not written' );
    }
}

# A new session is written once, at untie
{
    my $new = sub {
        my $store = bless {
            cache => MockRedis->new(
                set  => 'OK',
                eval => sub { ['written'] },
                @_
            )
          },
          'Web::Session::Store::Redis';
        my $s = {
            data       => { _session_id => 'id1' },
            serialized  => '{"_session_id":"id1"}',
            args        => { Index => 'uid' },
            unserialize => \&Web::Session::Serialize::JSON::unserializeLatin1,
        };
        $store->insert($s);
        return ( $store, $store->{cache}, $s );
    };

    my ( $store, $r, $s ) = $new->();
    is_deeply( $r->{calls} // [], [], 'insert: nothing written at tie' );
    $s->{data}->{uid} = 'dwho';
    $s->{serialized} = '{"_session_id":"id1","uid":"dwho"}';
    is( $store->update($s), 1, 'new session: update() returns true' );
    is_deeply(
        $r->{calls},
        [
            [ 'set',  'id1',      $s->{serialized} ],
            [ 'sadd', 'uid_dwho', 'id1' ]
        ],
        'new session: written with its index entries, no version check'
    );
    is( $r->{trips}, 1, 'new session: one round trip' );
    is( $s->{$STATUS}, 'written', 'new session: status' );
    is( $s->{$READ}, $s->{serialized}, 'new session: version written kept' );
    $s->{data}->{uid} = 'rtyler';
    $s->{serialized} = '{"_session_id":"id1","uid":"rtyler"}';
    $store->update($s);
    is( $r->{calls}->[2]->[0], 'eval',
        'saved again in the same tie: version checked' );
    is_deeply(
        [ map { "$_->[0] $_->[1]" } @{ $r->{calls} }[ 3, 4 ] ],
        [ 'srem uid_dwho', 'sadd uid_rtyler' ],
        'saved again in the same tie: index entry replaced'
    );
    undef $store;
    is( scalar( @{ $r->{calls} } ), 5, 'written: nothing left when freed' );

    ( $store, $r, $s ) = $new->();
    undef $store;
    is_deeply(
        $r->{calls},
        [ [ 'set', 'id1', '{"_session_id":"id1"}' ] ],
        'new session untied unmodified: written when the store is freed'
    );

    ( $store, $r, $s ) = $new->();
    is( $store->remove($s), 1, 'new session removed in its tie: true' );
    undef $store;
    is_deeply( $r->{calls} // [], [],
        'new session removed in its tie: nothing written nor deleted' );

    ( $store, $r, $s ) = $new->();
    $s->{data}->{_session_id} = 'other';
    $store->update($s);
    is( $r->{calls}->[0]->[1], 'id1',
        'new session: written under the id it had at tie' );
    is( $s->{data}->{_session_id}, 'other', 'new session: data unchanged' );

    ( $store, $r, $s ) = $new->();
    $store->{pending}->{pid} = $$ + 1;
    undef $store;
    is_deeply( $r->{calls} // [], [],
        "new session of the parent process: left to it" );

    ( $store, $r, $s ) = $new->();
    Web::Session::Store::Redis::_flushPending();
    is_deeply(
        $r->{calls},
        [ [ 'set', 'id1', '{"_session_id":"id1"}' ] ],
        'end of program: new session still tied written'
    );
    undef $store;
    is( scalar( @{ $r->{calls} } ), 1, 'end of program: written once' );
}

# A reused connection broken (Redis restarted, failover) is forgotten; a
# read is tried again at once on a new connection
{
    no warnings qw(redefine once);
    my $ID1 = '{"_session_id":"id1"}';
    my @new;
    local *Web::Session::Store::Redis::_getRedis = sub {
        my $r = MockRedis->new( get => $ID1 );
        push @new, $r;
        $Web::Session::Store::Redis::reused_connections{ $_[1]->{reuse} } = $r
          if ( $_[1]->{reuse} );
        return $r;
    };
    my $broken = sub {
        my ( $msg, %args ) = @_;
        my $r = MockRedis->new(
            map { ( $_ => sub { die "$msg\n" } ) } qw(get set eval sadd del)
        );
        $Web::Session::Store::Redis::reused_connections{ $args{reuse} } = $r
          if ( $args{reuse} );
        my $store = bless { cache => $r }, 'Web::Session::Store::Redis';
        my $s     = {
            data       => { _session_id => 'id1' },
            serialized => '{}',
            args       => { %args },
        };
        return ( $store, $s, $r );
    };
    local %Web::Session::Store::Redis::reused_connections;

    my ( $store, $s, $r ) =
      $broken->( 'Not connected to any server', reuse => 'k' );
    is( $store->materialize($s), $ID1, 'Broken connection: read again' );
    is( scalar(@new), 1, 'Broken connection: one new connection' );
    is( $store->{cache}, $new[0], 'Broken connection: store uses it' );
    is( $Web::Session::Store::Redis::reused_connections{k},
        $new[0], 'Broken connection: reused next time' );

    @new = ();
    ( $store, $s, $r ) = $broken->(
        '[get] Error while reading from Redis server: Resource temporarily '
          . 'unavailable',
        reuse => 'k'
    );
    ok( eval { $store->materialize($s); 1 }, 'Read timeout: read again' );

    ( $store, $s, $r ) = $broken->(
        "[eval] READONLY You can't write against a read only replica.",
        reuse => 'k'
    );
    $s->{ Web::Session::Store::Redis::READ() } = '{}';
    ok( !eval { $store->update($s); 1 }, 'Failover: write not retried' );
    like( $@, qr/READONLY/, 'Failover: error raised' );
    is_deeply( [ map { $_->[0] } @{ $r->{calls} } ],
        ['eval'], 'Failover: no fallback without Lua' );
    ok( !exists $Web::Session::Store::Redis::reused_connections{k},
        'Failover: connection forgotten' );

    ( $store, $s, $r ) = $broken->( 'Not connected to any server', reuse => 'k' );
    ok( !eval { $store->remove($s); 1 }, 'Broken connection: remove dies' );
    ok( !exists $Web::Session::Store::Redis::reused_connections{k},
        'Broken connection, remove: connection forgotten' );

    ( $store, $s, $r ) =
      $broken->( 'WRONGTYPE Operation against a key', reuse => 'k' );
    ok( !eval { $store->materialize($s); 1 }, 'Other error: raised' );
    is( $Web::Session::Store::Redis::reused_connections{k},
        $r, 'Other error: connection kept' );

    @new = ();
    ( $store, $s, $r ) = $broken->('Not connected to any server');
    ok( !eval { $store->materialize($s); 1 },
        'Not reused: error raised, no new connection' );
    is( scalar(@new), 0, 'Not reused: not read again' );

    # The session read must be the one requested
    my $read = sub {
        my ( $raw, %args ) = @_;
        my $r = MockRedis->new( get => $raw, eval => [ [ 'conflict', $raw ] ] );
        $Web::Session::Store::Redis::reused_connections{k} = $r
          if ( $args{reuse} );
        @new = ();
        return (
            bless( { cache => $r }, 'Web::Session::Store::Redis' ),
            {
                data        => { _session_id => 'id1' },
                args        => {%args},
                serialize   => \&Web::Session::Serialize::JSON::serializeLatin1,
                unserialize =>
                  \&Web::Session::Serialize::JSON::unserializeLatin1,
            },
            $r
        );
    };
    my $another = '{"_session_id":"id2","x":"\"_session_id\":\"id1\""}';
    ( $store, $s ) = $read->( $another, reuse => 'k' );
    $store->materialize($s);
    is( $s->{serialized}, $ID1, 'Another session: read again' );
    is( scalar(@new), 1, 'Another session: new connection' );
    is( $Web::Session::Store::Redis::reused_connections{k},
        $new[0], 'Another session: connection replaced' );
    foreach ( [ 'Another session', $another ], [ 'No ID', '{"uid":"dwho"}' ],
        [ 'Not a session', 'OK' ] )
    {
        my ( $msg, $raw ) = @$_;
        ( $store, $s ) = $read->($raw);
        ok( !eval { $store->materialize($s); 1 }, "$msg, not reused: dies" );
        like( $@, qr/^Redis returned another session/, "$msg: error" );
        ok( !defined $s->{serialized}, "$msg: nothing returned" );
    }
    ( $store, $s ) = $read->('{ "uid" : "dwho", "_session_id" : "id1" }');
    ok( eval { $store->materialize($s); 1 }, 'Other JSON layout: accepted' );

    ( $store, $s, $r ) = $read->( $another, reuse => 'k' );
    $s->{ Web::Session::Store::Redis::READ() } = $ID1;
    $s->{serialized} = '{"_session_id":"id1","uid":"dwho"}';
    ok( !eval { $store->update($s); 1 }, 'Update, another session: dies' );
    like( $@, qr/^Redis returned another session/,
        'Update, another session: error' );
    is_deeply( [ map { $_->[0] } @{ $r->{calls} } ],
        ['eval'], 'Update, another session: not merged nor written' );
    ok( !exists $Web::Session::Store::Redis::reused_connections{k},
        'Update, another session: connection forgotten' );

    # The connection of another store is not forgotten
    ( $store, $s, $r ) = $broken->( 'Not connected to any server', reuse => 'k' );
    my $other = MockRedis->new;
    $Web::Session::Store::Redis::reused_connections{k} = $other;
    ok( !eval { $store->update($s); 1 }, 'Another connection reused: dies' );
    is( $Web::Session::Store::Redis::reused_connections{k},
        $other, 'Another connection reused: kept' );

    # A new session is written again at once on a new connection: same data,
    # same id. At untie and when the store is freed
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        foreach my $when ( 'untie', 'store freed' ) {
            @new = ();
            ( $store, $s, $r ) = $broken->(
                'Not connected to any server',
                reuse  => 'k',
                server => 'redis:6379'
            );
            $store->insert($s);
            $s->{serialized} = '{"uid":"dwho"}';
            if ( $when eq 'untie' ) {
                is( $store->update($s), 1, "New session, $when: stored" );
            }
            undef $store;
            is( scalar(@new), 1, "New session, $when: one new connection" );
            is_deeply(
                $new[0]->{calls}->[0],
                [
                    'set', 'id1',
                    $when eq 'untie' ? '{"uid":"dwho"}' : '{}'
                ],
                "New session, $when: written on it"
            );
            is( $Web::Session::Store::Redis::reused_connections{k},
                $new[0], "New session, $when: new connection reused" );
        }
        is_deeply( \@warnings, [], 'New session written again: no warning' );
    }

    # The pending write keeps the connection arguments, not objects (such as
    # the object_store of Lemonldap::NG's wrapper, a cycle)
    {
        my $store = bless { cache => MockRedis->new },
          'Web::Session::Store::Redis';
        my $s = {
            data       => { _session_id => 'id1' },
            serialized => '{}',
            args       => {
                server       => 'redis:6379',
                sentinels    => [ 's1:26379', 's2:26379' ],
                database     => 1,
                Index        => 'uid',
                object_store => $store,
            },
        };
        $store->insert($s);
        my $args = $store->{pending}->{args};
        is_deeply(
            [ @$args{qw(server sentinels database Index)} ],
            [ 'redis:6379', [ 's1:26379', 's2:26379' ], 1, ['uid'] ],
            'Pending write: connection arguments kept'
        );
        ok( !exists $args->{object_store}, 'Pending write: objects left out' );
        $store->_forgetPending;
    }

    # The database selected is forgotten with the connection
    {
        local %Web::Session::Store::Redis::selected =
          ( k => [ 1, 2 ] );
        ( $store, $s, $r ) =
          $broken->( 'Not connected to any server', reuse => 'k' );
        eval { $store->remove($s) };
        ok( !exists $Web::Session::Store::Redis::selected{k},
            'Broken connection: database selected forgotten' );
    }
}

# Connection errors of Redis.pm and Redis::Fast: English messages whatever
# the locale, followed by a system error that may be translated
{
    no warnings 'once';
    my $re = $Web::Session::Store::Redis::CONNECTION_ERROR;
    foreach (
        '[get] Not connected to any server, ',
        'Not connected to any server at Redis.pm line 993.',
        'Could not connect to Redis server at 10.0.0.1:6379: Connexion refusée',
        'Could not write to Redis server: Relais brisé (pipe)',
        '[get] Error while reading from Redis server: Ressource temporairement '
          . 'non disponible, ',
        'Error while reading from Redis server: Connection reset by peer',
        'EOF from server',
        'Redis server closed connection',
        "[eval] READONLY You can't write against a read only replica., ",
      )
    {
        like( $_, $re, "Connection error: $_" );
    }
    foreach (
        '[sadd] WRONGTYPE Operation against a key holding the wrong kind',
        "[eval] NOPERM this user has no permissions to run the 'eval' command",
        "[hexpire] ERR unknown command 'hexpire'",
        '[set] OOM command not allowed when used memory > maxmemory',
        'Object does not exist in data store.',
      )
    {
        unlike( $_, $re, "Not a connection error: $_" );
    }
}

# A reused connection keeps the database it selected
{
    package FakeClient;
    our ( @selects, $new, $broken );
    sub new { $new++; bless {}, shift }
    sub select {
        push @selects, $_[1];
        die "[SELECT] Not connected to any server, \n" if ( $broken );
        1;
    }
}
{
    no warnings 'once';
    local $Web::Session::Store::Redis::redis = 'FakeClient';
    local %Web::Session::Store::Redis::reused_connections;
    my $get = sub { Web::Session::Store::Redis->_getRedis( {@_} ) };
    local ( @FakeClient::selects, $FakeClient::new );
    my $c = $get->( reuse => 'db', database => 2 );
    $get->( reuse => 'db', database => 2 ) for 1 .. 3;
    is_deeply( \@FakeClient::selects, [2], 'Reused: one SELECT' );
    is( $get->( reuse => 'db', database => 3 ), $c, 'Other database: same' );
    is_deeply( \@FakeClient::selects, [ 2, 3 ], 'Other database: SELECT' );
    $get->( reuse => 'db' );
    is( scalar(@FakeClient::selects), 2, 'No database: no SELECT' );
    $get->( database => 2 ) for 1 .. 2;
    is( scalar(@FakeClient::selects), 4, 'Not reused: SELECT each time' );

    {
        local $FakeClient::broken = 1;
        ok( !eval { $get->( reuse => 'db', database => 2 ); 1 },
            'Broken and new connection fails: error raised' );
    }
    $c = Web::Session::Store::Redis::Connection->new( FakeClient->new );
    @FakeClient::selects = ();
    $FakeClient::new     = 0;
    {
        my $n = 0;
        no warnings 'redefine';
        local *FakeClient::select = sub {
            push @FakeClient::selects, $_[1];
            die "[SELECT] Not connected to any server, \n" unless ( $n++ );
            1;
        };
        $Web::Session::Store::Redis::reused_connections{db} = $c;
        my $d = $get->( reuse => 'db', database => 4 );
        isnt( $d, $c, 'Broken at SELECT: replaced' );
        is( $FakeClient::new, 1, 'Broken at SELECT: one new connection' );
        is( $Web::Session::Store::Redis::reused_connections{db},
            $d, 'Broken at SELECT: new one reused' );
    }
}

# A reused connection is refused until the reply is read, closed when in doubt
{
    package FakeReply;
    our ( $open, $code ) = (0);
    sub new { $open++; bless {}, shift }
    sub DESTROY { $open-- }
    sub select { 1 }
    sub get { $code->(@_) }
    sub exec { $code->(@_) }
    sub sadd { 1 }
    sub wait_all_responses { $code ? $code->(@_) : 1 }
}
{
    no warnings 'once';
    local $Web::Session::Store::Redis::redis = 'FakeReply';
    local %Web::Session::Store::Redis::reused_connections;
    local $FakeReply::code;
    my $get = sub { Web::Session::Store::Redis->_getRedis( { reuse => 'r' } ) };
    my $fails = sub {
        my ( $msg, $cmd, $err, $kept ) = @_;
        my $c = $get->();
        $FakeReply::code = sub { die $err };
        ok( !eval { $c->$cmd('a'); 1 }, "$msg: raised" );
        is( $@, $err, "$msg: same error" );
        is( $FakeReply::open, $kept, "$msg: " . ( $kept ? 'kept' : 'closed' ) );
        ( $kept ? \&is : \&isnt )->( $get->(), $c, "$msg: next user" );
    };
    $fails->( 'Server error', 'get', "[get] WRONGTYPE Operation, \n", 1 );
    $fails->( 'Interrupted',  'get', "TIMEOUT\n",                      0 );
    $fails->( 'Unknown error', 'get', "unknown answer type: x\n",      0 );
    $fails->( 'Error of another command', 'get', "[set] ERR x, \n",    0 );
    $fails->( 'Lost connection', 'get', "[get] Not connected to any server\n",
        0 );
    $fails->( 'Error in EXEC', 'exec', "[exec] WRONGTYPE x, \n", 0 );
    $fails->( 'Interrupted wait', 'wait_all_responses', "TIMEOUT\n", 0 );

    # Used during a command (signal handler): refused, the command goes on
    my $c = $get->();
    my ( $err, $other );
    $FakeReply::code = sub {
        eval { $c->get('b') };
        $err   = $@;
        $other = $get->();
        return 'reply of a';
    };
    is( $c->get('a'), 'reply of a', 'Used during a command: right reply' );
    like( $err, qr/^Not connected.*reply pending/,
        'Used during a command: refused' );
    isnt( $other, $c, 'Tie during a command: other connection' );

    # Queued commands
    $c = $get->();
    undef $FakeReply::code;
    $c->sadd( 'x', 1, sub { } ) for 1 .. 2;
    ok( !$c->idle, 'Queued: replies expected' );
    $c->wait_all_responses;
    is( $get->(), $c, 'Queued, replies read: reused' );
    $c->sadd( 'x', 1, sub { } );
    isnt( $get->(), $c, 'Queued, replies not read: not reused' );
    my $called = 0;
    $FakeReply::code = sub { $called++ };
    ok( !eval { $c->get('a'); 1 }, 'Queued, then waiting command: refused' );
    is( $called, 0, 'Queued, then waiting command: not sent' );
    ok( !eval { $c->wait_all_responses; 1 }, 'Closed: stays closed' );
}

# HEXPIRE support is checked once per server
{

    package FakeHexpire;
    our ( $err, $calls ) = ( undef, 0 );
    sub new { bless {}, shift }
    sub hexpire { $calls++; die $err if ($err); return [-2] }
}
{
    my $check = \&Web::Session::Store::Redis::_checkHexpire;
    no warnings 'once';
    local %Web::Session::Store::Redis::hexpire;
    my $r = FakeHexpire->new;
    local $FakeHexpire::err =
      "[hexpire] ERR unknown command 'HEXPIRE', with args beginning with: ...";
    ok( !eval { $check->( $r, { server => 'a' } ); 1 },
        'Redis without HEXPIRE: tie fails' );
    like( $@, qr/^utimeOffset needs Redis >= 7\.4 or Valkey >= 9: \[hexpire\]/,
        'Redis without HEXPIRE: explicit error' );
    $FakeHexpire::err = 'WRONGTYPE Operation against a key';
    ok( eval { $check->( $r, { server => 'b' } ); 1 }, 'WRONGTYPE: supported' );
    $FakeHexpire::calls = 0;
    ok( !eval { $check->( $r, { server => 'a' } ); 1 },
        'Redis without HEXPIRE: remembered' );
    is( $FakeHexpire::calls, 0, 'Redis without HEXPIRE: not probed again' );
    like( $@, qr/^utimeOffset needs Redis >= 7\.4/,
        'Redis without HEXPIRE: same error' );

    $FakeHexpire::err =
      "[hexpire] NOPERM User app has no permissions to run the 'hexpire' command";
    $FakeHexpire::calls = 0;
    ok( eval { $check->( $r, { server => 'n' } ) foreach ( 1 .. 3 ); 1 },
        'NOPERM left to the commands' );
    is( $FakeHexpire::calls, 1, 'NOPERM: probed once' );

    $FakeHexpire::err =
      "[hexpire] READONLY You can't write against a read only replica.";
    $FakeHexpire::calls = 0;
    local $fakeTime = CORE::time;
    ok( eval { $check->( $r, { server => 'r' } ) foreach ( 1 .. 3 ); 1 },
        'READONLY left to the commands' );
    is( $FakeHexpire::calls, 1, 'READONLY: probed once' );
    $fakeTime += $Web::Session::Store::Redis::READONLY_RETRY - 1;
    $check->( $r, { server => 'r' } );
    is( $FakeHexpire::calls, 1, 'READONLY: not probed again before the delay' );
    $fakeTime += 1;
    $FakeHexpire::err = undef;
    $check->( $r, { server => 'r' } );
    is( $FakeHexpire::calls, 2, 'READONLY: probed again after the delay' );
    $fakeTime += 3600;
    $check->( $r, { server => 'r' } );
    is( $FakeHexpire::calls, 2, 'promoted replica: support remembered' );

    $FakeHexpire::err = '[hexpire] Error while reading from Redis server';
    $FakeHexpire::calls = 0;
    $check->( $r, { server => 't' } ) foreach ( 1, 2 );
    is( $FakeHexpire::calls, 2, 'other errors: probed again' );
    $FakeHexpire::err = undef;
    $FakeHexpire::calls = 0;
    $check->( $r, { sentinels => [ 'c', 'd' ] } ) foreach ( 1, 2 );
    is( $FakeHexpire::calls, 1, 'checked once per server' );
    $check->( $r, { sentinels => [ 'c', 'e' ] } );
    is( $FakeHexpire::calls, 2, 'other server checked' );
}

foreach my $bad ( 'abc', '-1', '1.5', '1' x 11, "\x{663}" ) {
    ( my $name = $bad ) =~ s/([^\x00-\x7f])/sprintf( '\\x{%x}', ord $1 )/ge;
    ok(
        !eval {
            Web::Session::Store::Redis->new(
                { args => { utimeOffset => $bad } } );
            1;
        },
        "utimeOffset '$name' rejected"
    );
    like( $@, qr/utimeOffset/, "utimeOffset '$name': error message" );
}

# Version check and merge: the session was read by Web::Session::Redis
use Web::Session::Serialize::JSON;
no warnings 'once';

sub ser {
    my $s = { data => shift };
    Web::Session::Serialize::JSON::serializeLatin1($s);
}

sub unser {
    my $s = { serialized => shift };
    Web::Session::Serialize::JSON::unserializeLatin1($s);
    $s->{data};
}

my $merge = \&Web::Session::Store::Redis::_merge;
my $orig  = { _session_id => 'id1', a => 1, b => 2, c => 3, l => [ 1, 2 ] };
is_deeply(
    $merge->(
        $orig,
        { %$orig, a => 10, d => 4 },
        { %$orig, b => 20, e => 5 }, 'id1'
    ),
    { %$orig, a => 10, b => 20, d => 4, e => 5 },
    'merge: changes of different keys are kept'
);
{
    my %new = %$orig;
    delete $new{c};
    is_deeply(
        $merge->( $orig, { %$orig, a => 10 }, \%new, 'id1' ),
        { _session_id => 'id1', a => 10, b => 2, l => [ 1, 2 ] },
        'merge: key deleted by the caller'
    );
    my %cur = %$orig;
    delete $cur{c};
    is_deeply( $merge->( $orig, \%cur, { %$orig, a => 10 }, 'id1' ),
        { %cur, a => 10 }, 'merge: key deleted concurrently stays deleted' );
    is_deeply( $merge->( $orig, \%cur, { %$orig, c => 30 }, 'id1' ),
        { %cur, c => 30 }, 'merge: key deleted concurrently, set by caller' );
}
is_deeply(
    $merge->( $orig, { %$orig, a => 10 }, { %$orig, a => 11 }, 'id1' ),
    { %$orig, a => 11 },
    'merge: same key, the caller wins'
);
is_deeply(
    $merge->(
        $orig,
        { %$orig, l => [ 1, 2, 3 ] },
        { %$orig, l => [ 1, 2 ] }, 'id1'
    ),
    { %$orig, l => [ 1, 2, 3 ] },
    'merge: references compared by value'
);
is_deeply(
    $merge->( $orig, { %$orig, l => [1] }, { %$orig, l => [ 1, 2, 4 ] },
        'id1' ),
    { %$orig, l => [ 1, 2, 4 ] },
    'merge: reference changed by the caller'
);
is_deeply(
    $merge->( $orig, { %$orig, a => 10 }, { %$orig, a => '1' }, 'id1' ),
    { %$orig, a => 10 },
    'merge: a number read as a string is unchanged'
);
is_deeply(
    $merge->(
        $orig,
        { %$orig, _session_id => 'other' },
        { %$orig, _session_id => 'x' }, 'id1'
    ),
    $orig,
    'merge: _session_id kept'
);
is_deeply(
    $merge->( $orig, { %$orig, u => undef }, { %$orig, u => undef }, 'id1' ),
    { %$orig, u => undef },
    'merge: undef values'
);

my $read = ser( { _session_id => 'id1', uid => 'rtyler', a => 1 } );

# %res: replies of the mock; $data: the caller's changes to the version read
sub runCas {
    my ( $index, $extra, $data, %res ) = @_;
    my $store = bless { cache => MockRedis->new(%res) },
      'Web::Session::Store::Redis';
    my $session = {
        data        => { %{ unser($read) }, %$data },
        args        => { Index => $index, %{ $extra || {} } },
        serialize   => \&Web::Session::Serialize::JSON::serializeLatin1,
        unserialize => \&Web::Session::Serialize::JSON::unserializeLatin1,
        $READ       => $read,
    };
    $session->{serialize}->($session);
    my ( @warnings, $stderr, $err, $ret );
    {
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        local $Web::Session::Store::Redis::lua_warned;
        local $Web::Session::Store::Redis::unchecked_warned;
        open my $fh, '>', \$stderr;
        local *STDERR = $fh;
        eval { $ret = $store->update($session) };
        $err = $@;
    }
    return ( $store->{cache}->{calls}, $session, \@warnings, $stderr, $err,
        $ret );
}

my $noLua = sub { die "NOPERM this user has no permissions\n" };
my ( $session, $stderr, $err );

# Arguments of an EVAL of the CAS script
sub evalArgs {
    my ( undef, undef, $n, @rest ) = @{ $_[0] };
    my @keys = splice( @rest, 0, $n );
    my %a;
    @a{qw(expected new ttl nrem)} = @rest;
    return { keys => \@keys, %a };
}

( $calls, $session, $warn ) =
  runCas( 'uid', undef, { uid => 'dwho' }, eval => sub { [ 'written', 1 ] } );
is_deeply( [ map { $_->[0] } @$calls ],
    ['eval'], 'CAS: one EVAL, index replaced by the script' );
is_deeply(
    evalArgs( $calls->[0] ),
    {
        keys     => [ 'id1', 'uid_rtyler', 'uid_dwho' ],
        expected => $read,
        new      => $session->{serialized},
        ttl      => '',
        nrem     => 1,
    },
    'CAS: version read, new version, index of the version read replaced'
);
is( $session->{$READ}, $session->{serialized}, 'CAS: version written kept' );
is_deeply( $warn, [], 'CAS: no warning' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval => sub { [ 'written', 1, 'WRONGTYPE Operation against a key' ] }
);
is( $err, "[sadd] WRONGTYPE Operation against a key\n",
    'CAS: error of SADD in the script raised' );
is( $session->{$READ}, $session->{serialized},
    'CAS: error of SADD, session written' );

( $calls, $session ) =
  runCas( 'uid', undef, { uid => 'dwho' }, eval => sub { ['written'] } );
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval srem sadd)],
    'CAS: index not replaced by the script, replaced after'
);

( $calls, $session ) =
  runCas( '', { TTL => 10 }, { a => 2 }, eval => sub { ['written'] } );
is_deeply( [ map { $_->[0] } @$calls ], ['eval'], 'CAS without index' );
is( evalArgs( $calls->[0] )->{ttl}, 10, 'CAS: TTL sent' );

my $cur = ser( { _session_id => 'id1', uid => 'rtyler', a => 1, x => 'y' } );
( $calls, $session, $warn ) = runCas(
    'uid', undef,
    { a => 2 },
    eval => [ sub { [ 'conflict', $cur ] }, sub { ['written'] } ]
);
is_deeply( [ map { $_->[0] } @$calls ],
    [qw(eval eval sadd)], 'Conflict: written again' );
is_deeply(
    $session->{data},
    { _session_id => 'id1', uid => 'rtyler', a => 2, x => 'y' },
    'Conflict: merged'
);
is( evalArgs( $calls->[1] )->{expected}, $cur,
    'Conflict: current version expected' );
is( evalArgs( $calls->[1] )->{new}, ser( $session->{data} ),
    'Conflict: merge sent' );
is_deeply(
    [ evalArgs( $calls->[0] )->{keys}, evalArgs( $calls->[1] )->{keys} ],
    [ [ 'id1', 'uid_rtyler' ], [ 'id1', 'uid_rtyler' ] ],
    'Conflict: index entries of the version replaced each time'
);

# The same with the script replacing the index entries: nothing else is
# sent. Each try replaces the entries of the version it would replace (both
# have uid rtyler here) by those of the merge (uid dwho)
{
    ( $calls, $session, $warn ) = runCas(
        'uid', undef,
        { uid => 'dwho', a => 2 },
        eval => [ sub { [ 'conflict', $cur ] }, sub { [ 'written', 1 ] } ]
    );
    is_deeply( [ map { $_->[0] } @$calls ],
        [qw(eval eval)], 'Conflict, Lua index: no other command' );
    is( $session->{data}->{uid}, 'dwho', 'Conflict, Lua index: merged' );
    is_deeply(
        [ map { [ @{ evalArgs($_) }{qw(keys nrem)} ] } @$calls ],
        [
            [ [ 'id1', 'uid_rtyler', 'uid_dwho' ], 1 ],
            [ [ 'id1', 'uid_rtyler', 'uid_dwho' ], 1 ],
        ],
        'Conflict, Lua index: entries of the version replaced each time'
    );
    is( $session->{$STATUS}, 'merged', 'Conflict, Lua index: status' );
}
is_deeply( $warn, [], 'Conflict: no warning' );

my $derr;
( $calls, $session, $warn, undef, $derr ) =
  runCas( 'uid', undef, { uid => 'dwho' }, eval => sub { ['deleted'] } );
is_deeply( [ map { $_->[0] } @$calls ], ['eval'], 'Deleted: no write' );
is_deeply( $warn, [], 'Deleted: no warning' );
like( $derr, qr/'id1' was deleted or expired/, 'Deleted: update() dies' );

( $calls, $session, $warn ) = runCas(
    'uid', undef,
    { a => 2 },
    eval => sub { [ 'conflict', ser( { _session_id => 'id1', n => rand } ) ] },
    set  => 'OK'
);
is( scalar( grep { $_->[0] eq 'eval' } @$calls ),
    $Web::Session::Store::Redis::MAX_TRIES,
    'Always changed: tries bounded' );
is_deeply(
    $calls->[-1],
    [ 'set', 'id1', $session->{serialized}, 'XX' ],
    'Always changed: last merge overwritten'
);
is_deeply( [ sort keys %{ $session->{data} } ],
    [qw(_session_id a n)], 'Always changed: merged' );
is( scalar(@$warn), 1, 'Always changed: one warning' );

# Without Lua: WATCH, GET, MULTI, SET XX, EXEC
( $calls, $session, $warn, $stderr ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval => $noLua,
    get  => $read,
    exec => [ undef, ['OK'] ],
);
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch get multi set exec eval watch get multi set exec srem sadd)],
    'Without Lua: EXEC aborted once, then written'
);
is_deeply(
    $calls->[4],
    [ 'set', 'id1', $session->{serialized}, 'XX' ],
    'Without Lua: SET XX'
);
like( $stderr, qr/^Redis EVAL failed.*NOPERM/, 'Without Lua: reported' );
is_deeply( $warn, [], 'Without Lua: no warning' );

( $calls, $session, $warn ) = runCas(
    '', { TTL => 10 },
    { a => 2 },
    eval => $noLua,
    get  => [ $cur, $cur ],
    exec => [ ['OK'] ],
);
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch get unwatch eval watch get multi set exec)],
    'Without Lua: conflict, merged and written'
);
is_deeply(
    $calls->[8],
    [ 'set', 'id1', $session->{serialized}, 'EX', 10, 'XX' ],
    'Without Lua: TTL'
);
is( $session->{data}->{x}, 'y', 'Without Lua: merged' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval => $noLua,
    get  => undef,
);
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch get unwatch)],
    'Without Lua: deleted session not written'
);
like( $err, qr/was deleted or expired/, 'Without Lua: deleted, dies' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval => $noLua,
    get  => $read,
    exec => [ [undef] ],
);
is_deeply( [ map { $_->[0] } @$calls ],
    [qw(eval watch get multi set exec)], 'Without Lua: SET XX nil' );
like( $err, qr/was deleted or expired/, 'Without Lua: SET XX nil, dies' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval => $noLua,
    get  => sub { die "connection lost\n" },
);
is( $err, "connection lost\n", 'Without Lua: Redis error raised' );
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch get discard unwatch)],
    'Without Lua: transaction cleaned up on error'
);

# Status of the update, and version stored in serialized
foreach my $case (
    [ 'written', eval => sub { ['written'] } ],
    [ 'merged', eval => [ sub { [ 'conflict', $cur ] }, sub { ['written'] } ] ],
    [ 'deleted', eval => sub { ['deleted'] } ],
    [
        'overwritten',
        eval =>
          sub { [ 'conflict', ser( { _session_id => 'id1', n => rand } ) ] },
        set => 'OK'
    ],
  )
{
    my ( $status, %res ) = @$case;
    my ( $c, $s, $w, $e, $er, $ret ) =
      runCas( 'uid', undef, { a => 2 }, %res );
    is( $s->{$STATUS}, $status, "Status $status" );
    if ( $status eq 'deleted' ) {
        like( $er, qr/was deleted or expired/, "Status $status: died" );
    }
    else {
        is( $ret, 1, "Status $status: returned" );
    }
    next if ( $status eq 'deleted' );
    my ($write) = grep { $_->[0] =~ /^(?:eval|set)\z/ } reverse @$c;
    is( ( $write->[0] eq 'eval' ? evalArgs($write)->{new} : $write->[2] ),
        $s->{serialized}, "Status $status: version stored in serialized" );
}

# Neither EVAL nor WATCH/MULTI: SET XX, without merge
my $noperm = sub {
    die "[$_[0]] NOPERM User app has no permissions to run this command\n";
};
( $calls, $session, $warn, $stderr, $err, $ret ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval  => $noLua,
    watch => sub { $noperm->('watch') },
    set   => 'OK',
);
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch discard unwatch set srem sadd)],
    'WATCH refused: overwritten, index updated'
);
is_deeply(
    $calls->[4],
    [ 'set', 'id1', $session->{serialized}, 'XX' ],
    'WATCH refused: SET XX'
);
is( $err, '', 'WATCH refused: no error' );
is( $ret, 1, 'WATCH refused: stored' );
is( $session->{$STATUS}, 'overwritten', 'WATCH refused: status' );
is( scalar(@$warn), 1, 'WATCH refused: one warning' );
like( $warn->[0], qr/refused WATCH\/MULTI.*NOPERM/, 'WATCH refused: message' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    '', undef,
    { uid => 'dwho' },
    eval  => $noLua,
    get   => $read,
    multi => sub { $noperm->('multi') },
    set   => 'OK',
);
is_deeply(
    [ map { $_->[0] } @$calls ],
    [qw(eval watch get multi discard unwatch set)],
    'MULTI refused: overwritten'
);
is( $session->{$STATUS}, 'overwritten', 'MULTI refused: status' );

( $calls, $session, $warn, $stderr, $err, $ret ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval  => $noLua,
    watch => sub { die "[watch] ERR unknown command 'watch'\n" },
    set   => undef,
);
like( $err, qr/was deleted or expired/,
    'WATCH unknown, session deleted: dies' );
is_deeply( [ grep { $_->[0] =~ /^s(?:add|rem)\z/ } @$calls ],
    [], 'WATCH unknown, session deleted: index untouched' );

( $calls, $session, $warn, $stderr, $err ) = runCas(
    'uid', undef,
    { uid => 'dwho' },
    eval  => $noLua,
    watch => sub { die "[watch] Error while reading from Redis server\n" },
);
like( $err, qr/Error while reading/, 'WATCH, connection error: raised' );
is( scalar( grep { $_->[0] eq 'set' } @$calls ),
    0, 'WATCH, connection error: not written' );

{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    local $Web::Session::Store::Redis::unchecked_warned;
    open my $fh, '>', \my $buf;
    local *STDERR = $fh;
    foreach ( 1, 2 ) {
        my $store = bless {
            cache => MockRedis->new(
                eval  => $noLua,
                watch => sub { $noperm->('watch') },
                set   => 'OK'
            )
          },
          'Web::Session::Store::Redis';
        my $s = {
            data        => unser($read),
            args        => { Index => '' },
            serialize   => \&Web::Session::Serialize::JSON::serializeLatin1,
            unserialize => \&Web::Session::Serialize::JSON::unserializeLatin1,
            $READ       => $read,
        };
        $s->{serialize}->($s);
        $store->update($s);
    }
    is( scalar(@warnings), 1, 'WATCH refused: warned once per process' );
}

# Lemonldap::NG's local cache: it sets serialized and Apache::Session calls
# unserialize, without materialize
{
    require Web::Session::Redis;
    my $cached = ser( { _session_id => 'id1', uid => 'dwho', a => 1 } );
    my $newer = ser( { _session_id => 'id1', uid => 'dwho', a => 1, b => 2 } );
    my $store = bless {
        cache => MockRedis->new(
            eval => [ sub { [ 'conflict', $newer ] }, sub { ['written'] } ]
        )
      },
      'Web::Session::Store::Redis';
    my $s = {
        serialized  => $cached,
        args        => { Index => '' },
        serialize   => \&Web::Session::Serialize::JSON::serializeLatin1,
        unserialize => \&Web::Session::Redis::_unserializeRead,
    };
    $s->{unserialize}->($s);
    is( $s->{$READ}, $cached, 'Cache: version read kept by unserialize' );
    $s->{data}->{c} = 3;
    $s->{serialize}->($s);
    ok( $store->update($s), 'Cache: stored' );
    my @evals = grep { $_->[0] eq 'eval' } @{ $store->{cache}->{calls} };
    is( $evals[0]->[4], $cached, 'Cache: version cached checked' );
    is( $evals[1]->[4], $newer,  'Cache: then the version stored' );
    is_deeply(
        unser( $s->{serialized} ),
        { _session_id => 'id1', uid => 'dwho', a => 1, b => 2, c => 3 },
        'Cache: merged'
    );
    is( $s->{$STATUS}, 'merged', 'Cache: status' );
}

# insert() keeps the version written for a second save in the same tie
{
    my $store = bless { cache => MockRedis->new( set => 'OK' ) },
      'Web::Session::Store::Redis';
    my $s = { data => { _session_id => 'id1' }, serialized => '{}', args => {} };
    created( $store, $s);
    is( $s->{$READ}, '{}', 'insert: version written kept' );
}

# utimeOffset with Index: WATCH and GET of the session, then the transaction.
# $gets: replies of GET (list or code ref), @exec: replies of EXEC ('nil':
# aborted by WATCH, undef: default)
my $readU = ser( { %{ unser($read) }, _utime => $now } );

my $trips;    # round trips of the last runHash()

sub runHash {
    my ( $data, $gets, @exec ) = @_;
    my $store = bless { cache => MockTx->new }, 'Web::Session::Store::Redis';
    my $session = {
        data        => { %{ unser($readU) }, %$data },
        args        => { Index => 'uid', utimeOffset => 60 },
        serialize   => \&Web::Session::Serialize::JSON::serializeLatin1,
        unserialize => \&Web::Session::Serialize::JSON::unserializeLatin1,
        $READ       => $readU,
    };
    $session->{serialize}->($session);
    my ( @warnings, $err, $ret );
    {
        no warnings 'redefine';
        local *MockTx::get = sub {
            shift->mockGet( sub { ref($gets) eq 'CODE' ? $gets->() : shift @$gets },
                @_ );
        };
        local @MockTx::execReplies = grep { defined } @exec;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        eval { $ret = $store->update($session) };
        $err = $@;
    }
    $trips = $store->{cache}->{trips};
    return ( $store->{cache}->{calls}, $session, \@warnings, $err, $ret );
}

sub names { [ map { join ' ', grep { defined } @$_[ 0, 1 ] } @{ $_[0] } ] }

( $calls, $session, $warn ) = runHash( { uid => 'dwho' }, [$readU] );
is_deeply(
    names($calls),
    [
        'watch id1',              'get',
        'multi',                  'set id1',
        'srem uid_rtyler',        'hdel hidx:uid_rtyler',
        'srem uid_dwho',          'hset hidx:uid_dwho',
        'hexpire hidx:uid_dwho', 'exec'
    ],
    'Index hashes: version checked, then one transaction'
);
is( $calls->[3]->[-1], 'XX', 'Index hashes: SET XX' );
near( $calls->[3]->[-2], 60, 'Index hashes: expiration' );
is( $session->{$READ}, $session->{serialized},
    'Index hashes: version written kept' );
is_deeply( $warn, [], 'Index hashes: no warning' );
is( $session->{$STATUS}, 'written', 'Index hashes: status' );
is( $trips, 2, 'Index hashes: WATCH and GET, then the transaction' );

my $curU =
  ser( { %{ unser($readU) }, uid => 'other', x => 'y', _utime => $now + 100 } );
( $calls, $session, $warn ) = runHash( { a => 2 }, [ $curU, $curU ] );
is_deeply(
    names($calls),
    [
        'watch id1',            'get',
        'unwatch',              'watch id1',
        'get',                  'multi',
        'set id1',              'srem uid_other',
        'hset hidx:uid_other', 'hexpire hidx:uid_other',
        'exec'
    ],
    'Index hashes, conflict: merged and written, index of the version replaced'
);
is_deeply(
    $session->{data},
    { %{ unser($curU) }, a => 2 },
    'Index hashes, conflict: merged'
);
is( $calls->[6]->[2], $session->{serialized}, 'Index hashes: merge written' );
near( $calls->[6]->[-2], 160, 'Index hashes, conflict: _utime of the merge' );
near( $calls->[9]->[2], 160,
    'Index hashes, conflict: index entry expires with the merge' );
is_deeply( $warn, [], 'Index hashes, conflict: no warning' );
is( $session->{$STATUS}, 'merged', 'Index hashes, conflict: status' );

( $calls, $session, $warn ) =
  runHash( { uid => 'dwho' }, [ $readU, $readU ], 'nil' );
is_deeply(
    [ map { $_->[0] } @$calls ],
    [
        qw(watch get multi set srem hdel srem hset hexpire exec),
        qw(watch get multi set srem hdel srem hset hexpire exec)
    ],
    'Index hashes, EXEC aborted: read and written again'
);
is( $session->{$READ}, $session->{serialized},
    'Index hashes, EXEC aborted: version written kept' );
is_deeply( $warn, [], 'Index hashes, EXEC aborted: no warning' );

( $calls, $session, $warn ) =
  runHash( { uid => 'dwho' }, [ $readU, $curU, $curU ], 'nil' );
is_deeply(
    [ map { $_->[0] } @$calls[ 10 .. $#$calls ] ],
    [
        qw(watch get unwatch watch get multi set),
        qw(srem hdel srem hset hexpire exec)
    ],
    'Index hashes, EXEC aborted by an update: merged'
);
is( $session->{data}->{x}, 'y', 'Index hashes, EXEC aborted: merge written' );

( $calls, $session, $warn, $err, $ret ) =
  runHash( { uid => 'dwho' }, [undef] );
like( $err, qr/'id1' was deleted or expired/,
    'Index hashes, deleted: update() dies' );
is( $session->{$STATUS}, 'deleted', 'Index hashes, deleted: status' );
is_deeply( names($calls), [ 'watch id1', 'get', 'unwatch' ],
    'Index hashes, deleted: no write, no index command' );
is_deeply( $warn, [], 'Index hashes, deleted: no warning' );

( $calls, $session, $warn ) = runHash(
    { a => 2 },
    sub { ser( { %{ unser($readU) }, n => rand } ) }
);
is( scalar( grep { $_->[0] eq 'watch' } @$calls ),
    $Web::Session::Store::Redis::MAX_TRIES,
    'Index hashes, always changed: tries bounded' );
is_deeply(
    [ map { $_->[0] } @$calls[ -7 .. -1 ] ],
    [qw(unwatch multi set srem hset hexpire exec)],
    'Index hashes, always changed: last merge written without WATCH'
);
is( $calls->[-5]->[2], $session->{serialized},
    'Index hashes, always changed: last merge written' );
is( scalar(@$warn), 1, 'Index hashes, always changed: one warning' );
is( $session->{$STATUS}, 'overwritten',
    'Index hashes, always changed: status' );
like( $warn->[0], qr/updated concurrently too often/,
    'Index hashes, always changed: message' );

( $calls, $session, $warn ) =
  runHash( { uid => 'dwho' }, [ ($readU) x 10 ],
    ('nil') x $Web::Session::Store::Redis::MAX_TRIES );
is( scalar( grep { $_->[0] eq 'exec' } @$calls ),
    $Web::Session::Store::Redis::MAX_TRIES + 1,
    'Index hashes, EXEC always aborted: bounded, then overwritten' );
is( $session->{$READ}, $session->{serialized},
    'Index hashes, EXEC always aborted: written' );

( $calls, $session, $warn, $err ) =
  runHash( { uid => 'dwho' }, sub { die "connection lost\n" } );
is( $err, "connection lost\n", 'Index hashes: Redis error raised' );
is_deeply( [ map { $_->[0] } @$calls ], [qw(watch get unwatch)],
    'Index hashes: WATCH cleared on error' );

{
    local $MockTx::queueErr{hset} = 'OOM command not allowed';
    ( $calls, $session, $warn, $err ) = runHash( { uid => 'dwho' }, [$readU] );
    like( $err, qr/^\[hset\] OOM/, 'Index hashes: queue error raised' );
}

# Index hashes, WATCH refused: transaction without WATCH nor merge
{
    no warnings 'redefine';
    local $Web::Session::Store::Redis::unchecked_warned;
    local $MockTx::queueErr{watch} =
      "NOPERM User app has no permissions to run 'watch'";
    ( $calls, $session, $warn, $err, $ret ) =
      runHash( { uid => 'dwho' }, [$curU] );
    is_deeply(
        names($calls),
        [
            'watch id1',             'get',
            'multi',                 'set id1',
            'srem uid_other',        'hdel hidx:uid_other',
            'srem uid_dwho',         'hset hidx:uid_dwho',
            'hexpire hidx:uid_dwho', 'exec'
        ],
        'Index hashes, WATCH refused: index of the version read from Redis'
    );
    is( $err, '', 'Index hashes, WATCH refused: no error' );
    is( $ret, 1,  'Index hashes, WATCH refused: stored' );
    ok( !exists $session->{data}->{x},
        'Index hashes, WATCH refused: no merge' );
    is( $session->{$STATUS}, 'overwritten',
        'Index hashes, WATCH refused: status' );
    is( scalar(@$warn), 1, 'Index hashes, WATCH refused: one warning' );

    local $MockTx::queueErr{multi} =
      "NOPERM User app has no permissions to run 'multi'";
    ( $calls, $session, $warn, $err ) = runHash( { uid => 'dwho' }, [$curU] );
    like( $err, qr/^\[multi\] NOPERM/, 'Index hashes, MULTI refused: error' );
}

# Without the version read: overwritten, index of the version replaced
{
    my $store = bless { cache => MockTx->new }, 'Web::Session::Store::Redis';
    no warnings 'redefine';
    local *MockTx::get = sub { shift->mockGet( $curU, @_ ) };
    my $s = {
        data        => { %{ unser($readU) }, uid => 'dwho' },
        serialized  => '{}',
        args        => { Index => 'uid', utimeOffset => 60 },
        unserialize => \&Web::Session::Serialize::JSON::unserializeLatin1,
    };
    $store->update($s);
    is_deeply(
        [ @{ names( $store->{cache}->{calls} ) }[ 0 .. 5 ] ],
        [ 'watch id1', 'get', 'multi', 'set id1', 'srem uid_other',
            'hdel hidx:uid_other' ],
        'Index hashes, version unknown: no check, index replaced'
    );

    $store = bless { cache => MockTx->new }, 'Web::Session::Store::Redis';
    $s     = {
        data       => { _session_id => 'id1', uid => 'a', _utime => $now },
        serialized => '{}',
        args       => { Index => 'uid', utimeOffset => 60 },
    };
    created( $store, $s);
    is( $s->{$READ}, '{}', 'Index hashes, insert: version written kept' );
    is( scalar( grep { $_ eq 'XX' } @{ $store->{cache}->{calls}->[1] } ),
        0, 'Index hashes, insert: not SET XX' );
}

done_testing();

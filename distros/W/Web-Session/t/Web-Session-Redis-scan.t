use strict;
use warnings;
use Test::More;

# Full scans read the sessions by batches (SCAN COUNT, then MGET) and the
# purge deletes them by pipelines, with a fake Redis client

my $class = 'Web::Session::Redis';
plan skip_all => 'Redis module is needed' unless eval "require $class";

{

    package FakeScan;
    our ( @log, %data, %err, $croak );
    sub new { bless { cbs => [] }, shift }

    # Two SCAN pages over the keys, sorted
    sub scan {
        my ( $self, $cursor, @opts ) = @_;
        push @log, "scan $cursor @opts";
        my @keys = sort keys %data;
        my $half = int( @keys / 2 );
        return $cursor
          ? ( 0, [ @keys[ $half .. $#keys ] ] )
          : ( 1, [ @keys[ 0 .. $half - 1 ] ] );
    }

    sub mget {
        my ( $self, @keys ) = @_;
        push @log, 'mget ' . scalar(@keys);
        return map { ref( $data{$_} ) ? undef : $data{$_} } @keys;
    }

    sub _queue {
        my ( $self, $cmd, $key, $member, $cb ) = @_;
        push @log, "$cmd $key" . ( defined $member ? " $member" : '' );
        die "Not connected to any server\n"
          if ( $croak and ( $cmd eq $croak or "$cmd $key" eq $croak ) );
        my $e = $err{"$cmd $key"};
        push @{ $self->{cbs} }, sub { $e ? $cb->( undef, $e ) : $cb->(1) };
    }
    sub srem { $_[0]->_queue( 'srem', @_[ 1, 2, 3 ] ) }
    sub hdel { $_[0]->_queue( 'hdel', @_[ 1, 2, 3 ] ) }
    sub del  { $_[0]->_queue( 'del', $_[1], undef, $_[2] ) }

    sub wait_all_responses {
        push @log, 'wait' if ( @{ $_[0]->{cbs} } );
        $_->() foreach @{ $_[0]->{cbs} };
        $_[0]->{cbs} = [];
    }
    sub type { push @log, "type $_[1]"; 'string' }
    sub get  { push @log, "get $_[1]"; $data{ $_[1] } }
}

my $fake = FakeScan->new;
no warnings 'redefine';
local *Web::Session::Redis::_getRedis = sub { $fake };
use warnings 'redefine';

my ( $a, $b, $c, $d ) = map { $_ x 64 } qw(a b c d);
my $old  = time - 100000;
my $args = { Index => 'uid' };

sub reset_data {
    $fake->{cbs}    = [];
    @FakeScan::log  = ();
    %FakeScan::err  = ();
    $FakeScan::croak = undef;
    %FakeScan::data = (
        $a => qq'{"_session_id":"$a","uid":"ua","_utime":$old}',
        $b => qq'{"_session_id":"$b","uid":"ub","_utime":' . time . '}',
        $c => qq'{"_session_id":"$c","uid":"uc","_utime":$old,'
          . '"_session_kind":"Persistent"}',
        $d          => qq'{"_session_id":"$d","uid":"ud","_utime":$old}',
        'uid_ua'    => ['set'],
        'other:key' => 'not a session',
    );
}

# Full scan
reset_data();
my $all = $class->get_key_from_all_sessions($args);
is_deeply( [ sort keys %$all ], [ $a, $b, $c, $d ],
    'Full scan: sessions only' );
is( $all->{$a}->{uid}, 'ua', 'Full scan: data' );
is_deeply(
    \@FakeScan::log,
    [ 'scan 0 COUNT 1000', 'mget 3', 'scan 1 COUNT 1000', 'mget 1' ],
    'Full scan: SCAN COUNT and one MGET per batch, no TYPE nor GET per key'
);

# Purge: index entries, then sessions, two round trips per batch; the
# persistent session and the recent one are kept
my $rule = { or => { _utime => time - 7200 }, not => { _session_kind => 'Persistent' } };
reset_data();
my @r = $class->deleteIfLowerThan( $args, $rule );
is_deeply( \@r, [ 1, 2 ], 'Purge: 2 sessions deleted' );
is_deeply(
    \@FakeScan::log,
    [
        'scan 0 COUNT 1000', 'mget 3', "srem uid_ua $a", 'wait', "del $a",
        'wait', 'scan 1 COUNT 1000', 'mget 1', "srem uid_ud $d", 'wait',
        "del $d", 'wait'
    ],
    'Purge: index entries and sessions pipelined'
);

# An index entry that can't be removed: its session is kept
reset_data();
$FakeScan::err{"srem uid_ua"} = 'WRONGTYPE Operation against a key';
{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    @r = $class->deleteIfLowerThan( $args, $rule );
    is_deeply( \@r, [ 1, 1 ], 'Index entry not removed: session kept' );
    ok( !grep( { $_ eq "del $a" } @FakeScan::log ),
        'Index entry not removed: no DEL' );
    like( join( '', @warnings ), qr/Skipping deletion of session '$a'/,
        'Index entry not removed: warning' );
}

# A read-only replica (after a failover) refuses all writes, the index
# entries first: the purge stops, false status, sessions deleted before
# counted
reset_data();
$FakeScan::err{$_} = "READONLY You can't write against a read only replica."
  foreach ( "srem uid_ud", "del $d" );
{
    my $stderr = '';
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    local *STDERR;
    open STDERR, '>', \$stderr;
    @r = $class->deleteIfLowerThan( $args, $rule );
    is_deeply( \@r, [ 0, 1 ], 'Read-only replica: false status, 1 deleted before' );
    like( $stderr, qr/READONLY/, 'Read-only replica: error printed' );
    ok( !grep( { $_ eq "del $d" } @FakeScan::log ), 'Read-only replica: no DEL' );
    is_deeply( \@warnings, [], 'Read-only replica: not an index cleanup failure' );
}

# Only the DEL refused (ACL)
reset_data();
$FakeScan::err{"del $d"} = "NOPERM this user has no permissions to run the 'del' command";
{
    my $stderr = '';
    local *STDERR;
    open STDERR, '>', \$stderr;
    @r = $class->deleteIfLowerThan( $args, $rule );
    is_deeply( \@r, [ 0, 1 ], 'DEL refused: false status, 1 deleted before' );
    like( $stderr, qr/NOPERM/, 'DEL refused: error printed' );
}

# Connection lost after some DEL were sent: their answers are counted
reset_data();
$FakeScan::data{$b} = qq'{"_session_id":"$b","uid":"ub","_utime":$old}';
$FakeScan::croak = "del $b";
{
    my $stderr = '';
    local *STDERR;
    open STDERR, '>', \$stderr;
    @r = $class->deleteIfLowerThan( $args, $rule );
    is_deeply( \@r, [ 0, 1 ], 'Connection lost midway: DEL sent before counted' );
    like( $stderr, qr/Not connected/, 'Connection lost midway: error printed' );
    is_deeply( $fake->{cbs}, [], 'Connection lost midway: answers read' );
}

# An empty value is not a session
reset_data();
$FakeScan::data{'e' x 64} = '';
{
    my $stderr = '';
    local *STDERR;
    open STDERR, '>', \$stderr;
    $all = $class->get_key_from_all_sessions($args);
    is_deeply( [ sort keys %$all ], [ $a, $b, $c, $d ], 'Empty value skipped' );
    is( $stderr, '', 'Empty value skipped silently' );
}

# Connection lost while sending
reset_data();
$FakeScan::croak = 'srem';
{
    my $stderr = '';
    local *STDERR;
    open STDERR, '>', \$stderr;
    @r = $class->deleteIfLowerThan( $args, $rule );
    is_deeply( \@r, [ 0, 0 ], 'Connection lost: false status' );
    like( $stderr, qr/Not connected/, 'Connection lost: error printed' );
    my $r = $class->deleteIfLowerThan( $args, $rule );
    is( $r, 0, 'Connection lost: 0 in scalar context' );
}

done_testing();

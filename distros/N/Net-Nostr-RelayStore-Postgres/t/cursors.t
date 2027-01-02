use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema connect_db store_for event);
use Net::Nostr::Filter;
test_schema();
my $store = store_for();
my $dbh = $store->dbh;
my $writer = store_for();
my $value = "hello\0\x{1f600}:' " . join('', map { sprintf('%08x', int rand 1e9) } 1..1200);
my $note = event(100, kind => 30023, tags => [['d',$value],['topic_id',$value],['topic_id',$value]]);
$store->store($note);
is($store->find_addressable($note->pubkey, 30023, $value)->id, $note->id, 'large NUL and Unicode identifier');
is($store->find_addressable($note->pubkey, 30023, 'hello'), undef, 'not truncated');
my $tag = Net::Nostr::Filter->new('#topic_id' => [$value]);
is_deeply($store->query([$tag])->[0]->to_hash, $note->to_hash, 'exact signed long tag');
is($store->count([Net::Nostr::Filter->new('#topic_id'=>['hello'])]), 0, 'NUL suffix matters');
is($store->get_by_id($note->id . "\0suffix"), undef, 'invalid ID cannot match by prefix');
is($store->delete_by_id($note->id . "\0suffix"), undef, 'invalid ID cannot delete by prefix');
my @ids;
$store->with_transaction(sub {
    for (1..160) {
        my $event = Net::Nostr::Event->new(pubkey=>$note->pubkey, kind=>1,
            created_at=>11, content=>"row $_", tags=>[['t','all']]);
        $store->store($event);
        push @ids, $event->id;
    }
});
@ids = sort @ids;
my $filter = Net::Nostr::Filter->new(kinds => [1]);
sub portals { scalar $dbh->selectrow_array(q{SELECT count(*) FROM pg_cursors WHERE name LIKE 'nostr_%'}) }
my $decoded = 0;
{
    no warnings 'redefine';
    my $new = Net::Nostr::Event->can('new');
    local *Net::Nostr::Event::new = sub { $decoded++; $new->(@_) };
    my $a = $store->history_cursor($filter);
    my $b = $store->query_cursor($tag);
    is(portals(), 2, 'two independent server cursors');
    is($decoded, 0, 'no hydration at open');
    my @seen = ($a->()->id);
    is($decoded, 1, 'one event hydrated');
    undef $b;
    is(portals(), 1, 'dropping one callback releases its cursor');
    eval { $store->clear };
    like($@, qr/read|cursor/, 'no standalone writes while streaming on this handle');
    $writer->clear;
    is($store->event_count, 0, 'point reads see new commits');
    my $pings = 0;
    my $ping = DBD::Pg::db->can('pg_ping');
    local *DBD::Pg::db::pg_ping = sub { $pings++; $ping->(@_) };
    while (my $row = $a->()) { push @seen, $row->id }
    cmp_ok($pings, '<', 16, 'connection checks per batch, not per event');
    is_deeply(\@seen, \@ids, 'stable snapshot and tie order across fetches');
    is($dbh->pg_ping, 1, 'read transaction released on exhaustion');
    is(scalar $a->(), undef, 'stable exhaustion');
}
$store->store($note);
my $escaped;
eval {
    $store->with_transaction(sub {
        $escaped = $store->history_cursor($tag);
        die "abort\n";
    });
};
eval { $escaped->() };
like($@, qr/transaction|invalid/, 'cursor cannot escape write transaction');
my $limited = Net::Nostr::Filter->new(limit=>1);
my $next = $store->history_cursor($limited);
$limited->limit(0);
is($next->()->id, $note->id, 'captures filter at open');
is($dbh->pg_ping, 1, 'release on limit');
$dbh->do(q{UPDATE nostr_events SET body = '{}'});
my $broken = $store->query_cursor($tag);
eval { $broken->() };
like($@, qr/stored event/, 'corruption throws');
is($dbh->pg_ping, 1, 'read failure releases transaction');
is(scalar $broken->(), undef, 'failed cursor remains closed');
done_testing;

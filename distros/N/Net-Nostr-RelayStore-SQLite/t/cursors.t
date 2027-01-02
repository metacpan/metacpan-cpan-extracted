use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(connect_db store_for event);
use Net::Nostr::Filter;
use Net::Nostr::RelayStore;
use Net::Nostr::Relay;

my $dbh = connect_db(':memory:', sqlite_unicode => 1);
my $sql = store_for($dbh);
my $memory = Net::Nostr::RelayStore->new;
my $odd = "a\0:\x{1f600}' OR 1=1 --";
my $note = event(50, kind => 30023, tags => [['d',$odd], ['topic_id',$odd], ['topic_id',$odd]]);
my @rows = ($note, event(60, kind => 78), event(80, tags => [['expiration','81']]),
    map { event($_, kind => $_ % 3, tags => [['topic_id', "$_"], ['t', ''.($_ % 4)]]) } 1..24);
$sql->with_transaction(sub { $sql->store($_) for @rows });
$memory->store($_) for @rows;
is($sql->find_addressable($note->pubkey, 30023, $odd)->id, $note->id, 'exact Unicode coordinate');
my $tag = Net::Nostr::Filter->new('#topic_id' => [$odd]);
is_deeply($sql->query([$tag])->[0]->to_hash, $note->to_hash, 'embedded NUL, quotes, astral tag');
is_deeply($sql->query([Net::Nostr::Filter->new('#topic_id' => ['a'])]), [], 'no truncation at NUL');

sub ids { return [map { $_->id } @{$_[0]}] }
my @filters = (
    $tag, Net::Nostr::Filter->new, Net::Nostr::Filter->new(limit => 0),
    Net::Nostr::Filter->new(kinds => [1, 2], since => 6, until => 20, limit => 3),
    Net::Nostr::Filter->new(authors => [$note->pubkey], kinds => [0], limit => 2),
    Net::Nostr::Filter->new('#t' => ['0','1'], search => 'ROW 1', limit => 2),
    Net::Nostr::Filter->new('#topic_id' => [map { "$_" } 0..1500], limit => 1),
    Net::Nostr::Filter->new(ids => [map { $_->id } @rows[0..3]]),
);
for my $i (0..$#filters) {
    my $pair = [$filters[$i], $filters[($i + 3) % @filters]];
    is_deeply(ids($sql->query($pair)), ids($memory->query($pair)), "query parity $i");
    is($sql->count($pair), $memory->count($pair), "unlimited count parity $i");
}
is_deeply(ids($sql->all_events), ids($memory->all_events), 'history in order');
my $relay = Net::Nostr::Relay->new(store => $sql);
my @sent;
$relay->each_visible(filters => [Net::Nostr::Filter->new(limit => 1)], emit => sub { push @sent, $_[0] });
is_deeply(ids(\@sent), [$note->id], 'relay excludes expired and unauthorized before limit');

my $all = Net::Nostr::Filter->new;
my $decoded = 0;
{
    no warnings 'redefine';
    my $new = Net::Nostr::Event->can('new');
    local *Net::Nostr::Event::new = sub { $decoded++; $new->(@_) };
    my $next = $sql->history_cursor($all);
    is($decoded, 0, 'no event hydration at open');
    is($next->()->created_at, 80, 'first row includes expired');
    is($decoded, 1, 'only first event decoded');
    is($dbh->{ActiveKids}, 0, 'no statement pins authorization reads between rows');
    undef $next;
    is($dbh->{ActiveKids}, 0, 'dropping callback releases statement');
    $sql->query([$tag]);
    is($decoded, 2, 'indexed predicate excludes irrelevant bodies');
}
my $limited = Net::Nostr::Filter->new(limit => 1);
my $next = $sql->history_cursor($limited);
$limited->limit(0);
is($next->()->created_at, 80, 'captures filter');
is($dbh->{ActiveKids}, 0, 'releases statement at limit');
is(scalar $next->(), undef, 'stable exhaustion');
eval { $sql->delete_matching($note->pubkey, [], ["30023:@{[$note->pubkey]}:$odd"], 'invalid') };
like($@, qr/cutoff/, 'invalid cutoff rejected before deletion');
ok($sql->get_by_id($note->id), 'malformed cutoff cannot delete all versions');
my $changed = $sql->history_cursor($all);
$changed->();
$sql->delete_by_id($note->id);
eval { $changed->() };
like($@, qr/changed|invalidated/, 'same-connection mutation invalidates scan');
undef $changed;
is($dbh->selectrow_array('SELECT count(*) FROM nostr_tags WHERE event_id = ?', undef, $note->id),
    0, 'no orphan tags, even without foreign_keys enabled');
my $leaked;
eval {
    $sql->with_transaction(sub {
        $sql->clear;
        $leaked = $sql->history_cursor($all);
        die "cancel\n";
    });
};
eval { $leaked->() };
like($@, qr/changed|invalidated/, 'scans cannot escape a rollback');
$dbh->do(q{UPDATE nostr_events SET body = '{}' WHERE created_at = 60});
my $corrupt = $sql->query_cursor(Net::Nostr::Filter->new(since => 60, until => 60));
eval { $corrupt->() };
like($@, qr/stored event/, 'corruption is not exhaustion');

my $retry = eval { $corrupt->() };
is($@, '', 'a failed scan does not restart at the same corrupt row');
is($retry, undef, 'failed cursor stays closed');

done_testing;

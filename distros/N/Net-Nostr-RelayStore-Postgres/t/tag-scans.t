use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema store_for event);
use Net::Nostr::Filter;
test_schema();
my $store = store_for();
my $db = $store->dbh;
my @rows = (
    event(5, tags => [['t', 'x'], ['expiration', '1']]),
    event(4, tags => [['t', 'x'], ['t', 'y']]),
    event(4, tags => [['t', 'x']]),
    event(3, tags => [['t', 'y']]),
    event(2, kind => 7),
);
$store->store($_) for @rows;
my @tie = sort { $a->id cmp $b->id } @rows[1,2];
my $tag = Net::Nostr::Filter->new('#t' => ['x'], limit => 1);
my $author = Net::Nostr::Filter->new(authors => [$rows[0]->pubkey], limit => 2);
my $both = Net::Nostr::Filter->new('#t' => [qw(x y x)], since => 3, until => 4);
my $kind = Net::Nostr::Filter->new(kinds => [7]);

subtest 'tag keys supply ordered candidates' => sub {
    my ($sql, @bind) = $store->_scan_sql($tag->_copy_args);
    like($sql, qr/ORDER BY t\.created_at DESC, t\.event_id/i, 'walk the ordered tag index');
    unlike($sql, qr/EXISTS/i, 'no tag probe for each event');
    unlike($sql, qr/FROM\s*\(SELECT.*?ORDER BY.*?\)\s+AS k/is,
        'single tag lookup does not plan an independently sorted subquery');
    is_deeply([map { $_->id } @{$store->query([$tag])}], [$tie[0]->id],
        'expiry before limit and lexical tie order');
    my $next = $store->history_cursor($tag);
    is($next->()->id, $rows[0]->id, 'retained scan includes expired event');
    is_deeply([map { $_->id } @{$store->query([$both])}],
        [map { $_->id } @tie, $rows[3]], 'inclusive range and one result across matching values');
    my $search = Net::Nostr::Filter->new('#t' => ['y'], search => 'row 3');
    is($store->query([$search])->[0]->id, $rows[3]->id, 'residual search still checked');
};

subtest 'budget distinct lookups, preserving bounds and filter semantics' => sub {
    my @single = $store->_scan_sql($tag->_copy_args);
    is_deeply([$store->_scan_sql(map { $tag->_copy_args } 1..33)], \@single,
        'identical filters share one lookup before budgeting');
    for my $n (2, 32, 33, 100) {
        my $many = Net::Nostr::Filter->new('#t' => [('x') x $n]);
        is_deeply([$store->_scan_sql($many->_copy_args)], \@single,
            "$n occurrences of the same value use one index lookup");
    }
    my $second = Net::Nostr::Filter->new('#t' => ['x'], search => 'row 4', limit => 2);
    is_deeply([$store->_scan_sql($tag->_copy_args, $second->_copy_args)], \@single,
        'identical lookup across streams with different residual checks');
    is_deeply([map { $_->id } @{$store->query([$tag, $second])}],
        [map { $_->id } @tie], 'each stream retains its own limit');
    my $later = Net::Nostr::Filter->new('#t' => ['y'], since => 4);
    my $earlier = Net::Nostr::Filter->new('#t' => ['y'], until => 3);
    is_deeply([map { $_->id } @{$store->query([$later, $earlier])}],
        [map { $_->id } @rows[1,3]], 'distinct time windows for the same token survive');
    my @distinct = ('x', map { "topic$_" } 1..31);
    my ($at_cap, @args) = $store->_scan_sql({'#t' => [@distinct, @distinct]});
    is(scalar @args, 32, 'duplicates do not consume the lookup budget');
    like($at_cap, qr/UNION ALL/, '32 distinct keys use the merged plan');
};

subtest 'combine ordered keys before reading event bodies' => sub {
    my @filters = ($author, $tag, $both, $kind);
    my ($sql) = $store->_scan_sql(map { $_->_copy_args } @filters);
    like($sql, qr/UNION ALL/i, 'separate index scans in one statement');
    my $decoded = 0;
    my $decode = $store->can('_decode');
    no warnings 'redefine';
    local *Net::Nostr::RelayStore::Postgres::_decode = sub { $decoded++; $decode->(@_) };
    is_deeply([map { $_->id } @{$store->query(\@filters)}],
        [map { $_->id } @tie, @rows[3,4]], 'ordered union and independent limits');
    is($decoded, 5, 'decode each candidate once, including expired row');
    is($store->count(\@filters), 4, 'ignore limits, exclude expired, deduplicate');
    my $many = Net::Nostr::Filter->new('#t' => ['x', map { "topic$_" } 1..33]);
    my ($fallback) = $store->_scan_sql($many->_copy_args);
    unlike($fallback, qr/UNION ALL/i, 'bound the number of index scans');
    is($store->count([$many]), 2, 'fallback checks all values');
};

subtest 'counts need neither ordered rows nor all matching filters' => sub {
    my ($statement, $calls) = ('', 0);
    my $matches = Net::Nostr::Filter->can('matches');
    no warnings 'redefine';
    local *Net::Nostr::Filter::matches = sub { $calls++; $matches->(@_) };
    $db->{Callbacks} = { do => sub {
        $statement = $_[1] if $_[1] =~ /^DECLARE/;
        return;
    }};
    my $n = $store->count([$author, $tag]);
    $db->{Callbacks} = {};
    is($n, 4, 'first filter already covers all unexpired candidates');
    is($calls, 4, 'stop at the first exact match for each candidate');
    like($statement, qr/^DECLARE/, 'one server cursor for count');
    unlike($statement, qr/ORDER BY/i, 'no ordering requirement for counts');
    is($store->count([$tag, $kind]), 3, 'keep looking if the first filter misses');
    is($store->count([]), 0, 'no filters match nothing');
    is($db->pg_ping, 1, 'counts release the connection');
};

subtest 'single snapshot during replacement of a tagged event' => sub {
    my $other = store_for();
    my $new = event(6, kind => 7);
    my $open = $store->can('_open_cursor');
    my $opened = 0;
    no warnings 'redefine';
    local *Net::Nostr::RelayStore::Postgres::_open_cursor = sub {
        my $cursor = $open->(@_);
        unless ($opened++) {
            $other->with_transaction(sub {
                $other->delete_by_id($rows[3]->id);
                $other->store($new);
            });
        }
        return $cursor;
    };
    is_deeply([map { $_->id } @{$store->query([$both, $kind])}],
        [map { $_->id } @tie, @rows[3,4]], 'original tag and kind snapshots agree');
    is($opened, 1, 'one portal');
    ok($store->get_by_id($new->id), 'next read sees commit');
};
subtest 'count keeps exact tag checks and stored event validation' => sub {
    my $fake = Net::Nostr::Filter->new('#t' => ['absent']);
    my $token = Net::Nostr::RelayStore::Postgres::_token('t', 'absent');
    $db->do('INSERT INTO nostr_tags (event_id, token, created_at) VALUES (?, ?, ?)',
        undef, $rows[1]->id, $token, $rows[1]->created_at);
    is($store->count([$fake]), 0, 'a token alone cannot establish a match');
    $db->do(q{UPDATE nostr_events SET body = '{}' WHERE id = ?}, undef, $rows[1]->id);
    eval { $store->count([$tag]) };
    like($@, qr/invalid stored event/, 'corrupt candidate still throws');
    is($db->pg_ping, 1, 'release on decode failure');
};
done_testing;

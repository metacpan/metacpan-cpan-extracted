use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(store_for);
use Net::Nostr::Filter;

my $store = store_for();
my $dbh = $store->dbh;
my $pk = 'a' x 64;
my $last;
$store->with_transaction(sub {
    for my $i (1..1024) {
        $last = Net::Nostr::Event->new(
            pubkey => $pk, kind => 1, created_at => $i,
            content => "record $i", tags => [['topic_id', "$i"]],
        );
        $store->store($last);
    }
});
is($store->event_count, 1024, 'no default eviction');
is($store->count([Net::Nostr::Filter->new(limit => 1)]), 1024, 'exact unlimited count');
is_deeply($store->get_by_id($last->id)->to_hash, $last->to_hash, 'local unsigned event round trip');

for my $case (
    [{}, qr/nostr_time/],
    [{authors => [$pk]}, qr/nostr_author/],
    [{kinds => [1]}, qr/nostr_kind/],
    [{ids => [$last->id]}, qr/SEARCH .*id=\?/i],
    [{'#topic_id' => ['1024']}, qr/SEARCH .*name=\?.*value=\?/i],
) {
    my ($args, $index) = @$case;
    my ($sql, @bind) = Net::Nostr::RelayStore::SQLite::_scan_sql($args);
    my $plan = join "\n", map { $_->[3] } @{$dbh->selectall_arrayref("EXPLAIN QUERY PLAN $sql", undef, @bind)};
    like($plan, $index, 'ordered scan or indexed lookup');
    unlike($plan, qr/TEMP B-TREE/i, 'no temporary sort');
    my $next = $store->query_cursor(Net::Nostr::Filter->new($args));
    is($next->()->id, $last->id, 'newest result first');
}

subtest 'parameter budget preserves an ordered scan' => sub {
    for my $n (948, 949, 950, 1200) {
        my @authors = ($pk, map { sprintf('%064x', $_) } 1..$n-1);
        for my $bounds ({}, {since => 1, until => 1024}) {
            my $args = {authors => \@authors, kinds => [1], limit => 1, %$bounds};
            my ($sql, @bind) = Net::Nostr::RelayStore::SQLite::_scan_sql($args);
            my $plan = join "\n", map { $_->[3] }
                @{$dbh->selectall_arrayref("EXPLAIN QUERY PLAN $sql", undef, @bind)};
            unlike($plan, qr/TEMP B-TREE/i, "no unbounded sort for $n authors");
            cmp_ok(scalar @bind, '<=', 999, 'portable parameter count');
            my $next = $store->query_cursor(Net::Nostr::Filter->new($args));
            is($next->()->id, $last->id, 'large filter still selects newest');
        }
    }
    my $mixed = {
        ids => [$last->id, map { sprintf('%064x', $_) } 1..599],
        authors => [$pk, map { sprintf('%064x', $_) } 1..499],
        kinds => [1..500],
    };
    for my $after (undef, [1024, $last->id]) {
        my ($sql, @bind) = Net::Nostr::RelayStore::SQLite::_scan_sql($mixed, $after);
        ok($sql =~ /e\.id IN/, 'bounded ID scan retains its ID predicate');
        cmp_ok(scalar @bind, '<=', 999, 'portable parameter count with several large lists');
    }
    my $next = $store->query_cursor(Net::Nostr::Filter->new($mixed));
    is($next->()->id, $last->id, 'mixed filter selects the requested event');
    is(scalar $next->(), undef, 'mixed filter excludes other events');
    my @absent = map { sprintf('%064x', $_) } 1..949;
    my $filter = Net::Nostr::Filter->new(authors => \@absent, kinds => [1], limit => 1);
    is(scalar $store->query_cursor($filter)->(), undef, 'omitted SQL predicate still enforced');
};

subtest 'many ties across page boundaries' => sub {
    my @expected;
    $store->with_transaction(sub {
        for my $i (1..180) {
            my $row = Net::Nostr::Event->new(
                pubkey => $pk, kind => 2, created_at => 1025,
                content => "tie $i", tags => [['t','rows']],
            );
            $store->store($row);
            push @expected, $row->id;
        }
    });
    for my $args ({kinds => [2]}, {'#t' => ['rows']}, {authors => [$pk], since => 1025}) {
        my $next = $store->query_cursor(Net::Nostr::Filter->new($args));
        my @got;
        while (my $row = $next->()) { push @got, $row->id }
        is_deeply(\@got, [sort @expected], 'ties in ID order without duplicates or gaps');
    }
};
done_testing;

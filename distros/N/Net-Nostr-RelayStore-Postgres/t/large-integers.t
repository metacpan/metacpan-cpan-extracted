use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema store_for event);
test_schema();
use Net::Nostr::Relay;

my $sql = store_for();
my $memory = Net::Nostr::RelayStore->new;
my @events = map { event($_) } (20, 10);
for my $store ($sql, $memory) { $store->store($_) for @events }
for my $field (qw(since until limit)) {
    my $value = '9' x 21;
    my $f = Net::Nostr::Filter->new($field => $value);
    my $expected = $memory->query([$f]);
    my @times = map { $_->created_at } @$expected;
    subtest "$field beyond native integer range" => sub {
        my $query = eval { $sql->query([$f]) };
        is($@, '', 'query accepts decimal value');
        is_deeply([map { $_->created_at } @{$query || []}], \@times, 'query parity');
        my $count = eval { $sql->count([$f]) };
        is($@, '', 'count accepts decimal value');
        is($count, $memory->count([$f]), 'count parity');
        for my $store ($memory, $sql) {
            my @got;
            eval {
                my $next = $store->history_cursor($f);
                while (my $e = $next->()) { push @got, $e->created_at }
            };
            is($@, '', 'history accepts decimal value');
            is_deeply(\@got, \@times, 'history parity');
            my $relay = Net::Nostr::Relay->new(store => $store);
            my @sent;
            eval {
                $relay->each_visible(filters => [$f], emit => sub { push @sent, $_[0]->created_at });
            };
            is($@, '', 'relay can remove the limit without losing other bounds');
            is_deeply(\@sent, \@times, 'visibility parity');
        }
        is($f->$field, $value, 'caller filter unchanged');
    };
}

done_testing;

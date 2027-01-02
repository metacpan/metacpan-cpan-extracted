use strictures 2;
use File::Temp qw(tempdir);
use Test::More;
use lib 't/lib';
use TestFixtures qw(connect_db store_for event);
use Net::Nostr::Relay;
use Net::Nostr::RelayGroups;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/groups.db";
my $writer = store_for(connect_db($path));
plan skip_all => 'WAL unavailable'
    unless $writer->dbh->selectrow_array('PRAGMA journal_mode = WAL') eq 'wal';
my $reader = store_for(connect_db($path));
my $admin = Net::Nostr::Key->new;
my $groups = Net::Nostr::RelayGroups->new(key => $admin);
my $relay = Net::Nostr::Relay->new(store => $reader, groups => $groups);
my $filter = Net::Nostr::Filter->new(kinds => [1]);
my @notes = map { event($_, tags => [['h', 'x']]) } reverse 2..7;

sub privacy {
    my ($store, $when, $flag) = @_;
    my $meta = Net::Nostr::Event->new(
        pubkey => $admin->pubkey_hex, kind => 39000, created_at => $when,
        content => '', tags => [['d', 'x'], [$flag]],
    );
    $admin->sign_event($meta);
    $store->store($meta);
}

sub visible {
    my @seen;
    $relay->each_visible(filters => [$filter], emit => sub { push @seen, $_[0]->id });
    return \@seen;
}

privacy($writer, 1, 'public');
$writer->store($_) for @notes;
is_deeply(visible(), [map { $_->id } @notes], 'anonymous reader starts with access');

subtest 'revocation takes effect during delivery' => sub {
    my @sent;
    my $count = $relay->each_visible(
        filters => [$filter, Net::Nostr::Filter->new('#h' => ['x'])],
        emit => sub {
            push @sent, $_[0]->id;
            privacy($writer, 10, 'private') if @sent == 1;
        },
    );
    is_deeply(\@sent, [$notes[0]->id], 'no delivery after another connection revokes access');
    is($count, 1, 'only the first delivery is counted');
};

subtest 'an open history scan cannot hide a revocation from a new request' => sub {
    privacy($writer, 11, 'public');
    my $history = $reader->history_cursor($filter);
    is($history->()->id, $notes[0]->id, 'start retained scan');
    privacy($writer, 12, 'private');
    is_deeply(visible(), [], 'fresh query sees committed private metadata');
    is($history->()->id, $notes[1]->id, 'retained history is still available locally');
    undef $history;
    is_deeply(visible(), [], 'same policy after cursor release');
};

subtest 'a caller-owned statement cannot authorize using old group metadata' => sub {
    privacy($writer, 13, 'public');
    my $sth = $reader->dbh->prepare('SELECT id FROM nostr_events');
    $sth->execute;
    $sth->fetchrow_arrayref;
    privacy($writer, 14, 'private');
    my @sent;
    eval { $relay->each_visible(filters => [$filter], emit => sub { push @sent, $_[0] }) };
    like($@, qr/active statement|snapshot/, 'reject an externally pinned snapshot');
    is_deeply(\@sent, [], 'fail closed');
    $sth->finish;
    is_deeply(visible(), [], 'can read again once the statement is closed');
};

subtest 'publication still reads its own writes' => sub {
    eval {
        $reader->with_transaction(sub {
            privacy($reader, 15, 'public');
            is(scalar @{visible()}, 6, 'uncommitted metadata visible in the same transaction');
            die "abort\n";
        });
    };
    is($@, "abort\n", 'abort publication');
    is_deeply(visible(), [], 'rollback restores private policy');
};

done_testing;

use strictures 2;
use Test::More;
use JSON ();
use lib 't/lib';
use TestFixtures qw(store_for event);
use Net::Nostr::Relay;

{
    package Local::Peer;
    sub send { push @{$_[0]}, JSON::decode_json($_[1]) }

    package Local::Relay;
    use parent 'Net::Nostr::Relay';
    sub broadcast {
        my ($self, $event) = @_;
        die 'broadcast inside write transaction' unless $self->store->dbh->sqlite_get_autocommit;
        push @{$self->{delivered}}, $event->id;
    }
}

my $store = store_for();
my $relay = Local::Relay->new(store => $store);
my $peer = bless [], 'Local::Peer';
$relay->_connections({ c => $peer });
my ($old, $new) = map { event($_, kind => 30023, tags => [['d', 'post']]) } (10,20);
$relay->_handle_event('c', $old);
is_deeply($relay->{delivered}, [$old->id], 'first publication committed before delivery');

my $db = $store->dbh;
$db->do('PRAGMA foreign_keys = ON');
$db->do('CREATE TABLE app (id INTEGER PRIMARY KEY)');
$db->do('CREATE TABLE pending (id INTEGER REFERENCES app DEFERRABLE INITIALLY DEFERRED)');
$db->do(q{CREATE TRIGGER conflict AFTER INSERT ON nostr_events
          BEGIN INSERT INTO pending VALUES (1); END});
{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $relay->_handle_event('c', $new);
    like(join('', @warnings), qr/foreign key/i, 'commit failure logged locally');
}
is_deeply($peer->[-1], ['OK', $new->id, JSON::false, 'error: event storage failed'],
    'publisher receives generic storage error');
is_deeply($relay->{delivered}, [$old->id], 'failed replacement never broadcast');
is($store->find_addressable($old->pubkey, 30023, 'post')->id, $old->id, 'incumbent and indexes restored');
$db->do('DROP TRIGGER conflict');
$relay->_handle_event('c', $new);
is_deeply($relay->{delivered}, [$old->id, $new->id], 'relay can publish after recovery');
is($store->get_by_id($old->id), undef, 'relay chooses to remove the old version');
is($store->event_count, 1, 'only the replacement remains');

$db->do(q{CREATE TRIGGER suppress BEFORE DELETE ON nostr_events BEGIN SELECT RAISE(IGNORE); END});
my $replacement = event(30, kind => 30023, tags => [['d', 'post']]);
{
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $relay->_handle_event('c', $replacement);
    like(join('', @warnings), qr/delet/i, 'suppressed replacement delete logged');
}
is_deeply($peer->[-1], ['OK', $replacement->id, JSON::false, 'error: event storage failed'],
    'suppressed delete rejects replacement');
is_deeply($relay->{delivered}, [$old->id, $new->id], 'no failed replacement broadcast');
is($store->event_count, 1, 'replacement did not leave two versions');
done_testing;

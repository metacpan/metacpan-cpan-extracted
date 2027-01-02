use strictures 2;
use Test::More;
use JSON ();
use Scalar::Util ();
use lib 't/lib';
use TestFixtures qw(make_key_from_hex signed_event free_port relay_peer);
use Net::Nostr::Relay;
use Net::Nostr::Filter;
use Net::Nostr::Message;
use Net::Nostr::Negentropy;

{
    package Local::Connection;
    sub send { push @{$_[0]}, JSON::decode_json($_[1]) }

    package Local::FailingLegacyStore;
    sub query { die 'legacy query failed' }

    package Local::CursorStore;
    sub query_cursor {
        my ($self, $filter) = @_;
        die 'private database detail' if $self->{fail} eq 'open';
        my $i = 0;
        my $next = sub {
            die 'private database detail' if $self->{fail} eq "read $i";
            return if $i >= @{$self->{rows}};
            return $self->{rows}[$i++];
        };
        $self->{cursor} = $next;
        Scalar::Util::weaken($self->{cursor});
        return $next;
    }
}

my $event = signed_event(make_key_from_hex('1' x 64), kind => 1);
my $filter = Net::Nostr::Filter->new(kinds => [1], limit => 2);
my $ne = Net::Nostr::Negentropy->new;
$ne->seal;
my $open = Net::Nostr::Message->new(type => 'NEG-OPEN', subscription_id => 's',
    filter => $filter, neg_msg => $ne->initiate);

for my $type (qw(REQ COUNT NEG-OPEN)) {
    for my $case ('empty', 'open', 'read 0', 'read 1') {
        subtest "$type: $case" => sub {
            my $store = bless {fail => $case, rows => $case eq 'empty' ? [] : [$event]}, 'Local::CursorStore';
            my $relay = Net::Nostr::Relay->new(store => $store);
            my $conn = bless [], 'Local::Connection';
            $relay->_connections({c => $conn});
            $relay->_subscriptions({});
            $relay->_neg_sessions({c => {s => $ne}});
            # COUNT and NEG-OPEN must leave a same-named REQ alone.
            $relay->_handle_req('c', 's', Net::Nostr::Filter->new(limit => 0));
            @$conn = ();
            my @warnings;
            local $SIG{__WARN__} = sub { push @warnings, @_ };
            my $ok = eval {
                if ($type eq 'REQ') { $relay->_handle_req('c', 's', $filter) }
                elsif ($type eq 'COUNT') { $relay->_handle_count('c', 's', $filter) }
                else { $relay->_handle_neg_open('c', $open) }
                1;
            };
            ok($ok, 'no exception escapes the handler') or diag $@;
            ok(!defined $store->{cursor}, 'cursor released');
            if ($case eq 'empty') {
                my %success = (REQ => 'EOSE', COUNT => 'COUNT', 'NEG-OPEN' => 'NEG-MSG');
                is_deeply([map { $_->[0] } @$conn], [$success{$type}], 'bare return at EOF');
                is($conn->[0][2]{count}, 0, 'empty count') if $type eq 'COUNT';
                is_deeply(\@warnings, [], 'no warnings on exhaustion');
                return;
            }
            my $error = $type eq 'NEG-OPEN' ? 'NEG-ERR' : 'CLOSED';
            my @expected = ($error);
            unshift @expected, 'EVENT' if $type eq 'REQ' && $case eq 'read 1';
            is_deeply([map { $_->[0] } @$conn], \@expected, 'terminal error, no success response');
            if (@$conn) {
                is($conn->[-1][1], 's', 'correct subscription');
                like($conn->[-1][2], qr/^error: /, 'protocol error prefix');
                unlike($conn->[-1][2], qr/private database/, 'backend details stay local');
            }
            like(join('', @warnings), qr/private database detail/, 'diagnostic logged locally');
            is(!!$relay->subscriptions->{c}{s}, $type ne 'REQ', 'only failed REQ is removed');
            ok(!exists $relay->_sub_by_kind->{1}{"c\0s"}, 'no failed kind subscription');
            is(!!$relay->_sub_no_kind->{"c\0s"}, $type ne 'REQ', 'old index follows subscription');
            is(!!$relay->_neg_sessions->{c}{s}, $type ne 'NEG-OPEN', 'only failed NEG-OPEN clears session');
        };
    }
}

subtest 'legacy store errors also close the subscription' => sub {
    my $relay = Net::Nostr::Relay->new(store => bless({}, 'Local::FailingLegacyStore'));
    my $conn = bless [], 'Local::Connection';
    $relay->_connections({c => $conn});
    $relay->_subscriptions({});
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $relay->_handle_req('c', 's', $filter);
    is_deeply([map { $_->[0] } @$conn], ['CLOSED'], 'no EOSE after failure');
    ok(!$relay->subscriptions->{c}{s}, 'subscription removed');
    like(join('', @warnings), qr/legacy query failed/, 'local diagnostic');
};

subtest 'partial REQ failure permits a new subscription on the same socket' => sub {
    my $port = free_port();
    my $url = "ws://127.0.0.1:$port";
    my $store = bless {fail => 'read 1', rows => [$event]}, 'Local::CursorStore';
    my $relay = Net::Nostr::Relay->new(store => $store, relay_url => $url, max_subscriptions => 1);
    $relay->start('127.0.0.1', $port);
    my $peer = relay_peer($url);
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $closed = $peer->request(['REQ', 'first', {kinds => [1]}], 'CLOSED', 'first');
    like($closed->[2], qr/^error: /, 'read error closes the partial subscription');
    is($peer->wait_for('EVENT', 'first')->[2]{id}, $event->id, 'first row was already sent');
    $store->{fail} = '';
    $peer->request(['REQ', 'second', {kinds => [1]}], 'EOSE', 'second');
    is($peer->wait_for('EVENT', 'second')->[2]{id}, $event->id, 'subscription slot is reusable');
    is_deeply($peer->{messages}, [], 'no stray EOSE or error');
    like(join('', @warnings), qr/private database detail/, 'diagnostic reached local warning handler');
    $peer->close;
    $relay->stop;
};

done_testing;

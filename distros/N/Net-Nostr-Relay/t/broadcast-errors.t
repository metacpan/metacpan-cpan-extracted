use strictures 2;
use Test::More;
use JSON ();
use lib 't/lib';
use TestFixtures qw(make_key_from_hex signed_event);
use Net::Nostr::Relay;

{
    package Local::Relay;
    use parent 'Net::Nostr::Relay';
    sub _can_read {
        my ($self, $id, $event) = @_;
        push @{$self->{checked}}, $id;
        die "private access error\n" if $self->{fail_access} && @{$self->{checked}} == 1;
        return $self->SUPER::_can_read($id, $event);
    }

    package Local::Peer;
    sub send {
        my ($self, $wire) = @_;
        if (my $attempts = $self->{attempts}) {
            die "private send error\n" if ++$$attempts == 1;
        }
        push @{$self->{messages}}, JSON::decode_json($wire);
    }
}

my $note = signed_event(make_key_from_hex('1' x 64), kind => 1);
for my $failure (qw(access send)) {
    subtest "first subscriber $failure failure does not interrupt other subscriptions" => sub {
        my $relay = Local::Relay->new;
        my $publisher = bless {messages => []}, 'Local::Peer';
        $relay->_connections({pub => $publisher});
        $relay->_subscriptions({});
        my $attempts = 0;
        for my $id (1..3) {
            my $peer = bless {messages => []}, 'Local::Peer';
            $relay->_connections->{$id} = $peer;
            $relay->_handle_req($id, 'live', Net::Nostr::Filter->new);
            $peer->{messages} = [];
            $peer->{attempts} = \$attempts if $failure eq 'send';
        }
        $relay->{fail_access} = $failure eq 'access';
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $relay->_handle_event('pub', $note);
        is_deeply($publisher->{messages}, [['OK', $note->id, JSON::true, '']], 'one successful acknowledgement');
        like(join('', @warnings), qr/private $failure error/, 'diagnostic stays local');
        is_deeply([sort @{$relay->{checked}}], [1..3], 'all subscribers checked once');
        my ($first, @rest) = @{$relay->{checked}};
        is_deeply($relay->_connections->{$first}{messages}, [], 'failed subscriber received no event');
        for my $id (@rest) {
            my $received = $relay->_connections->{$id}{messages};
            is_deeply([map { [$_->[0], $_->[1], $_->[2]{id}] } @$received],
                [['EVENT', 'live', $note->id]], 'healthy subscriber received the committed event once');
        }
    };
}

subtest 'kind subscriptions and replacement use the same decimal kind' => sub {
    my $relay = Net::Nostr::Relay->new;
    my $peer = bless {messages => []}, 'Local::Peer';
    $relay->_connections({c => $peer});
    $relay->_subscriptions({});
    $relay->_handle_req('c', 'live', Net::Nostr::Filter->new(kinds => [30023]));
    my $key = make_key_from_hex('1' x 64);
    my $first = signed_event($key, kind => '030023', created_at => 10, tags => [['d', '001']]);
    my $next = signed_event($key, kind => 30023, created_at => 20, tags => [['d', '001']]);
    $relay->_handle_event('c', $_) for $first, $next;
    is_deeply([map { $_->[2]{id} } grep { $_->[0] eq 'EVENT' } @{$peer->{messages}}],
        [$first->id, $next->id], 'both publications delivered once');
    is_deeply([map { $_->id } @{$relay->events}], [$next->id], 'one retained version');
};

done_testing;

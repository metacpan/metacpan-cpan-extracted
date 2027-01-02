use strictures 2;
use Test::More;
use Scalar::Util ();
use JSON ();
use lib 't/lib';
use TestFixtures qw(make_key_from_hex signed_event);
use Net::Nostr::Relay;

{
    package Local::Publisher;
    sub send { push @{$_[0]}, JSON::decode_json($_[1]) }

    package Local::History;
    use parent 'Net::Nostr::RelayStore';
    sub query {
        my $self = shift;
        $self->{queries}++;
        return $self->SUPER::query(@_);
    }

    package Local::StreamingHistory;
    use parent -norequire, 'Local::History';
    sub with_transaction {
        my ($self, $code) = @_;
        local $self->{in_transaction} = 1;
        return $self->SUPER::with_transaction($code);
    }
    sub query_cursor {
        my ($self, $filter) = @_;
        $self->{opened_in_transaction} = $self->{in_transaction};
        die 'unexpected limit' if defined $filter->limit;
        $self->{opens}++;
        die "private open error\n" if $self->{fail_open};
        my $next = sub {
            my $i = $self->{reads}++;
            die "private read error\n" if defined $self->{fail_at} && $i == $self->{fail_at};
            return if $i >= @{$self->{rows}};
            return $self->{rows}[$i];
        };
        $self->{cursor} = $next;
        Scalar::Util::weaken($self->{cursor});
        return $next;
    }
}

my $author = make_key_from_hex('1' x 64);
my $master = make_key_from_hex('3' x 64);
my $policy = Net::Nostr::RelayGroups->new(key => $master);
my @history = map { signed_event($master, kind => 1, created_at => $_) } reverse 1..4;
my @prefix = map { substr($_->id, 0, 8) } @history;
my $self = signed_event($author, kind => 1, created_at => 5);
my $own = substr($self->id, 0, 8);

sub history {
    my ($class) = @_;
    my $store = $class->new;
    $store->{rows} = [$self, @history];
    $store->store($_) for @{$store->{rows}};
    return $store;
}

sub publication {
    return signed_event($author, kind => 9007, tags => [['h','test'], @_]);
}

my $valid = publication(['previous', $prefix[2], $prefix[0]], ['previous', $prefix[1], $prefix[0]]);
for my $class (qw(Local::History Local::StreamingHistory)) {
    subtest "$class resolves repeated references across tags in one pass" => sub {
        my $store = history($class);
        # Group creation also queries membership history for the creator.
        my $baseline = history($class);
        $policy->prepare(publication(['previous']), $baseline);
        is($baseline->{opens} // 0, 0, 'empty previous tag opens no cursor');
        my $plan = eval { $policy->prepare($valid, $store) };
        ok($plan, 'all prefixes found') or diag $@;
        if ($class eq 'Local::StreamingHistory') {
            is($store->{queries}, $baseline->{queries}, 'no materialized timeline');
            is($store->{opens}, 1, 'one cursor for all tags');
            is($store->{reads}, 4, 'stopped before reading past the last needed reference');
            ok(!defined $store->{cursor}, 'cursor released on early exit');
        } else {
            is($store->{queries}, $baseline->{queries} + 1, 'one materialized timeline');
        }

        for my $missing ($own, 'eb96c864') {
            my $db = history($class);
            eval { $policy->prepare(publication(['previous', $prefix[0], $missing]), $db) };
            like($@, qr/^invalid: previous reference is absent/, 'author and absent references rejected');
            ok(!defined $db->{cursor}, 'cursor released on exhaustion');
        }
        my $db = history($class);
        eval { $policy->prepare(publication(['previous', $prefix[0]], ['previous','INVALID']), $db) };
        like($@, qr/^invalid: previous reference must/, 'reject malformed prefix');
        is(($db->{opens} // 0) + ($db->{queries} // 0), 0, 'validate every prefix before reading');
    };
}

for my $failure (qw(open read)) {
    subtest "timeline cursor $failure failure aborts publication" => sub {
        my $store = history('Local::StreamingHistory');
        $store->{fail_open} = 1 if $failure eq 'open';
        $store->{fail_at} = 2 if $failure eq 'read';
        my $relay = Net::Nostr::Relay->new(groups => $policy, store => $store);
        my $publisher = bless [], 'Local::Publisher';
        $relay->_connections({c => $publisher});
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $relay->_handle_event('c', $valid);
        ok($store->{opened_in_transaction}, 'timeline read inside the publication transaction');
        is_deeply([@$publisher], [['OK', $valid->id, JSON::false, 'error: event storage failed']],
            'cursor failure rejects publication without exposing diagnostics');
        like(join('', @warnings), qr/private $failure error/, 'backend detail logged locally');
        is_deeply($store->all_events, $store->{rows}, 'no group changes committed');
        ok(!defined $store->{cursor}, 'cursor released on failure');
    };
}

done_testing;

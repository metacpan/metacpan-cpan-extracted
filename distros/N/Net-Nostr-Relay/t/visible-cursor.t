use strictures 2;
use Test::More;
use Scalar::Util ();
use lib 't/lib';
use TestFixtures qw(make_event);
use Net::Nostr::Relay;
use Net::Nostr::Filter;

{
    package Local::Store;
    sub query { die 'unexpected materialization' }
    sub query_cursor {
        my ($self, $filter) = @_;
        die 'premature limit' if defined $filter->limit;
        my $rows = $self->{rows}{$filter->kinds->[0]};
        my $i = 0;
        my $next = sub {
            $self->{reads}++;
            return $rows->[$i++];
        };
        push @{$self->{cursors}}, $next;
        Scalar::Util::weaken($self->{cursors}[-1]);
        return $next;
    }
    package Local::Relay;
    our @ISA = ('Net::Nostr::Relay');
    sub _can_read { $_[2]->created_at != 99 }
}

my @events = map { make_event(created_at => $_, content => "$_") } reverse 1 .. 99;
my $store = bless {rows => {1 => \@events, 2 => [@events[1,2]]}}, 'Local::Store';
my $relay = Local::Relay->new(store => $store, eose_hints => 1);
sub filter { Net::Nostr::Filter->new(kinds => [$_[0]], limit => $_[1]) }
sub check {
    my ($name, $filters, $ignore, $expected, $more) = @_;
    my @times;
    my $actual = $relay->_each_visible('conn', $filters, $ignore, sub { push @times, $_[0]->created_at });
    is_deeply(\@times, $expected, $name);
    is(!!$actual, !!$more, "$name: more");
}
check('authorize before limit', [filter(1,1)], 0, [98], 1);
cmp_ok($store->{reads}, '<=', 3, 'stops at first omitted visible event');
check('overlap consumes both limits', [filter(1,1), filter(2,2)], 0, [98,97], 1);
check('covered omission', [filter(2,1), filter(2,2)], 0, [98,97], 0);
check('zero', [filter(2,0)], 0, [], 1);
check('COUNT union', [filter(1,0), filter(2,1)], 1, [reverse 1 .. 98], 0);

{
    package Local::LegacyStore;
    our @ISA = ('Net::Nostr::RelayStore');
    sub query {
        my ($self, $filters) = @_;
        $self->{overlap}++ if defined $self->{previous};
        my $rows = $self->SUPER::query($filters);
        $self->{previous} = $rows;
        Scalar::Util::weaken($self->{previous});
        return $rows;
    }

    package Local::MeasuredEvent;
    our @ISA = ('Net::Nostr::Event');
    our $reads;
    sub created_at { $reads++; shift->SUPER::created_at }
}

subtest 'legacy queries release each result array before the next query' => sub {
    my $legacy = Local::LegacyStore->new;
    $legacy->store($_) for @events;
    my $r = Local::Relay->new(store => $legacy, eose_hints => 1);
    for my $ignore (0, 1) {
        $legacy->{overlap} = 0;
        my @times;
        my $more = $r->_each_visible('conn', [filter(1,1), filter(1,2)], $ignore,
            sub { push @times, $_[0]->created_at });
        is_deeply(\@times, $ignore ? [reverse 1 .. 98] : [98,97], 'authorized union');
        is(!!$more, !$ignore, 'only limited REQ has more results');
        ok(!$legacy->{overlap}, 'one materialized query at a time');
    }
};

subtest 'many disjoint streams in timestamp and id order' => sub {
    my @rows = map { bless make_event(kind => 1000 + $_, created_at => $_ % 7), 'Local::MeasuredEvent' } 1..128;
    my @expected = map { $_->id } sort {
        $b->created_at <=> $a->created_at || $a->id cmp $b->id
    } @rows;
    my $s = bless {rows => {map { $_->kind => [$_] } @rows}}, 'Local::Store';
    my $r = Net::Nostr::Relay->new(store => $s);
    $Local::MeasuredEvent::reads = 0;
    my @ids;
    $r->_each_visible('conn', [map { filter($_->kind, 1) } @rows], 0,
        sub { push @ids, $_[0]->id });
    is_deeply(\@ids, \@expected, 'ties span multiple cursors');
    cmp_ok($Local::MeasuredEvent::reads, '<', 128 * 128, 'avoids scanning all heads for every event');
    is($s->{reads}, 128, 'no read ahead at the limit with hints disabled');
    ok(!(grep { defined } @{$s->{cursors}}), 'all cursors released on early stop');
};

subtest 'hints include timestamp ties up to the relay cap' => sub {
    my @tied = sort { $a->id cmp $b->id } map { make_event(created_at => 42, content => "$_") } 1..3;
    for my $cap (2, 3) {
        my $s = bless {rows => {1 => \@tied}}, 'Local::Store';
        my $r = Net::Nostr::Relay->new(store => $s, eose_hints => 1, max_limit => $cap);
        my @ids;
        my $more = $r->_each_visible('conn', [filter(1,1)], 0, sub { push @ids, $_[0]->id });
        is_deeply(\@ids, [map { $_->id } @tied[0..$cap-1]], 'tie order and hard cap');
        is(!!$more, $cap < @tied, 'hint reflects the omitted tie');
    }
};

done_testing;

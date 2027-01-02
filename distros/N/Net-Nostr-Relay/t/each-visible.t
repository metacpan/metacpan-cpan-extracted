use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(make_event make_key_from_hex signed_event);
use Net::Nostr::RelayGroups;
use Net::Nostr::Relay;

my $relay = Net::Nostr::Relay->new;
my $private = make_event(kind => 78, created_at => 40);
my $expired = make_event(kind => 1, created_at => 50, tags => [['expiration','1']]);
my @public = map { make_event(kind => 1, created_at => $_) } (30, 20, 10);
$relay->events([$private, $expired, @public]);
$relay->_authenticated({owner => {$private->pubkey => 1}});
my $first = Net::Nostr::Filter->new(limit => 1);
my $second = Net::Nostr::Filter->new(kinds => [1], limit => 2);
my @filters = ($first, $second);

sub collect {
    my @rows;
    my $count = $relay->each_visible(filters => \@filters, emit => sub { push @rows, $_[0] }, @_);
    is($count, scalar @rows, 'count is the number delivered');
    return \@rows;
}
is_deeply(collect(), [@public[0,1]], 'anonymous, authorize before limits, deduplicate');
is_deeply(collect(connection_id => 'owner'), [$private,@public[0,1]], 'authenticated owner');
is_deeply(collect(connection_id => 'other', ignore_limits => 1), \@public, 'unlimited still respects access and expiry');
is($first->limit, 1, 'filter unchanged');
@filters = (Net::Nostr::Filter->new(limit => 0));
is_deeply(collect(), [], 'zero limit');
is_deeply(collect(ignore_limits => 1), \@public, 'local sync can ignore zero limit');
@filters = ($first);
my $connection_id = 'owner';
my @events;
my $count = $relay->each_visible(
    connection_id => $connection_id,
    filters => \@filters,
    emit => sub { push @events, $_[0] },
);
is_deeply(\@events, [$private], 'authenticated selection example');
is($count, 1, 'example count');
my $with_hints = Net::Nostr::Relay->new(eose_hints => 1);
$with_hints->events([$public[0], make_event(kind => 2, created_at => 30), $public[1]]);
is($with_hints->each_visible({ filters => \@filters, emit => sub {} }), 2,
    'includes boundary ties when hints enabled');
my $emitted = 0;
for my $bad (
    {filters => []}, {filters => [$first, {}]}, {filters => $first}, {emit => []},
    {connection_id => []}, {connection_id => ''}, {ignore_limits => 2}, {typo => 1},
) {
    eval { $relay->each_visible(filters => \@filters, emit => sub { $emitted++ }, %$bad) };
    like($@, qr/filters|emit|connection_id|ignore_limits|unknown/, 'invalid option rejected');
}
is($emitted, 0, 'validate before emitting any event');
my $cause = bless {}, 'Local::Failure';
eval { $relay->each_visible(filters => \@filters, emit => sub { die $cause }) };
is($@, $cause, 'callback exception propagates unchanged');

{
    package Local::Cursor;
    sub query_cursor {
        my $self = shift;
        my $i = 0;
        return sub { die "interrupted\n" if $i == 2; return $self->{rows}[$i++] };
    }
}
my $stream = Net::Nostr::Relay->new(store => bless({rows => [$private, @public]}, 'Local::Cursor'));
my @got;
eval { $stream->each_visible(filters => [$second], emit => sub { push @got, $_[0] }) };
is($@, "interrupted\n", 'partial cursor failure goes to caller');
is_deeply(\@got, [$public[0]], 'only authorized rows before failure');

{
    package Local::Stream;
    use parent 'Net::Nostr::RelayStore';
    sub query_cursor {
        my ($self, $filter) = @_;
        my $rows = $self->query([$filter]);
        return sub { shift @$rows };
    }
}

subtest 'access revoked by an earlier callback' => sub {
    my $admin = make_key_from_hex('2' x 64);
    my $author = make_key_from_hex('1' x 64);
    my ($open, $closed) = map {
        signed_event($admin, kind => 39000, created_at => $_,
            tags => [['d', 'x'], [$_ == 5 ? 'private' : 'public']])
    } (1, 5);
    my ($a, $b) = map {
        signed_event($author, kind => 1, created_at => $_, tags => [['h', 'x']])
    } (4, 3);
    for my $class ('Net::Nostr::RelayStore', 'Local::Stream') {
        my $r = Net::Nostr::Relay->new(
            store => $class->new, groups => Net::Nostr::RelayGroups->new(key => $admin),
        );
        $r->events([$open, $a, $b]);
        my $filter = Net::Nostr::Filter->new(kinds => ['01']);
        is_deeply($r->store->query([$filter]), [$a, $b], "$class initially matches both");
        my @sent;
        my $n = $r->each_visible(
            filters => [$filter],
            emit => sub {
                push @sent, $_[0];
                $r->inject_event($closed) if $_[0]->id eq $a->id;
            },
        );
        is_deeply(\@sent, [$a], "$class rechecks group access before every delivery");
        is($n, 1, "$class counts only delivered events");
    }
};

subtest 'a buffered event can expire during a callback' => sub {
    my $now;
    my $expired = Net::Nostr::Event->can('is_expired');
    no warnings 'redefine';
    local *Net::Nostr::Event::is_expired = sub { $expired->($_[0], $now) };
    my $later = make_event(kind => 1, created_at => 10, tags => [['expiration', '50']]);
    for my $class ('Net::Nostr::RelayStore', 'Local::Stream') {
        $now = 49;
        my $r = Net::Nostr::Relay->new(store => $class->new);
        $r->events([$public[0], $later]);
        my @sent;
        $r->each_visible(
            filters => [Net::Nostr::Filter->new],
            emit => sub { push @sent, $_[0]; $now = 51 },
        );
        is_deeply(\@sent, [$public[0]], "$class skips newly expired events");
    }
};
done_testing;

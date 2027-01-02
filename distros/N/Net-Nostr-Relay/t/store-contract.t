use strictures 2;
use Test::More;
use Test2::API qw(intercept);
use lib 't/lib';
use TestFixtures qw(make_event);
use Net::Nostr::RelayStore;
use Net::Nostr::RelayStore::Test qw(run_storage_contract_tests);

{
    package Local::UnknownCount;
    use parent 'Net::Nostr::RelayStore';
    sub event_count { return undef }
    sub store { die "attempted write before confirming empty store" }
}

my $used = Net::Nostr::RelayStore->new;
$used->store(make_event());

for my $case (
    [{}, qr/name/],
    [{name => []}, qr/name/],
    [{name => 'bad', factory => {}}, qr/factory/],
    [{name => 'bad', factory => sub { die 'called' }, typo => 1}, qr/unknown/],
    [{name => 'bad', factory => sub { return {} }}, qr/store/],
    [{name => 'bad', factory => sub { return $used }}, qr/empty/],
    [{name => 'unknown', factory => sub { Local::UnknownCount->new }}, qr/factory must return an empty/],
) {
    eval { run_storage_contract_tests(%{$case->[0]}) };
    like($@, $case->[1], 'invalid contract test configuration');
}

run_storage_contract_tests(
    name => 'in-memory relay store',
    factory => sub { Net::Nostr::RelayStore->new },
);
is($used->event_count, 1, 'nonempty store rejected before modifying it');

# A green conformance test must distinguish each predicate independently.
{
    package Local::MissingPredicate;
    use parent 'Net::Nostr::RelayStore';
    sub query {
        my ($self, $filters) = @_;
        my @wrong = map {
            my $args = $_->to_hash;
            delete $args->{$self->{ignore}};
            Net::Nostr::Filter->new($args);
        } @$filters;
        return $self->SUPER::query(\@wrong);
    }
}

{
    package Local::BadTransactions;
    use parent 'Net::Nostr::RelayStore';
    sub with_transaction {
        my ($self, $code) = @_;
        return $code->() if $self->{_undo};  # incorrectly allows nesting
        return $self->SUPER::with_transaction(sub {
            $code->() if defined wantarray;  # replay successful scalar and list callbacks
            if (defined(wantarray) && !wantarray) {
                my @result = $code->();  # calls in list context despite a scalar caller
                return $result[-1];
            }
            return $code->();
        });
    }
}

sub contract_failures {
    my ($store) = @_;
    my $events = intercept {
        run_storage_contract_tests(name => 'broken backend', factory => sub { $store });
    };
    return [map { $_->name }
        grep { $_->causes_fail && $_->can('name') }
        map { @{$_->subevents} }
        grep { $_->can('subevents') } @$events];
}

for my $field ('ids', 'authors', 'kinds', 'since', 'until', 'search', '#t') {
    my $store = Local::MissingPredicate->new;
    $store->{ignore} = $field;
    my $failures = contract_failures($store);
    ok((grep { $_ eq "query by $field" } @$failures), "detect ignored $field");
}
my $failures = contract_failures(Local::BadTransactions->new);
for my $failure ('scalar context', 'scalar callback runs once', 'list callback runs once', 'nested callback never runs') {
    ok((grep { $_ eq $failure } @$failures), "detect violation of '$failure'");
}

# Exercise the optional query_cursor branch before the first SQL backend.
{
    package Local::CursorStore;
    use parent 'Net::Nostr::RelayStore';
    sub query_cursor {
        my ($self, $filter) = @_;
        die 'cursor takes an unlimited filter' if defined $filter->limit;
        my $rows = $self->query([$filter]);
        return sub {
            die 'cursor called outside scalar context' if !defined(wantarray) || wantarray;
            return shift @$rows;
        };
    }
}
run_storage_contract_tests(
    name => 'cursor adapter',
    factory => sub { Local::CursorStore->new },
);
done_testing;

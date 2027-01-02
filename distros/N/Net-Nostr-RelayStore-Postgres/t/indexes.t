use strictures 2;
use Test::More;
use lib 't/lib';
use TestFixtures qw(test_schema store_for);
use Net::Nostr::Filter;
test_schema();
my $s = store_for();
my $dbh = $s->dbh;
my $pk = sprintf('%064x', 256);
my ($previous, $last);
$s->with_transaction(sub {
    for (1..256) {
        $previous = $last;
        $last = Net::Nostr::Event->new(pubkey => sprintf('%064x', $_), kind => $_, created_at => $_,
            content=>"test $_", tags=>[['topic_id',"$_"]]);
        $s->store($last);
    }
});
$dbh->do('ANALYZE nostr_events');
$dbh->do('ANALYZE nostr_tags');
$dbh->do('SET enable_seqscan = off');
for my $case (
    [{}, qr/nostr_time/], [{authors=>[$pk]},qr/nostr_author/],
    [{kinds=>[256]},qr/nostr_kind/], [{ids=>[$last->id]},qr/nostr_events_pkey/],
    [{'#topic_id'=>['256']},qr/nostr_tag_lookup/],
) {
    my ($args,$index) = @$case;
    my ($sql,@bind) = $s->_scan_sql($args);
    my $plan = join "\n", @{$dbh->selectcol_arrayref("EXPLAIN $sql",undef,@bind)};
    like($plan, $index, 'indexed access available');
    is($s->query_cursor(Net::Nostr::Filter->new($args))->()->id, $last->id, 'newest first');
}
my @large = map { sprintf('%064x', $_) } 1000..67000;
my $f = Net::Nostr::Filter->new(ids => [@large,$last->id], kinds=>[256], limit=>1);
is($s->query([$f])->[0]->id, $last->id, 'oversized predicate survives bind budget');
is($s->count([Net::Nostr::Filter->new(authors=>\@large)]), 0, 'oversized predicate still checked');

for my $case (
    ['combined bind budget', [map { Net::Nostr::Filter->new(ids => [@large[0..2099], $_->id]) }
                                  ($last, $previous)]],
    ['many branches', [map { Net::Nostr::Filter->new(kinds => [$_]) } (1..31, 255, 256)]],
) {
    my ($label, $filters) = @$case;
    my $opened = 0;
    my $open = $s->can('_open_cursor');
    no warnings 'redefine';
    local *Net::Nostr::RelayStore::Postgres::_open_cursor = sub { $opened++; $open->(@_) };
    is($s->count($filters), scalar @$filters, "$label retains exact matching");
    is($opened, 1, "$label uses one snapshot");
}
done_testing;

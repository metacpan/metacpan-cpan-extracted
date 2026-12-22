#!/usr/bin/env perl
# A search page that survives its search engine: short timeouts, no exceptions
# and a second source of results when Typesense cannot answer.

use v5.38;
use warnings;
use Typesense::Client;

my $ts = Typesense::Client->new(
    url       => $ENV{TYPESENSE_URL} // 'http://localhost:8108',
    api_key   => $ENV{TYPESENSE_API_KEY} // die("set TYPESENSE_API_KEY\n"),
    fail_open => 1,    # undef and ->last_error instead of an exception
);

# Stands for the SQL query of the shop.
sub search_sql ($q) { return { from => 'sql', names => ["$q (from the database)"] } }

sub search ($client, $collection, $q) {
    my $r = $client->search($collection, { q => $q, query_by => 'name', prefix => \1 });

    ## undef: it did not run. That is not the same as finding nothing, which is
    ## an answer and must not go to the fallback.
    unless ($r) {
        warn 'search engine: ', $client->last_error, "\n";
        return search_sql($q);
    }
    return { from => 'typesense', names => [ map { $_->{document}{name} } @{ $r->{hits} } ] };
}

my $collection = "example_fallback_$$";
$ts->collections->create({
    name => $collection, fields => [ { name => 'name', type => 'string' } ],
}) or die $ts->last_error, "\n";
$ts->documents->upsert($collection, { id => '1', name => 'Laptop 14' });

my $down = Typesense::Client->new(url => 'http://127.0.0.1:1', api_key => 'x', fail_open => 1);

for my $case ([ 'engine up' => $ts ], [ 'engine down' => $down ]) {
    my ($label, $client) = @$case;
    my $r = search($client, $collection, 'lap');
    say "$label: $r->{from}: @{ $r->{names} }";
}
$ts->collections->drop($collection);

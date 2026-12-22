# PURPOSE: Exercise the whole client against a real Typesense server
# LAYER:   integration (opt-in: needs TYPESENSE_TEST_URL and TYPESENSE_TEST_KEY)
# COVERS:  every resource delegate, end to end, including scoped key derivation
#
# The rest of the suite talks to an in-process mock, which proves we build the
# request we think we build - but not that Typesense accepts it. This one does.
#
#   ./dev/test.sh          # brings up a throwaway container and sets both vars
#
# or point it at a server you already have:
#
#   TYPESENSE_TEST_URL=http://127.0.0.1:8108 TYPESENSE_TEST_KEY=xyz prove -l t/

use v5.38;
use warnings;
use Test::More;

use Typesense::Client;

my $url = $ENV{TYPESENSE_TEST_URL};
my $key = $ENV{TYPESENSE_TEST_KEY};

plan skip_all => 'live tests: set TYPESENSE_TEST_URL and TYPESENSE_TEST_KEY '
               . '(or run ./dev/test.sh)'
    unless $url && $key;

my $ts = Typesense::Client->new(url => $url, api_key => $key);

## Set but unreachable is a different situation from unset, and it deserves a
## better death than a connection error raised from inside the cleanup below.
my $reachable = eval { $ts->health };
unless ($reachable) {
    my $why = $ts->last_error ? $ts->last_error->message : "$@";
    $why =~ s/ at \S+ line \d+\.?\s*\z//;    ## the file and line help nobody here
    plan skip_all => "live tests: $url is not answering ($why)";
}

## The suite runs against Typesense 27 to 30. v30 removed the per-collection
## synonyms and overrides and changed the analytics API, so a few subtests
## branch on the server's major version; everything else is the same code.
my $MAJOR = $ts->server_version->major;
my $V30   = $MAJOR >= 30;
diag "live server: Typesense " . $ts->server_version;

## Everything this test creates carries this prefix, and is dropped both before
## and after the run: a crashed run must not poison the next one.
my $PREFIX = 'tsclient_live_';
my $COLL   = "${PREFIX}products";
my $QUERIES = "${PREFIX}queries";

sub cleanup {
    $ts->aliases->delete("${PREFIX}alias");
    $ts->analytics->delete_rule("${PREFIX}$_") for qw(popular counter click log);
    $ts->collections->drop($_) for $COLL, "${COLL}_new", $QUERIES, "${PREFIX}bad";
    if ($V30) {
        $ts->synonym_sets->delete("${PREFIX}syn");
        $ts->curation_sets->delete("${PREFIX}cur");
    }
}
cleanup();

## Only tidy up if we ever got far enough to make a mess: an END block that
## talks to an unreachable server turns a clean skip into a failure.
END { cleanup() if $reachable }

subtest 'the server is there and identifies itself' => sub {
    ok($ts->health->{ok}, 'GET /health says ok');
    my $debug = $ts->debug;
    like($debug->{version}, qr/^\d+\.\d+/, "GET /debug reports version $debug->{version}");

    ## The real server is the only place the lenient parse gets exercised
    ## against whatever Typesense actually calls itself today.
    my $v = $ts->server_version;
    isa_ok($v, 'Typesense::Client::Version');
    is("$v", $debug->{version}, 'server_version stringifies to the reported version');
    ok($v->major >= 1, "parsed a major version: " . $v->major);
    ok($v->is_at_least('1.0'), 'is_at_least works against a live version string');
    ok(exists $ts->stats->{latency_ms}, 'GET /stats.json');
    ok(exists $ts->metrics->{system_memory_used_bytes}, 'GET /metrics.json');
};

subtest 'collections: create, get, update, drop' => sub {
    my $created = $ts->collections->create({
        name   => $COLL,
        fields => [
            { name => 'name',       type => 'string'             },
            { name => 'brand',      type => 'string', facet => \1 },
            { name => 'popularity', type => 'int32'              },
        ],
        default_sorting_field => 'popularity',
    });
    is($created->{name}, $COLL, 'created');
    ## The JSON boolean matters: facet => 1 is rejected with a 400.
    ok($created->{fields}[1]{facet}, 'facet came back true, so \1 reached the server as a boolean');

    ok((grep { $_->{name} eq $COLL } @{ $ts->collections->list }), 'shows up in the listing');
    is($ts->collections->get($COLL)->{num_documents}, 0, 'starts empty');

    $ts->collections->update($COLL, { fields => [ { name => 'stock', type => 'int32', optional => \1 } ] });
    my $fields = $ts->collections->get($COLL)->{fields};
    ok((grep { $_->{name} eq 'stock' } @$fields), 'PATCH added a field');

    is_deeply($ts->collections->drop('no_such_collection_here'), { not_found => 1 }, 'dropping what is gone says so');
};

subtest 'documents: CRUD, batched import, export' => sub {
    my $doc = $ts->documents->upsert($COLL, { id => '1', name => 'Laptop 14', brand => 'ACME', popularity => 10 });
    is($doc->{id}, '1', 'upsert');
    is($ts->documents->get($COLL, '1')->{name}, 'Laptop 14', 'get');

    $ts->documents->update($COLL, '1', { popularity => 42 });
    is($ts->documents->get($COLL, '1')->{popularity}, 42, 'PATCH is partial: popularity moved');
    is($ts->documents->get($COLL, '1')->{name}, 'Laptop 14', '... and name survived');

    my @docs = map { { id => "$_", name => "Laptop $_", brand => 'ACME', popularity => $_ } } 2 .. 25;
    my $r = $ts->documents->import_docs($COLL, \@docs, batch_size => 10);
    is($r->{total},  24, 'import: total');
    is($r->{ok},     24, 'import: all indexed');
    is($r->{failed},  0, 'import: none rejected');

    ## A rejected document must be counted, not hidden behind the HTTP 200.
    my $bad = $ts->documents->import_docs($COLL,
        [ { id => '99', name => 'Laptop 99', brand => 'ACME', popularity => 'not-an-int' } ]);
    is($bad->{failed}, 1, 'a bad document is reported as failed even though HTTP was 200');
    like($bad->{errors}[0], qr/int32/, '... and its error line is kept');

    is($ts->collections->get($COLL)->{num_documents}, 25, 'the server agrees on the count');

    my $all = $ts->documents->export($COLL);
    is(scalar @$all, 25, 'export decodes every JSONL line');
    like($ts->documents->export($COLL, raw => 1), qr/^\{/, 'raw => 1 returns the JSONL text');

    is($ts->documents->delete($COLL, '25')->{id}, '25', 'delete');
    is_deeply($ts->documents->delete($COLL, '25'), { not_found => 1 }, 'deleting it again is not an error');
    is($ts->documents->delete_by_filter($COLL, 'popularity:<3')->{num_deleted}, 1, 'delete_by_filter');

    ## An id with a slash, a space and a '#' is a valid Typesense id; unescaped
    ## it would turn into a different path.
    my $odd = 'sku/12 #3';
    $ts->documents->upsert($COLL, { id => $odd, name => 'Odd id', brand => 'ACME', popularity => 1 });
    is($ts->documents->get($COLL, $odd)->{id}, $odd, 'an id with / space and # reads back');
    is($ts->documents->delete($COLL, $odd)->{id}, $odd, '... and deletes');
};

subtest 'search and multi_search' => sub {
    my $r = $ts->search($COLL, { q => 'laptop', query_by => 'name' });
    ok($r->{found} > 0, "plain search found $r->{found}");

    ## Typo tolerance is the whole point of the engine: 'labtop' must still hit.
    ok($ts->search($COLL, { q => 'labtop', query_by => 'name' })->{found} > 0,
       'a typo still finds documents');

    my $f = $ts->search($COLL, { q => '*', query_by => 'name', facet_by => 'brand' });
    is($f->{facet_counts}[0]{field_name}, 'brand', 'faceting works on the facet field');

    my $multi = $ts->multi_search(
        [ { collection => $COLL, q => 'laptop', drop_tokens_threshold => 0 },
          { collection => $COLL, q => 'acme' } ],
        { query_by => 'name,brand' },
    );
    is(scalar @{ $multi->{results} }, 2, 'two result sets in one round trip');
    ok(!exists $multi->{results}[0]{error}, 'first branch ran') or diag explain $multi->{results}[0];
    is_deeply([ $ts->failed_searches($multi) ], [], 'failed_searches: none failed');

    ## One branch on a field that does not exist: still HTTP 200, the error
    ## rides inside its result.
    my $mixed = $ts->multi_search(
        [ { collection => $COLL, q => 'laptop', query_by => 'name' },
          { collection => $COLL, q => 'laptop', query_by => 'no_such_field' } ],
    );
    my @failed = $ts->failed_searches($mixed);
    is(scalar @failed, 1, 'failed_searches spots the failed branch inside a 200');
    is($failed[0]{index}, 1, '... at its position');
    is($failed[0]{code}, 404, '... with its code') or diag explain \@failed;
};

subtest 'aliases: the zero-downtime reindex' => sub {
    $ts->collections->create({
        name   => "${COLL}_new",
        fields => [ { name => 'name', type => 'string' } ],
    });
    $ts->documents->upsert("${COLL}_new", { id => '1', name => 'Laptop 14' });

    is($ts->aliases->set("${PREFIX}alias", $COLL)->{collection_name}, $COLL, 'alias points at the old one');
    is($ts->aliases->get("${PREFIX}alias")->{collection_name}, $COLL, 'and reads back');
    ok($ts->search("${PREFIX}alias", { q => 'laptop', query_by => 'name' })->{found} > 0,
       'searching through the alias works');

    ## The swap is what makes a reindex invisible: same name, new collection.
    $ts->aliases->set("${PREFIX}alias", "${COLL}_new");
    is($ts->aliases->get("${PREFIX}alias")->{collection_name}, "${COLL}_new", 'swapped atomically');
    ok((grep { $_->{name} eq "${PREFIX}alias" } @{ $ts->aliases->list->{aliases} }), 'shows up in the listing');

    $ts->aliases->delete("${PREFIX}alias");
    is_deeply($ts->aliases->delete("${PREFIX}alias"), { not_found => 1 }, 'deleting a gone alias is not an error');
};

subtest 'synonyms (v29 and earlier)' => sub {
    plan skip_all => 'removed in v30' if $V30;
    my $s = $ts->synonyms->put($COLL, 'syn1', { synonyms => [qw(laptop notebook computer)] });
    is_deeply($s->{synonyms}, [qw(laptop notebook computer)], 'multi-way stored');

    ## The point of a synonym: a word that is in no document still finds them.
    ok($ts->search($COLL, { q => 'notebook', query_by => 'name' })->{found} > 0,
       'searching "notebook" finds the laptops');

    $ts->synonyms->put($COLL, 'syn2', { root => 'laptop', synonyms => ['ultrabook'] });
    is($ts->synonyms->get($COLL, 'syn2')->{root}, 'laptop', 'one-way stored with its root');
    ok(scalar @{ $ts->synonyms->list($COLL)->{synonyms} } >= 2, 'both listed');

    $ts->synonyms->delete($COLL, 'syn2');
    is_deeply($ts->synonyms->delete($COLL, 'syn2'), { not_found => 1 }, 'deleting a gone synonym is not an error');
};

subtest 'overrides (v29 and earlier)' => sub {
    plan skip_all => 'removed in v30' if $V30;
    my $o = $ts->overrides->put($COLL, "${PREFIX}promo", {
        rule     => { query => 'laptop', match => 'exact' },
        includes => [ { id => '7', position => 1 } ],
        excludes => [ { id => '8' } ],
    });
    is($o->{id}, "${PREFIX}promo", 'stored');

    ## Curation is only real if it reorders actual results.
    my $r = $ts->search($COLL, { q => 'laptop', query_by => 'name' });
    is($r->{hits}[0]{document}{id}, '7', 'the pinned document comes first');
    ok(!(grep { $_->{document}{id} eq '8' } @{ $r->{hits} }), 'the excluded one is gone');

    ok(scalar @{ $ts->overrides->list($COLL)->{overrides} } >= 1, 'listed');
    $ts->overrides->delete($COLL, "${PREFIX}promo");
    is_deeply($ts->overrides->delete($COLL, "${PREFIX}promo"), { not_found => 1 }, 'deleting a gone override is not an error');
};

subtest 'v30: the old endpoints fail with a pointer to the new ones' => sub {
    plan skip_all => 'v30 only' unless $V30;
    my $r = eval { $ts->synonyms->put($COLL, 'syn1', { synonyms => [qw(a b)] }) };
    like($@, qr/removed in Typesense v30: use ->synonym_sets/, 'synonyms->put says where to go');
    ## the trap this closes: a delete used to read the 404 as "already gone"
    eval { $ts->synonyms->delete($COLL, 'syn1') };
    like($@, qr/use ->synonym_sets/, 'synonyms->delete does not pretend it worked');
    eval { $ts->overrides->list($COLL) };
    like($@, qr/use ->curation_sets/, 'overrides point to curation_sets');

    my $soft = Typesense::Client->new(url => $url, api_key => $key, fail_open => 1);
    is($soft->synonyms->delete($COLL, 'syn1'), undef, 'fail_open: undef, not not_found');
    like($soft->last_error->message, qr/synonym_sets/, '... with the explanation in last_error');
};

subtest 'v30: synonym sets' => sub {
    plan skip_all => 'v30 only' unless $V30;
    my $sets = $ts->synonym_sets;
    my $set  = "${PREFIX}syn";
    my $put = $sets->put($set, { items => [ { id => 'laptops', synonyms => [qw(laptop notebook computer)] } ] });
    is($put->{name}, $set, 'set stored');
    $ts->collections->update($COLL, { synonym_sets => [$set] });
    ok($ts->search($COLL, { q => 'notebook', query_by => 'name' })->{found} > 0,
       'linked to the collection, "notebook" finds the laptops');

    is($sets->put_item($set, 'ultra', { root => 'laptop', synonyms => ['ultrabook'] })->{id}, 'ultra', 'put_item');
    is($sets->get_item($set, 'ultra')->{root}, 'laptop', 'get_item');
    is(scalar @{ $sets->list_items($set) }, 2, 'list_items');
    ok((grep { $_->{name} eq $set } @{ $sets->list }), 'list');
    is($sets->get($set)->{name}, $set, 'get');

    my $odd = 'a/b c#1';
    $sets->put_item($set, $odd, { synonyms => [qw(x y)] });
    is($sets->get_item($set, $odd)->{id}, $odd, 'an item id with / space # round-trips');

    $sets->delete_item($set, 'ultra');
    is_deeply($sets->delete_item($set, 'ultra'), { not_found => 1 }, 'deleting a gone item is not an error');
    $ts->collections->update($COLL, { synonym_sets => [] });
    ok($sets->delete($set), 'delete the set');
    is_deeply($sets->delete($set), { not_found => 1 }, 'deleting a gone set is not an error');
};

subtest 'v30: curation sets' => sub {
    plan skip_all => 'v30 only' unless $V30;
    my $sets = $ts->curation_sets;
    my $set  = "${PREFIX}cur";
    $sets->put($set, { items => [ {
        id       => 'promo',
        rule     => { query => 'laptop', match => 'exact' },
        includes => [ { id => '7', position => 1 } ],
        excludes => [ { id => '8' } ],
    } ] });
    $ts->collections->update($COLL, { curation_sets => [$set] });
    my $r = $ts->search($COLL, { q => 'laptop', query_by => 'name' });
    is($r->{hits}[0]{document}{id}, '7', 'the pinned document comes first');
    ok(!(grep { $_->{document}{id} eq '8' } @{ $r->{hits} }), 'the excluded one is gone');

    is(scalar @{ $sets->list_items($set) }, 1, 'list_items');
    $ts->collections->update($COLL, { curation_sets => [] });
    $sets->delete($set);
    is_deeply($sets->delete($set), { not_found => 1 }, 'deleting a gone set is not an error');
};

subtest 'analytics rules and events (v29 and earlier)' => sub {
    plan skip_all => 'v30 changed the rule format' if $V30;
    $ts->collections->create({
        name   => $QUERIES,
        fields => [ { name => 'q', type => 'string' }, { name => 'count', type => 'int32' } ],
    });

    my $rule = $ts->analytics->upsert_rule("${PREFIX}popular", {
        type   => 'popular_queries',
        params => {
            source       => { collections => [$COLL] },
            destination  => { collection  => $QUERIES },
            limit        => 100,
            expand_query => \1,
        },
    });
    is($rule->{type}, 'popular_queries', 'popular_queries rule accepted');
    is($ts->analytics->rule("${PREFIX}popular")->{name}, "${PREFIX}popular", 'reads back by name');
    ok((grep { $_->{name} eq "${PREFIX}popular" } @{ $ts->analytics->rules->{rules} }), 'listed');

    $ts->analytics->upsert_rule("${PREFIX}counter", {
        type   => 'counter',
        params => {
            source      => { collections => [$COLL],
                             events => [ { type => 'click', weight => 1, name => "${PREFIX}click" } ] },
            destination => { collection => $COLL, counter_field => 'popularity' },
        },
    });
    ok($ts->analytics->click("${PREFIX}click", { doc_id => '7', user_id => 'u1' })->{ok},
       'a click event is accepted');

    ## The other half of that pairing: the server must accept the same
    ## identifier as a header on the search, or events can only be attributed
    ## by IP address.
    my $attributed = $ts->search($COLL, { q => 'laptop', query_by => 'name' },
                                 headers => { 'x-typesense-user-id' => 'u1' });
    ok($attributed->{found} > 0, 'a search carrying x-typesense-user-id is served normally');

    ## Aggregation lands in an ordinary collection, so top_queries is a search.
    ## It is flushed on the server's own interval, so assert the shape, not the
    ## contents: a fresh server has nothing aggregated yet.
    ok(exists $ts->analytics->top_queries($QUERIES, limit => 5)->{found},
       'top_queries searches the destination collection');

    $ts->analytics->delete_rule("${PREFIX}popular");
    is_deeply($ts->analytics->delete_rule("${PREFIX}popular"), { not_found => 1 }, 'deleting a gone rule is not an error');
};

subtest 'v30: analytics rules and events' => sub {
    plan skip_all => 'v30 only' unless $V30;
    my $an = $ts->analytics;
    $ts->collections->create({
        name   => $QUERIES,
        fields => [ { name => 'q', type => 'string' }, { name => 'count', type => 'int32' } ],
    });

    ## the v28 body is refused: the format really changed
    eval { $an->upsert_rule("${PREFIX}popular", { type => 'popular_queries',
        params => { source => { collections => [$COLL] }, destination => { collection => $QUERIES } } }) };
    is($@->code, 400, 'a v28-style rule is refused by v30');

    my $created = $an->create_rules({
        name => "${PREFIX}popular", type => 'popular_queries', collection => $COLL,
        event_type => 'search', rule_tag => "${PREFIX}tag",
        params => { destination_collection => $QUERIES, limit => 100 },
    });
    is($created->{name}, "${PREFIX}popular", 'create_rules with one rule');

    my $many = $an->create_rules([
        { name => "${PREFIX}log", type => 'log', collection => $COLL, event_type => 'click' },
        { name => "${PREFIX}counter", type => 'counter', collection => $COLL, event_type => 'click',
          params => { destination_collection => $COLL, counter_field => 'popularity', weight => 1 } },
    ]);
    is(ref $many, 'ARRAY', 'create_rules with several answers a list');
    ok(!(grep { $_->{error} } @$many), 'none refused') or diag explain $many;

    my $rules = $an->rules;
    is(ref $rules, 'ARRAY', 'v30 lists rules as an array');
    is(scalar @{ $an->rules(rule_tag => "${PREFIX}tag") }, 1, 'filtered by rule_tag');
    is($an->rule("${PREFIX}popular")->{collection}, $COLL, 'reads back by name');

    ## events are kept per user across runs: a fresh user each time
    my $user = "u-$$-" . time;
    SKIP: {
        ## The server rate-limits events per client (HTTP 500 "event rate
        ## limit reached"); several runs in a row against one server hit it.
        my $sent = eval { $an->send_event({ name => "${PREFIX}log", event_type => 'click',
                                            data => { doc_id => '7', user_id => $user } }) };
        skip "the server's event rate limit was reached", 4
            if !$sent && ref $@ && $@->message =~ /rate limit/;
        ok($sent && $sent->{ok}, 'send_event (v30 body)') or diag "$@";
        ok($an->click("${PREFIX}log", { doc_id => '8', user_id => $user })->{ok},
           'click (the v28 body) is still accepted by v30');
        my $events = $an->list_events($user, "${PREFIX}log", 10);
        is(scalar @{ $events->{events} }, 2, 'list_events returns both') or diag explain $events;
        pass('events round-trip');
    }

    ok($an->flush->{ok}, 'flush');
    my $status = $an->status;
    ok(exists $status->{doc_log_events}, 'status reports its counters') or diag explain $status;

    $an->delete_rule("${PREFIX}popular");
    ## v30 answers this with 400 "Rule not found"
    is_deeply($an->delete_rule("${PREFIX}popular"), { not_found => 1 }, 'deleting a gone rule is not an error');
};

subtest 'union, long searches and the extra parameters' => sub {
    SKIP: {
        skip 'union is v28+', 2 if $MAJOR < 28;
        my $u = $ts->multi_search(
            [ { collection => $COLL, q => 'laptop', query_by => 'name', per_page => 2 },
              { collection => $COLL, q => 'acme',   query_by => 'brand', per_page => 2 } ],
            {}, union => 1);
        ok(exists $u->{hits} && !exists $u->{results}, 'union => 1 returns one merged result');
        ok($u->{found} > 0, '... with hits');
    }

    ## Over 4000 characters of query string a GET is refused; search() posts it.
    my $ids  = join ',', map { "x$_" } 1 .. 1500;
    my $long = $ts->search($COLL, { q => '*', query_by => 'name', filter_by => "id:!=[$ids]", per_page => 1 });
    ok($long->{found} > 0, 'a search with a 10 KB filter_by still works');
    my $bad = eval { $ts->search($COLL, { q => '*', query_by => 'no_such_field', filter_by => "id:!=[$ids]" }) };
    is($@->code, 404, 'and its error is raised, not lost inside the 200') or diag "$@";
    unlike($@->endpoint, qr/\?/, 'the endpoint in the error carries no query string');

    my $r = $ts->documents->import_docs($COLL,
        [ { id => '500', name => 'Coerced', brand => 'ACME', popularity => '12' } ],
        dirty_values => 'coerce_or_reject');
    is($r->{ok}, 1, 'import passes dirty_values through: "12" coerced to int');
    is($ts->documents->delete_by_filter($COLL, 'id:=500', batch_size => 10)->{num_deleted}, 1,
       'delete_by_filter passes batch_size through');
};

subtest 'boolean search parameters and a streamed export' => sub {
    my $c = "${PREFIX}stream";
    $ts->collections->create({ name => $c, fields => [ { name => 'name', type => 'string' } ] });
    $ts->documents->import_docs($c, [ map { { id => "$_", name => "laptop $_ ni\x{f1}o" } } 1 .. 500 ]);

    ## The server reads prefix=1 as false: this is what the conversion is for.
    my $found = sub (@prefix) {
        $ts->search($c, { q => 'lapt', query_by => 'name', num_typos => 0, @prefix })->{found};
    };
    is($found->(prefix => \1), 500, 'prefix => \\1 is true');
    is($found->(prefix => \0), 0,   'prefix => \\0 is false');


    my %seen;
    is($ts->documents->export_each($c, sub ($doc) { $seen{ $doc->{id} } = $doc->{name} }), 500,
       'export_each counts every document');
    is(scalar keys %seen, 500, 'and hands over each one');
    is($seen{7}, "laptop 7 ni\x{f1}o", 'decoded');
    ## A list: sent as repeated keys the server kept the last field only, and
    ## refused a multi_search outright.
    $ts->documents->upsert($c, { id => 'x', name => 'altavoz' });
    is($ts->search($c, { q => 'altavoz', query_by => [qw(name name)] })->{found}, 1, 'a list in a GET');
    my $m = $ts->multi_search([ { collection => $c, q => 'altavoz', query_by => [qw(name name)], prefix => \1 } ]);
    is_deeply([ $ts->failed_searches($m) ], [], 'and in a multi_search body, with a boolean as text');
    is($m->{results}[0]{found}, 1, 'which finds it');
    my $long = $ts->search($c, { q => 'altavoz', query_by => [qw(name name)],
                                 filter_by => 'id:!=[' . join(',', 1 .. 1500) . ']' });
    is($long->{found}, 1, 'and in a search long enough to go by POST');
    $ts->collections->drop($c);
};

subtest 'API keys, and a scoped key derived without the server' => sub {
    my $k = $ts->keys->create({
        description => "${PREFIX}search only",
        actions     => ['documents:search'],
        collections => [$COLL],
    });
    ok(length $k->{value}, 'create returns the key in the clear, this once');
    ok(defined $k->{id}, 'and an id');
    ok((grep { $_->{id} == $k->{id} } @{ $ts->keys->list->{keys} }), 'listed (by prefix only)');

    ## The real test of scoped(): the server must accept a key we built here,
    ## locally, and honour the filter baked into it.
    my $scoped = $ts->keys->scoped($k->{value}, { filter_by => 'popularity:>20' });
    my $browser = Typesense::Client->new(url => $url, api_key => $scoped);
    my $r = $browser->search($COLL, { q => '*', query_by => 'name' });
    ok($r->{found} > 0, 'the derived key is accepted by the server');
    ok((!grep { $_->{document}{popularity} <= 20 } @{ $r->{hits} }),
       'and the embedded filter is enforced on every hit');

    ## Same key, no second client: the admin client borrows it per request.
    my $borrowed = $ts->search($COLL, { q => '*', query_by => 'name' },
                               headers => { 'X-TYPESENSE-API-KEY' => $scoped });
    ok((!grep { $_->{document}{popularity} <= 20 } @{ $borrowed->{hits} }),
       'a per-request scoped key is honoured, filter and all');

    $ts->keys->delete($k->{id});
    is_deeply($ts->keys->delete($k->{id}), { not_found => 1 }, 'deleting a gone key is not an error');
};

subtest 'errors carry the real server message' => sub {
    my $r = eval { $ts->collections->get('no_such_collection_here') };
    my $err = $@;
    isa_ok($err, 'Typesense::Client::Error');
    is($err->code, 404, 'code');
    ok($err->is_not_found, 'is_not_found');
    is($err->endpoint, 'GET /collections/no_such_collection_here', 'endpoint');

    eval { $ts->collections->create({ name => "${PREFIX}bad", fields => [ { name => 'x', type => 'nope' } ] }) };
    is($@->code, 400, 'a bad field type is a 400');
    ok(length $@->message, "with the server's own message: " . $@->message);

    my $soft = Typesense::Client->new(url => $url, api_key => $key, fail_open => 1);
    is($soft->collections->get('no_such_collection_here'), undef, 'fail_open returns undef');
    is($soft->last_error->code, 404, '... and stores the error');
};

done_testing();

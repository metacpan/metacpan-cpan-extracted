# PURPOSE: Verify what a client in production depends on: timeouts, retries,
#          booleans in the query string, broken responses, streamed exports
# LAYER:   unit (in-process Mojolicious server)
# COVERS:  Typesense::Client, Typesense::Client::Documents

use v5.38;
use warnings;
use Test::More;
use Mojolicious;
use Mojo::Server::Daemon;
use Mojo::IOLoop;
use Mojo::IOLoop::Server;
use Mojo::JSON qw(encode_json);

use Typesense::Client;

our ($hits, $query, $fail_times, $body) = (0, '', 0, '');

my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->any('/*rest' => sub ($c) {
    my $path = '/' . $c->stash('rest');
    $hits++;
    $query = $c->req->url->query->to_string;
    return $c->render(status => 503, json => { message => 'Not Ready or Lagging' })
        if $hits <= $fail_times;
    return $c->render(text => '<html>maintenance</html>') if $path =~ /html/;
    return $c->render(data => '')                         if $path =~ /empty/;
    return $c->render(status => 404, json => { message => 'Not Found' }) if $path =~ /ghost/;
    if ($path =~ /slow/) { $c->render_later; return }
    return $c->render(data => join "\n", map { '{"success":true}' } split /\n/, $c->req->body)
        if $path =~ m{/import$};
    if ($path =~ m{/export$}) {
        ## in 7-byte chunks, so that lines and UTF-8 characters are split
        my @chunks = unpack '(a7)*', $body;
        my $next; $next = sub ($c, @) {
            return $c->write_chunk('') unless @chunks;
            $c->write_chunk(shift @chunks, $next);
        };
        return $c->$next;
    }
    $c->render(json => { ok => 1, results => [ { found => 1 } ] });
});
my $daemon = Mojo::Server::Daemon->new(
    app => $app, listen => ['http://127.0.0.1'], silent => 1)->start;
my $url = 'http://127.0.0.1:' . $daemon->ports->[0];

sub client (%extra) {
    my $ua = sub { Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton)->request_timeout(5) };
    return Typesense::Client->new(url => $url, api_key => 'k', retry_delay => 0.01,
                                  ua => $ua->(), bulk_ua => $ua->(), %extra);
}
sub reset_server ($n = 0) { ($hits, $fail_times) = (0, $n) }
sub settle ($p) {
    my ($ok, $err);
    $p->then(sub ($r) { $ok = $r }, sub ($e) { $err = $e })->wait;
    return ($ok, $err);
}

subtest 'the agents wait as long as their timeout says' => sub {
    ## Mojo's own inactivity timeout (40 s) used to cut imports before
    ## bulk_timeout. The agents are private, so they are caught being built.
    my @built;
    no warnings qw(redefine once);
    my $new = Mojo::UserAgent->can('new');
    local *Mojo::UserAgent::new = sub { my $o = $new->(@_); push @built, $o; $o };
    Typesense::Client->new(url => $url, api_key => 'k', request_timeout => 3, bulk_timeout => 600);
    is_deeply([ map { [ $_->request_timeout, $_->inactivity_timeout ] } @built ],
              [ [ 3, 3 ], [ 600, 600 ] ], 'inactivity_timeout follows both');
};

subtest 'booleans in the query string' => sub {
    my $ts = client();
    $ts->search('c', { a => \1, b => \0, c => Mojo::JSON->true, d => Mojo::JSON->false,
                       e => (1 == 1), f => (1 == 2), g => 1, h => 0, i => 'true', j => undef });
    is($query, 'a=true&b=false&c=true&d=false&e=true&f=false&g=1&h=0&i=true',
       'booleans become true/false; numbers and strings stay');
};

subtest 'lists and mistakes in the parameters' => sub {
    my $ts = client();
    $ts->search('c', { query_by => [qw(name brand)], infix => [ 'off', \1, (1 == 1) ], q => 'x' });
    is($query, 'infix=off%2Ctrue%2Ctrue&q=x&query_by=name%2Cbrand', 'lists are joined with commas');

    for my $bad ([ 'a hash' => { brand => 'x' }, qr/'filter_by' .* not a HASH reference/ ],
                 [ 'a list of lists' => [ ['a'] ], qr/'filter_by' .* not a list of lists/ ]) {
        my ($why, $v, $re) = @$bad;
        $hits = 0;
        eval { client(fail_open => 1)->search('c', { q => 'x', filter_by => $v }) };
        like($@, $re, "$why dies, naming the parameter, even with fail_open");
        is($hits, 0, '... before any request');
    }
    my (undef, $err) = settle($ts->search_p('c', { filter_by => {} }));
    like($err, qr/HASH reference/, 'search_p rejects instead');
    (undef, $err) = settle($ts->multi_search_p([ { filter_by => {} } ]));
    like($err, qr/HASH reference/, 'and multi_search_p');
};

subtest 'a 200 that is not JSON is an error' => sub {
    my $ts = client();
    eval { $ts->search('html', { q => 'x' }) };
    isa_ok($@, 'Typesense::Client::Error');
    like($@->message, qr/not JSON/, 'it says so');
    is($@->code, 200, 'with the status it came with');
    is(client(fail_open => 1)->search('html', { q => 'x' }), undef, 'fail_open: undef, so a fallback runs');
    is_deeply($ts->request(POST => '/empty'), {}, 'an empty body is fine');
    eval { $ts->documents->export('html') };
    isa_ok($@, 'Typesense::Client::Error', 'an export that is not JSONL');
    like($@->message, qr/not JSON/, 'the same');
};

subtest 'retries' => sub {
    my $ts = client(retries => 2);

    reset_server(2);
    ok($ts->search('c', { q => 'x' }), 'a search survives two 503');
    is($hits, 3, 'with three attempts');

    reset_server(3);
    eval { $ts->search('c', { q => 'x' }) };
    is($@->code, 503, 'and gives up after that');
    is($hits, 3, 'no more attempts than asked');

    reset_server(1);
    eval { client()->search('c', { q => 'x' }) };
    is("$hits " . $@->code, '1 503', 'off by default');

    reset_server(1);
    eval { $ts->search('c', { q => 'x' }, retries => 0) };
    is($hits, 1, 'a call can turn them off');

    reset_server(1);
    ok($ts->multi_search([ { q => 'x' } ]), 'multi_search is a POST, but repeatable');

    reset_server(1);
    eval { $ts->documents->create('c', { name => 'x' }) };
    is("$hits " . $@->code, '1 503', 'creating a document is not');

    reset_server();
    eval { $ts->collections->get('ghost') };
    is($hits, 1, 'a 404 is an answer, not a failure');

    reset_server();
    my $quick = client(retries => 2,
        ua => Mojo::UserAgent->new(ioloop => Mojo::IOLoop->singleton)->request_timeout(0.2));
    eval { $quick->request(GET => '/slow') };
    is("$hits " . $@->code, '1 0', 'a timeout is not retried');

    my $down = client(retries => 2, url => 'http://127.0.0.1:' . Mojo::IOLoop::Server->generate_port);
    eval { $down->health };
    ok($@->is_connection_error, 'a refused connection fails after the retries');
    unlike($@->message, qr/ line \d+/, 'without our line number in the message');

    reset_server(2);
    my ($r) = settle($ts->search_p('c', { q => 'x' }));
    ok($r, 'promises retry too');
    is($hits, 3, 'the same number of times');
    reset_server(3);
    my (undef, $err) = settle($ts->search_p('c', { q => 'x' }));
    is("$hits " . $err->code, '3 503', 'and give up the same');
};

subtest 'retrying an import' => sub {
    my $d = client(retries => 1)->documents;
    my @docs = map { { id => "$_" } } 1 .. 4;

    reset_server(1);
    is($d->import_docs('c', \@docs, batch_size => 2)->{ok}, 4, 'documents with an id: retried');
    is($hits, 3, 'only the batch that failed');

    reset_server(1);
    my ($r) = settle($d->import_docs_p('c', \@docs, batch_size => 2));
    is($r->{ok}, 4, 'import_docs_p too');

    for my $case ([ 'without an id' => [ { name => 'x' } ] ],
                  [ 'action create' => \@docs, action => 'create' ]) {
        my ($why, $docs, @opt) = @$case;
        reset_server(1);
        eval { $d->import_docs('c', $docs, @opt) };
        is("$hits " . $@->code, '1 503', "$why: not retried, it could duplicate");
    }
};

subtest 'export_each' => sub {
    my $d = client()->documents;
    reset_server();
    my @docs = map { { id => "$_", name => "Altavoz ni\x{f1}o \x{20ac}$_" } } 1 .. 20;
    $body = join "\n", map { encode_json($_) } @docs;    # no newline at the end

    my @got;
    is($d->export_each('c', sub ($doc) { push @got, $doc }), 20, 'returns the count');
    is_deeply(\@got, \@docs, 'every document whole, however it was split');

    my @lines;
    $d->export_each('c', sub ($l) { push @lines, $l }, raw => 1, filter_by => 'x:1');
    is(join("\n", @lines), $body, 'raw => 1 gives the lines');
    is($query, 'filter_by=x%3A1', 'and the rest goes to Typesense');

    @got = ();
    my ($n) = settle($d->export_each_p('c', sub ($doc) { push @got, $doc }));
    is($n, 20, 'export_each_p: the count');
    is_deeply(\@got, \@docs, '... and the documents');

    my $calls = 0;
    eval { $d->export_each('c', sub ($doc) { $calls++; die "disk full\n" }) };
    is($@, "disk full\n", 'an exception of the callback comes out as it was');
    is($calls, 1, 'and it is not called again');
    my (undef, $err) = settle($d->export_each_p('c', sub ($doc) { die "disk full\n" }));
    is($err, "disk full\n", 'export_each_p rejects with it');

    eval { $d->export_each('ghost', sub { fail 'not called' }) };
    is($@->message, 'Not Found', 'an HTTP error keeps its message');

    $body = '';
    is($d->export_each('c', sub { fail 'not called' }), 0, 'an empty collection: 0');
    is(client(fail_open => 1)->documents->export_each('ghost', sub { }), undef, 'fail_open: undef');
    eval { $d->export_each('html', sub { fail 'not called' }) };
    like($@->message, qr/not JSON/, 'a line that is not JSON');
};

done_testing();

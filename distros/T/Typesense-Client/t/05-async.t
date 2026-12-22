use v5.38;
use Test::More;
use Mojolicious;
use Mojo::Server::Daemon;
use Mojo::IOLoop;
use Mojo::Promise;
use Typesense::Client;
my $app = Mojolicious->new;
$app->log->level('fatal');
$app->routes->any('/*rest' => sub ($c) {
    my $path = $c->req->url->path->to_string;
    return $c->render(status => 422, json => {message => 'bad'}) if $path eq '/bad';
    return $c->render(status => 503, json => {message => 'lagging'})
        if $path =~ m{/import$} && ($c->param('action') // '') eq 'fail';
    return $c->render(data => qq({"success":true}\n)) if $path =~ m{/import$};
    $c->render_later;
    Mojo::IOLoop->timer(0.02 => sub { $c->render(json => {ok => 1}) });
});
my $daemon = Mojo::Server::Daemon->new(app => $app, listen => ['http://127.0.0.1'], silent => 1)->start;
my %args = (url => 'http://127.0.0.1:' . $daemon->ports->[0], api_key => 'test', request_timeout => 5);
my $ts = Typesense::Client->new(%args);
my ($result, $error);
my $p = $ts->search_p('products', {q => '*', query_by => 'name'});
isa_ok($p, 'Mojo::Promise');
## Not asserted: that start_p leaves the loop untouched. Mojo::UserAgent itself
## runs one tick when it starts a request on a stopped loop, so that check
## depends on the Mojolicious version, not on this client.
ok(!defined $result, 'the result is not there before the promise settles');
$p->then(sub ($r) { $result = $r })->catch(sub ($e) { $error = $e })->wait;
is_deeply($result, {ok => 1}, 'search resolves');
ok(!defined $error, 'no rejection');
$ts->request_p(GET => '/bad')->catch(sub ($e) { $error = $e })->wait;
isa_ok($error, 'Typesense::Client::Error');
is($error->code, 422, 'HTTP error preserved');
my $open = Typesense::Client->new(%args, fail_open => 1);
$error = undef;
$open->request_p(GET => '/bad')->catch(sub ($e) { $error = $e })->wait;
is($error->code, 422, 'fail_open does not apply to promises: they reject');
is($open->last_error, undef, '... and leave last_error alone');
$ts->documents->import_docs_p('products', [{id => '1'}, {id => '2'}], batch_size => 1)->then(sub ($r) { $result = $r })->wait;
is_deeply($result, {total => 2, ok => 2, failed => 0, errors => []}, 'sequential bulk batches');
$error = undef;
$ts->documents->import_docs_p('products', [{id => '1'}], action => 'fail')
   ->catch(sub ($e) { $error = $e })->wait;
isa_ok($error, 'Typesense::Client::Error');
is_deeply($error->partial, {total => 1, ok => 0, failed => 0, errors => []},
          'a rejected batch carries the partial summary');
$error = undef;
$open->documents->import_docs_p('products', [{id => '1'}], action => 'fail')
     ->catch(sub ($e) { $error = $e })->wait;
is($error->partial->{total}, 1, 'the same with fail_open');

## Two failures in flight: each promise gets its own error.
my %seen;
Mojo::Promise->all(
    $open->request_p(GET => '/bad')->catch(sub ($e) { $seen{bad} = $e->code }),
    $open->documents->import_docs_p('products', [{id => '1'}], action => 'fail')
         ->catch(sub ($e) { $seen{import} = $e->code }),
    $open->request_p(GET => '/fine')->then(sub ($r) { $seen{fine} = $r->{ok} }),
)->wait;
is_deeply(\%seen, {bad => 422, import => 503, fine => 1}, 'concurrent errors do not mix');
done_testing;

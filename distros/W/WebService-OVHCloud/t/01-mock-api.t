use v5.38;

# Movable clock, installed before the modules are compiled
our $CLOCK;
BEGIN { $CLOCK = 0; *CORE::GLOBAL::time = sub :prototype() { CORE::time() + $main::CLOCK } }

use Test::More;
use Mojolicious::Lite -signatures;
use Mojo::UserAgent;
use Mojo::IOLoop::Server;
use Mojo::JSON qw(decode_json);
use Digest::SHA qw(sha1_hex);
use WebService::OVHCloud;

my ($AK, $AS, $CK) = ('appkey', 'appsecret', 'consumerkey');
my $SKEW = 1000;    # server clock ahead of ours
my @seen;
my $time_calls = 0;

app->log->level('fatal');

# Every signed route checks the signature the way OVH does.
under '/1.0' => sub ($c) {
    my $h = $c->req->headers;
    return 1 if $c->req->url->path eq '/1.0/auth/time';
    return 1 if $c->req->url->path eq '/1.0/auth/credential';
    my $url  = $c->req->url->to_abs->to_string;
    my $want = '$1$' . sha1_hex(join '+', $AS, $CK, $c->req->method, $url,
        $c->req->body, $h->header('X-Ovh-Timestamp'));
    if (($h->header('X-Ovh-Signature') // '') ne $want) {
        $c->render(status => 400, json => { class => 'Client::BadRequest', message => 'Invalid signature' });
        return undef;
    }
    push @seen, { method => $c->req->method, url => $url, body => $c->req->body };
    return 1;
};

get  '/auth/time' => sub ($c) { $time_calls++; $c->render(text => time + $SKEW) };
post '/auth/credential' => sub ($c) {
    $c->render(json => { consumerKey => 'newck', validationUrl => 'https://x/validate', state => 'pendingValidation' });
};
get '/me' => sub ($c) { $c->render(json => { nichandle => 'xx123-ovh' }) };
get '/domain' => sub ($c) { $c->render(json => ['example.com']) };
get '/domain/example.com/nameServer' => sub ($c) { $c->render(json => [1]) };
get '/domain/example.com/nameServer/1' => sub ($c) { $c->render(json => { id => 1, host => 'dns1.ovh.net' }) };
post '/domain/example.com/nameServers/update' => sub ($c) { $c->render(json => { id => 9 }) };
get '/domain/zone/example.com/record' => sub ($c) { $c->render(json => [ $c->param('fieldType') eq 'MX' ? (7) : () ]) };
get '/domain/zone/example.com/record/7' => sub ($c) { $c->render(json => { id => 7, fieldType => 'MX', target => '10 mx.example.com.' }) };
get '/domain/zone/example.com/export' => sub ($c) { $c->render(json => '$TTL 3600') };
get '/forbidden' => sub ($c) {
    $c->res->headers->header('X-Ovh-QueryID' => 'EU.q1');
    $c->render(status => 403, json => { class => 'Client::Forbidden', message => 'This call has not been granted' });
};

# Writes: the request itself is checked through @seen
put  '/domain/example.com' => sub ($c) { $c->render(json => $c->req->json) };
post '/domain/zone/example.com/import' => sub ($c) { $c->render(json => { id => 10 }) };
post '/domain/zone/example.com/refresh' => sub ($c) { $c->render(json => undef) };
post '/domain/zone/example.com/record' => sub ($c) { $c->render(json => { id => 8, %{ $c->req->json } }) };
put  '/domain/zone/example.com/record/8' => sub ($c) { $c->render(json => undef) };
del  '/domain/zone/example.com/record/8' => sub ($c) { $c->rendered(200) };

# Failures
my $ua = Mojo::UserAgent->new;
get '/error-array'  => sub ($c) { $c->render(status => 500, json => ['x']) };
get '/error-string' => sub ($c) { $c->render(status => 500, json => 'boom') };
get '/error-html'   => sub ($c) { $c->render(status => 502, text => '<html></html>') };
get '/missing'      => sub ($c) { $c->render(status => 404, json => { message => 'gone' }) };
# Blocking requests run on the user agent's own loop, not on the singleton
get '/drop'         => sub ($c) { $c->render_later; $ua->ioloop->remove($c->tx->connection) };

$ua->server->app(app);
my $base = $ua->server->url->to_string;
$base =~ s{/$}{};

my $ovh = WebService::OVHCloud->new(
    endpoint => "$base/1.0", application_key => $AK, application_secret => $AS,
    consumer_key => $CK, ua => $ua,
);

is $ovh->me->{nichandle}, 'xx123-ovh', 'signed GET /me';
cmp_ok abs($ovh->transport->time_delta - $SKEW), '<=', 2, 'clock delta synced';
is_deeply $ovh->domain->list, ['example.com'], 'domain list';
is $ovh->domain->name_servers('example.com')->[0]{host}, 'dns1.ovh.net', 'name servers';

$ovh->domain->update_name_servers('example.com', 'a.ns.cloudflare.com', 'b.ns.cloudflare.com');
like $seen[-1]{body}, qr/a\.ns\.cloudflare\.com.*b\.ns\.cloudflare\.com/, 'signed POST with body';

my $mx = $ovh->zone->records('example.com', fieldType => 'MX');
is $mx->[0]{target}, '10 mx.example.com.', 'records with query filter (signed with query string)';
like $seen[-2]{url}, qr/\?fieldType=MX$/, 'query string is part of the signed URL';
is $ovh->zone->export('example.com'), '$TTL 3600', 'zone export';

my $err = do { eval { $ovh->get('/forbidden') }; $@ };
isa_ok $err, 'WebService::OVHCloud::Error';
ok $err->is_forbidden, 'is_forbidden';
is $err->class, 'Client::Forbidden', 'error class';
like "$err", qr/HTTP 403 \[Client::Forbidden\].*QueryID EU\.q1/, 'stringifies';

eval { $ovh->request_credentials(access_rules => [ { method => 'GET', path => '' } ]) };
like $@, qr/without path/, 'rejects rule with empty path';

# Writes
sub sent_ok ($method, $path, $body, $name) {
    my $r = $seen[-1];
    is $r->{method}, $method, "$name: method";
    like $r->{url}, qr{/1\.0\Q$path\E$}, "$name: path";
    is_deeply length $r->{body} ? decode_json($r->{body}) : undef, $body, "$name: body";
}
my $rec = { fieldType => 'TXT', subDomain => 'www', target => "\x{f1}and\x{fa}", ttl => 60 };
is $ovh->zone->create_record('example.com', $rec)->{id}, 8, 'create_record result';
sent_ok POST => '/domain/zone/example.com/record', $rec, 'create_record';
is $ovh->zone->update_record('example.com', 8, { ttl => 300 }), undef, 'null response';
sent_ok PUT => '/domain/zone/example.com/record/8', { ttl => 300 }, 'update_record';
is $ovh->zone->delete_record('example.com', 8), undef, 'empty response';
sent_ok DELETE => '/domain/zone/example.com/record/8', undef, 'delete_record';
$ovh->zone->refresh('example.com');
sent_ok POST => '/domain/zone/example.com/refresh', undef, 'refresh';
$ovh->zone->import_zone('example.com', '$TTL 60');
sent_ok POST => '/domain/zone/example.com/import', { zoneFile => '$TTL 60' }, 'import_zone';
$ovh->domain->lock('example.com');
sent_ok PUT => '/domain/example.com', { transferLockStatus => 'locked' }, 'lock';
$ovh->domain->unlock('example.com');
sent_ok PUT => '/domain/example.com', { transferLockStatus => 'unlocked' }, 'unlock';
$ovh->domain->set_name_server_type('example.com', 'external');
sent_ok PUT => '/domain/example.com', { nameServerType => 'external' }, 'set_name_server_type';

# Every failed call throws an Error object
sub error_from ($code) { eval { $code->(); 1 } ? undef : $@ }
for my $case ([ '/error-array', 500 ], [ '/error-string', 500 ], [ '/error-html', 502 ], [ '/missing', 404 ]) {
    my ($path, $code) = @$case;
    my $e = error_from(sub { $ovh->get($path) });
    isa_ok $e, 'WebService::OVHCloud::Error', $path;
    is $e->code, $code, "$path: code";
    ok !$e->is_connection_error, "$path: not a connection error";
}
ok error_from(sub { $ovh->get('/missing') })->is_not_found, 'is_not_found';

my $down = WebService::OVHCloud->new(
    endpoint => 'http://127.0.0.1:' . Mojo::IOLoop::Server->generate_port . '/1.0',
    application_key => $AK, application_secret => $AS, consumer_key => $CK,
);
for my $case ([ 'dropped connection', $ovh, '/drop' ], [ 'refused connection', $down, '/me' ]) {
    my ($name, $client, $path) = @$case;
    my $e = error_from(sub { $client->get($path) });
    isa_ok $e, 'WebService::OVHCloud::Error', $name;
    ok $e->is_connection_error, "$name: is_connection_error";
    ok !$e->is_forbidden && !$e->is_not_found, "$name: no HTTP status";
    like "$e", qr/connection error: \S/, "$name: stringifies";
}

# Clock offset is cached, then refreshed once it is an hour old
is $time_calls, 1, 'time synced once';
$CLOCK = 3700;
$ovh->me;
is $time_calls, 2, 'time synced again after an hour';

my $cred = $ovh->request_credentials(access_rules => [ { method => 'GET', path => '/domain/*' } ]);
is $cred->{consumerKey}, 'newck', 'request_credentials';
is $ovh->transport->consumer_key, 'newck', 'consumer key stored in transport';

eval { WebService::OVHCloud->new(endpoint => 'nope', application_key => 'x') };
like $@, qr/unknown endpoint/, 'bad endpoint';

eval { WebService::OVHCloud->new(endpoint => $_, application_key => 'x') }, like $@, qr/must use https/, "rejects $_"
    for 'http://eu.api.ovh.com/1.0', 'http://localhost.example.com/1.0', 'http://127.0.0.1@example.com/1.0';

done_testing;

use strict;
use warnings;
use utf8;
use Test::More;
use Mojolicious;
use Mojo::Server::Daemon;
use Test::Mojo;
use PDL::ML::Gateway;

sub gateway {
  my (%vm) = @_;
  my $gw = PDL::ML::Gateway->new(api_keys => ['k']);
  $gw->add_node(name => 'big',   url => 'http://big',   models => ['coder'], ctx_tokens => 100_000);
  $gw->add_node(name => 'mid',   url => 'http://mid',   models => ['agent'], ctx_tokens => 16_000);
  $gw->add_node(name => 'small', url => 'http://small', models => ['fast'],  ctx_tokens => 16_000);
  $gw->add_virtual_model(
    name    => 'auto',
    default => 'agent',
    routes  => { code => 'coder', light => 'fast' },
    %vm,
  );
  return $gw;
}

sub ask {
  my ($gw, $texts, %body) = @_;
  my $now = delete $body{now} // 1000;
  my @msgs = map { { role => 'user', content => $_ } } ref($texts) ? @$texts : $texts;
  my ($model, $why) = $gw->resolve_virtual_model(
    model => 'auto', token => 'k', now => $now, body => { messages => \@msgs, %body });
  return "$model $why";
}

my @tools = (tools => [ { type => 'function', function => { name => 'read_file' } } ]);

subtest 'configuration' => sub {
  my $gw = PDL::ML::Gateway->new;
  ok(!eval { $gw->add_virtual_model(name => 'auto'); 1 }, 'default is required');
  ok(!eval { $gw->add_virtual_model(name => 'a', default => 'b', rout => {}); 1 }, 'unknown option rejected');
  like($@, qr/unknown virtual model option: rout/, 'names the unknown option');
  my @none = $gw->resolve_virtual_model(model => 'coder', body => {});
  is(scalar(@none), 0, 'real models are left alone');
  is(gateway()->list_models->{data}[0]{id}, 'auto', 'listed as a model');
};

subtest 'routing by content' => sub {
  my $gw = gateway();
  is(ask($gw, 'Refactor this Perl subroutine'), 'coder heuristic:code', 'code goes to coder');
  is(ask($gw, 'Tell me a story'), 'fast light', 'small request without tools goes to fast');
  is(ask($gw, 'Tell me a story', @tools), 'agent default', 'tools rule out the light route');
  is(ask($gw, 'x' x 9_000), 'agent default', 'longer text is not light');
  is(ask($gw, 'naïve café ☕'), 'fast light', 'non-ASCII text is handled');
  is(ask($gw, []), 'fast light', 'no user message is handled');
};

subtest 'context size' => sub {
  my $gw = gateway(sticky_ttl => 0);
  is(ask($gw, 'x' x 60_000), 'coder fallback:default', 'too big for agent moves to coder');
  my @big_tools = (tools => [ { type => 'function', function => { name => 'f', description => 'd' x 60_000 } } ]);
  is(ask($gw, 'hello', @big_tools), 'coder fallback:default', 'tool definitions count towards size');
  is(ask($gw, 'x' x 600_000), 'agent no_fit', 'nothing fits, default reports it');
  is(ask($gw, 'x' x 9_000, max_tokens => 1_000_000), 'agent default', 'a huge max_tokens does not rule everything out');
  is(ask($gw, 'x' x 9_000, max_tokens => 'lots'), 'agent default', 'a bad max_tokens is ignored');
};

subtest 'unhealthy nodes' => sub {
  my $gw = gateway(sticky_ttl => 0);
  ($gw->nodes)[0]{healthy} = 0;
  is(ask($gw, 'Debug this function'), 'agent fallback:heuristic:code', 'coder down falls back to default');
  $_->{healthy} = 0 for $gw->nodes;
  is(ask($gw, 'hello'), 'agent no_fit', 'all down');
};

subtest 'conversations stay on one model' => sub {
  my $gw = gateway();
  is(ask($gw, 'Debug this function', @tools), 'coder heuristic:code', 'starts on coder');
  is(ask($gw, [ 'Debug this function', 'thanks!' ], @tools), 'coder sticky', 'stays on coder');
  is(ask($gw, [ 'Debug this function', 'thanks!' ], @tools, now => 9000), 'agent default', 'forgotten after the ttl');

  is(ask($gw, 'hi there', @tools), 'agent default', 'starts on default');
  is(ask($gw, [ 'hi there', 'now fix my python' ], @tools), 'coder heuristic:code', 'moves up when code appears');
  is(ask($gw, [ 'hi there', 'now fix my python', 'ok' ], @tools), 'coder sticky', 'then stays');

  is(ask($gw, 'grow', @tools), 'agent default', 'starts small');
  is(ask($gw, [ 'grow', 'x' x 60_000 ], @tools), 'coder fallback:sticky', 'moves when it outgrows the model');
  is(ask($gw, [ 'grow', 'ok' ], @tools), 'coder sticky', 'and does not move back');

  my $vm = $gw->{virtual_models}{auto};
  ask($gw, "chat $_", now => $_) for 1 .. 1200;
  cmp_ok(scalar(keys %{ $vm->{_sticky} }), '<=', 1000, 'memory is bounded');
};

subtest 'one node of a model has a smaller context' => sub {
  my $gw = PDL::ML::Gateway->new;
  $gw->add_node(name => 'near', url => 'http://a', models => ['m'], priority => 1, ctx_tokens => 5_000);
  $gw->add_node(name => 'far',  url => 'http://b', models => ['m'], priority => 2, ctx_tokens => 90_000);
  $gw->add_virtual_model(name => 'auto', default => 'm');
  my $body = { messages => [ { role => 'user', content => 'x' x 60_000 } ] };
  my ($m, undef, $need) = $gw->resolve_virtual_model(model => 'auto', body => $body);
  my ($node) = $gw->resolve_route(model => $m, body => $body, min_ctx => $need);
  is($node->{name}, 'far', 'the node that fits is chosen over the preferred one');
};

subtest 'over HTTP' => sub {
  my $backend = Mojolicious->new;
  $backend->log->level('fatal');
  $backend->routes->post('/v1/chat/completions' => sub {
    my ($c) = @_;
    my $in = $c->req->json;
    return $c->render(data => qq(data: {"model":"$in->{model}"}\n\ndata: [DONE]\n\n), format => 'txt') if $in->{stream};
    $c->render(json => { model => $in->{model}, choices => [ { message => { content => 'hi' }, finish_reason => 'stop' } ] });
  });
  my $daemon = Mojo::Server::Daemon->new(app => $backend, listen => ['http://127.0.0.1'], silent => 1);
  $daemon->start;
  my $url = 'http://127.0.0.1:' . $daemon->ports->[0];

  my $gw = gateway();
  $_->{url} = $url for $gw->nodes;
  my $app = $gw->build_mojo_app;
  $app->log->level('fatal');
  my $t    = Test::Mojo->new($app);
  my $auth = { Authorization => 'Bearer k' };
  my $req  = { model => 'auto', messages => [ { role => 'user', content => 'Write a SQL query' } ] };

  $t->post_ok('/v1/chat/completions' => json => $req)->status_is(401);
  $t->post_ok('/v1/chat/completions' => $auth => json => $req)->status_is(200)
    ->json_is('/model' => 'coder', 'backend is asked for the real model')
    ->header_is('X-PDL-ML-Routed-Model' => 'coder')
    ->header_is('X-PDL-ML-Route-Reason' => 'heuristic:code');
  $t->post_ok('/v1/chat/completions' => $auth => json => { %$req, stream => \1 })->status_is(200)
    ->content_like(qr/"model":"coder"/, 'streaming works')
    ->header_is('X-PDL-ML-Routed-Model' => 'coder');
  $t->post_ok('/v1/chat/completions' => $auth => json => { %$req, model => 'fast' })->status_is(200)
    ->json_is('/model' => 'fast', 'an explicit model is respected')
    ->header_is('X-PDL-ML-Routed-Model' => undef);
  $t->post_ok('/v1beta/models/auto:generateContent' => $auth => json =>
      { contents => [ { role => 'user', parts => [ { text => 'Write a SQL query' } ] } ] })->status_is(200)
    ->header_is('X-PDL-ML-Routed-Model' => 'coder', 'Gemini endpoint routes too');
  $t->post_ok('/v1/embeddings' => $auth => json => { model => 'auto', input => 'x' })->status_is(503);
};

done_testing;

use strict;
use warnings;
use Test::More;
use Mojolicious;
use Mojo::Promise;
use Mojo::Server::Daemon;
use Test::Mojo;
use PDL::ML::Gateway;

subtest 'weights and shadow validation' => sub {
  my $gw = PDL::ML::Gateway->new(seed => 42);
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => {}); 1 },
    'empty weights hash rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => []); 1 },
    'non-hash weights rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => { a => 0 }); 1 },
    'zero weight rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => { a => -1 }); 1 },
    'negative weight rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => { a => 'nan' }); 1 },
    'NaN weight rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', weights => { a => 9**9**9 }); 1 },
    'Inf weight rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', shadow => ''); 1 },
    'empty shadow rejected');
  ok(!eval { $gw->add_virtual_model(name => 'v', default => 'a', shadow => []); 1 },
    'non-string shadow rejected');

  my %w = (a => 90, b => 10);
  my $vm = $gw->add_virtual_model(name => 'v', default => 'a', weights => \%w, shadow => 's');
  $w{a} = 1;
  is($vm->{weights}{a}, 90, 'weights shallow-copied on registration');
  is($vm->{shadow}, 's', 'shadow stored');
};

subtest 'deterministic sticky_key and PRNG weighted selection' => sub {
  my $make_gw = sub {
    my $gw = PDL::ML::Gateway->new(seed => 12345);
    $gw->add_node(name => 'n1', url => 'http://n1', models => ['stable'], ctx_tokens => 16_000);
    $gw->add_node(name => 'n2', url => 'http://n2', models => ['canary'], ctx_tokens => 16_000);
    $gw->add_node(name => 'n3', url => 'http://n3', models => ['coder'],  ctx_tokens => 16_000);
    $gw->add_virtual_model(
      name       => 'auto',
      default    => 'stable',
      routes     => { code => 'coder' },
      weights    => { stable => 80, canary => 20 },
      shadow     => 'canary',
      sticky_ttl => 0,
    );
    return $gw;
  };

  my $gw1 = $make_gw->();
  my $gw2 = $make_gw->();

  # Explicit route takes precedence over weights.
  my $code_res = $gw1->resolve_virtual_model_ex(
    model => 'auto',
    body  => { messages => [ { role => 'user', content => 'Refactor this Perl subroutine' } ] },
  );
  is($code_res->{model}, 'coder', 'explicit route beats weights');
  is($code_res->{shadow}, 'canary', 'shadow preserved on explicit route');

  # Backward-compatible 3-value return preserved.
  my @tri = $gw1->resolve_virtual_model(
    model      => 'auto',
    body       => {},
    sticky_key => 'user-42',
  );
  is(scalar(@tri), 3, 'resolve_virtual_model returns 3 values');
  my $non = $gw1->resolve_virtual_model_ex(model => 'stable', body => {});
  is($non, undef, 'resolve_virtual_model_ex returns undef for non-virtual model');

  # Deterministic sticky_key works even when body has no user messages.
  my $r1 = $gw1->resolve_virtual_model_ex(model => 'auto', body => {}, sticky_key => 'session-abc');
  my $r2 = $gw2->resolve_virtual_model_ex(model => 'auto', body => {}, sticky_key => 'session-abc');
  is($r1->{model}, $r2->{model}, 'sticky_key selection is deterministic across instances');
  is($r1->{why}, 'canary', 'weighted selection reason is canary');

  # Per-instance PRNG with same seed produces identical unkeyed sequence.
  my @seq1 = map { $gw1->resolve_virtual_model_ex(model => 'auto', body => {})->{model} } 1 .. 50;
  my @seq2 = map { $gw2->resolve_virtual_model_ex(model => 'auto', body => {})->{model} } 1 .. 50;
  is_deeply(\@seq1, \@seq2, 'unkeyed PRNG selection is deterministic for same seed');
  my %seen = map { $_ => 1 } @seq1;
  ok($seen{stable} && $seen{canary}, 'both weighted targets selected over 50 draws');
};

subtest 'weighted failover and sticky refresh' => sub {
  my $gw = PDL::ML::Gateway->new(seed => 7);
  my $n_a = $gw->add_node(name => 'a', url => 'http://a', models => ['a'], ctx_tokens => 16_000);
  my $n_b = $gw->add_node(name => 'b', url => 'http://b', models => ['b'], ctx_tokens => 16_000);
  my $n_d = $gw->add_node(name => 'd', url => 'http://d', models => ['d'], ctx_tokens => 16_000);
  $gw->add_virtual_model(
    name       => 'v',
    default    => 'd',
    weights    => { a => 50, b => 50 },
    sticky_ttl => 3600,
  );

  my $first = $gw->resolve_virtual_model_ex(model => 'v', body => {}, sticky_key => 'k1', now => 100);
  my $pinned = $first->{model};
  my $second = $gw->resolve_virtual_model_ex(model => 'v', body => {}, sticky_key => 'k1', now => 200);
  is($second->{model}, $pinned, 'sticky_ttl pins canary choice');
  is($second->{why}, 'sticky', 'pinned choice reports sticky');

  # Fail the pinned node -> fail over to the other healthy weighted target.
  ($pinned eq 'a' ? $n_a : $n_b)->{healthy} = 0;
  my $other = $pinned eq 'a' ? 'b' : 'a';
  my $failover = $gw->resolve_virtual_model_ex(model => 'v', body => {}, sticky_key => 'k1', now => 300);
  is($failover->{model}, $other, 'fails over to remaining healthy weighted target');
  is($failover->{why}, 'fallback:sticky', 'failover from sticky reports fallback:sticky');

  # Fail all weighted nodes -> fall back to default.
  $n_a->{healthy} = 0;
  $n_b->{healthy} = 0;
  my $def = $gw->resolve_virtual_model_ex(model => 'v', body => {}, sticky_key => 'k1', now => 400);
  is($def->{model}, 'd', 'falls back to default when all weighted targets unhealthy');

  # Fail default too -> no_fit.
  $n_d->{healthy} = 0;
  my $nofit = $gw->resolve_virtual_model_ex(model => 'v', body => {}, sticky_key => 'k1', now => 500);
  is($nofit->{why}, 'no_fit', 'reports no_fit when all targets unhealthy');
};

subtest 'shadow mirroring, deep copy, stream skip, and inflight cap' => sub {
  my $backend = Mojolicious->new;
  $backend->log->level('fatal');
  $backend->routes->post('/v1/chat/completions' => sub {
    my ($c) = @_;
    my $in = $c->req->json;
    return $c->render(data => qq(data: {"model":"$in->{model}"}\n\ndata: [DONE]\n\n), format => 'txt') if $in->{stream};
    $c->render(json => { model => $in->{model}, choices => [ { message => { content => 'ok' }, finish_reason => 'stop' } ] });
  });
  my $daemon = Mojo::Server::Daemon->new(app => $backend, listen => ['http://127.0.0.1'], silent => 1);
  $daemon->start;
  my $url = 'http://127.0.0.1:' . $daemon->ports->[0];

  my @shadows;
  my $gw = PDL::ML::Gateway->new(
    api_keys          => ['k'],
    seed              => 99,
    shadow_dispatcher => sub {
      my ($shadow_model, $req) = @_;
      push @shadows, [ $shadow_model, $req ];
      $req->{mutated_by_shadow} = 1;
    },
  );
  $gw->add_node(name => 'p', url => $url, models => ['primary'], ctx_tokens => 16_000);
  $gw->add_node(name => 's', url => $url, models => ['shadow_m'], ctx_tokens => 16_000);
  $gw->add_virtual_model(
    name    => 'v',
    default => 'primary',
    weights => { primary => 100 },
    shadow  => 'shadow_m',
  );

  my $app = $gw->build_mojo_app;
  $app->log->level('fatal');
  my $t    = Test::Mojo->new($app);
  my $auth = { Authorization => 'Bearer k' };

  # OpenAI non-streaming mirrors to shadow.
  $t->post_ok('/v1/chat/completions' => $auth => json => {
    model    => 'v',
    messages => [ { role => 'user', content => 'hello' } ],
  })->status_is(200)->json_is('/model' => 'primary');
  is(scalar(@shadows), 1, 'shadow dispatched for OpenAI request');
  is($shadows[0][0], 'shadow_m', 'shadow model passed to dispatcher');
  is($shadows[0][1]{model}, 'shadow_m', 'shadow payload model rewritten');

  # Streaming skips shadow.
  $t->post_ok('/v1/chat/completions' => $auth => json => {
    model    => 'v',
    stream   => \1,
    messages => [ { role => 'user', content => 'hello' } ],
  })->status_is(200);
  is(scalar(@shadows), 1, 'shadow skipped for streaming request');

  # Gemini non-streaming converts via gemini_to_openai_request.
  $t->post_ok('/v1beta/models/v:generateContent' => $auth => json => {
    contents => [ { role => 'user', parts => [ { text => 'hi gemini' } ] } ],
  })->status_is(200);
  is(scalar(@shadows), 2, 'shadow dispatched for Gemini request');
  is($shadows[1][1]{model}, 'shadow_m', 'Gemini shadow payload converted with shadow model');
  is($shadows[1][1]{messages}[0]{content}, 'hi gemini', 'Gemini shadow payload has OpenAI messages');

  # Prometheus metrics include canary and shadow counters.
  my $metrics = $gw->prometheus_metrics;
  like($metrics, qr/pdl_ml_gateway_canary_requests_total\s+[1-9]/, 'canary counter incremented');
  like($metrics, qr/pdl_ml_gateway_shadow_requests_total\s+2/, 'shadow counter incremented');
  like($metrics, qr/pdl_ml_gateway_shadow_dropped_total\s+0/, 'shadow dropped counter present');

  # In-flight cap drops excess shadow requests and decrements in finally.
  my @pending;
  my $gw_cap = PDL::ML::Gateway->new(
    api_keys            => ['k'],
    max_shadow_inflight => 1,
    shadow_dispatcher   => sub {
      my $p = Mojo::Promise->new;
      push @pending, $p;
      return $p;
    },
  );
  $gw_cap->add_node(name => 'p', url => $url, models => ['primary'], ctx_tokens => 16_000);
  $gw_cap->add_virtual_model(name => 'v', default => 'primary', shadow => 'shadow_m');
  my $app_cap = $gw_cap->build_mojo_app;
  $app_cap->log->level('fatal');
  my $t_cap = Test::Mojo->new($app_cap);

  $t_cap->post_ok('/v1/chat/completions' => $auth => json => {
    model => 'v', messages => [ { role => 'user', content => 'one' } ],
  })->status_is(200);
  $t_cap->post_ok('/v1/chat/completions' => $auth => json => {
    model => 'v', messages => [ { role => 'user', content => 'two' } ],
  })->status_is(200);
  is(scalar(@pending), 1, 'second shadow dropped when inflight cap reached');
  like($gw_cap->prometheus_metrics, qr/pdl_ml_gateway_shadow_dropped_total\s+1/, 'dropped counter incremented');
  $pending[0]->resolve;
  $pending[0]->wait;
  is($gw_cap->{_shadow_inflight}, 0, 'inflight decremented in finally');
};

done_testing;

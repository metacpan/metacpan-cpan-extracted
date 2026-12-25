use strict;
use warnings;
use utf8;
use JSON::PP ();
use PDL::LiteF;
use Test::More;
use PDL::ML::Serve;
use PDL::ML::Serve::Adapter::Gemini;
use PDL::ML::Serve::Adapter::OpenAI;
use PDL::ML::Serve::LogitProcessor;
use PDL::ML::Serve::MemoryGuard;
use PDL::ML::Serve::Schema;

subtest 'PDL::ML::Serve::Schema validation, SV types, booleans, Gemini OpenAPI, max_depth' => sub {
  my $s = PDL::ML::Serve::Schema->new(
    schema => {
      type       => 'OBJECT',
      required   => [ 'label', 'score', 'ok' ],
      properties => {
        label => { type => 'STRING', enum => [ 'pos', 'neg' ], minLength => 3, maxLength => 3 },
        score => { type => 'NUMBER', minimum => 0, maximum => 1 },
        ok    => { type => 'BOOLEAN' },
        note  => { type => 'STRING', nullable => JSON::PP::true },
      },
      additionalProperties => JSON::PP::false,
    },
  );

  my $good = JSON::PP->new->utf8(0)->decode('{"label":"pos","score":0.92,"ok":true,"note":null}');
  my ($ok, $err) = $s->validate($good);
  ok($ok, 'valid JSON passes schema') or diag($err);

  my $str_num = JSON::PP->new->utf8(0)->decode('{"label":"pos","score":"0.92","ok":true}');
  my ($ok2, $err2) = $s->validate($str_num);
  ok(!$ok2, 'quoted number string rejected for number type');

  my $bool_num = JSON::PP->new->utf8(0)->decode('{"label":"pos","score":1,"ok":1}');
  my ($ok3, $err3) = $s->validate($bool_num);
  ok(!$ok3, 'integer 1 rejected for boolean type');

  my $extra = JSON::PP->new->utf8(0)->decode('{"label":"pos","score":0.5,"ok":false,"extra":1}');
  my ($ok4, $err4) = $s->validate($extra);
  ok(!$ok4, 'additionalProperties => false rejects extra keys');
  like($err4, qr/additional property 'extra'/, 'error reports offending key');

  my $deep_ok = eval {
    my $deep = { type => 'object', properties => { a => { type => 'object', properties => { b => { type => 'string' } } } } };
    PDL::ML::Serve::Schema->new(schema => $deep, max_depth => 1);
    1;
  };
  ok(!$deep_ok, 'schema exceeding max_depth croaks');
};

subtest 'Adapter::OpenAI and Adapter::Gemini request_to_internal, SSE, format_error' => sub {
  my $oa = PDL::ML::Serve::Adapter::OpenAI->new(model => 'm1');
  my ($msgs, $opts) = $oa->request_to_internal({
    model           => 'm1',
    messages        => [ { role => 'user', content => 'hi' } ],
    stream          => 1,
    response_format => {
      type        => 'json_schema',
      json_schema => { name => 'out', strict => 1, schema => { type => 'object' } },
    },
  });
  is($opts->{response_format}{mode}, 'json_schema', 'OpenAI parsed json_schema');
  is($opts->{stream}, 1, 'OpenAI parsed stream flag');

  my $chunk = $oa->internal_to_stream_chunk('hi', undef, 1);
  my $sse   = $oa->format_sse_chunk($chunk, 1);
  like($sse, qr/\A data: \s+ \{.*\} \n\n data: \s+ \[DONE\] \n\n \z/xs, 'OpenAI SSE framing');

  my $oa_err = $oa->format_error(422, 'schema mismatch', 'validation_error');
  is($oa_err->{error}{code}, 422, 'OpenAI error envelope code');

  my $gem = PDL::ML::Serve::Adapter::Gemini->new;
  my ($gp, $go) = $gem->request_to_internal({
    contents         => [ { role => 'user', parts => [ { text => 'hi' } ] } ],
    generationConfig => { responseSchema => { type => 'OBJECT', nullable => JSON::PP::true } },
  });
  is_deeply($go->{response_format}{schema}{type}, [ 'object', 'null' ], 'Gemini normalized OpenAPI type + nullable');
  my $gem_err = $gem->format_error(429, 'busy');
  is($gem_err->{error}{status}, 'RESOURCE_EXHAUSTED', 'Gemini 429 error envelope');
};

subtest 'admit(), MemoryGuard, Retry-After, draining, and observability' => sub {
  my $guard = PDL::ML::Serve::MemoryGuard->new(min_avail_kb => 500_000, max_swap_pct => 80);
  my $srv   = PDL::ML::Serve->new(num_blocks => 16, max_waiting => 1, memory_guard => $guard, tokens_per_sec => 16);

  my $a1 = $srv->admit({}, { meminfo => { MemAvailable => 1_000_000, SwapTotal => 100, SwapFree => 100 } });
  ok($a1->{ok}, 'admitted under normal load');

  my $a_mem = $srv->admit({}, { meminfo => { MemAvailable => 100_000, SwapTotal => 100, SwapFree => 100 } });
  is($a_mem->{status}, 429, 'low memory returns 429');
  ok($a_mem->{headers}{'Retry-After'} >= 1, '429 includes numeric Retry-After');

  my $a_stream = $srv->admit({}, { stream => 1, max_schema_retries => 2 });
  is($a_stream->{status}, 400, 'stream + max_schema_retries without LogitProcessor returns 400');

  $srv->set_draining(1);
  my $a_drain = $srv->admit({});
  is($a_drain->{status}, 503, 'draining server returns 503');
  is($srv->readiness_status({ MemAvailable => 1_000_000, SwapTotal => 100, SwapFree => 100 })->{ready}, 0, 'readiness false while draining');
  like($srv->metrics_prometheus, qr/serve_http_429_total 1\nserve_http_503_total 1/, 'Prometheus metrics track 429/503');
};

subtest 'LogitProcessor and -Inf/NaN-safe sample_logits' => sub {
  my $logits = pdl(float, [ 10.0, 1.0, 2.0 ]);
  my $ban    = PDL::ML::Serve::LogitProcessor::TokenBanlist->new(banned_ids => [ 0 ]);
  my $tok    = PDL::ML::Serve->sample_logits($logits, temperature => 0, logit_processor => $ban);
  is($tok, 2, 'greedy sampling skips banned token 0 and picks token 2');

  my $ban_all = PDL::ML::Serve::LogitProcessor::TokenBanlist->new(banned_ids => [ 0, 1, 2 ]);
  my $ok_all  = eval { PDL::ML::Serve->sample_logits($logits, temperature => 1.0, logit_processor => $ban_all); 1 };
  ok(!$ok_all, 'all-masked logits fail closed instead of returning NaN/disallowed token');
};

subtest 'cancel(), atomic allocate_blocks(), and LRU multi-block prefix cache' => sub {
  my $srv = PDL::ML::Serve->new(num_blocks => 4, block_size => 2, max_batch_size => 2);
  my $prompt = [ 10, 11, 12, 13, 14 ];    # 2 full blocks ([10,11], [12,13]) + 1 partial

  my $t1 = $srv->allocate_blocks('r1', 6, $prompt);
  is(scalar(@{$t1}), 3, 'r1 allocated 3 blocks');

  # r2 needs 3 blocks (2 shared + 1 fresh), only 1 free -> succeeds
  my $t2 = $srv->allocate_blocks('r2', 6, $prompt);
  is(scalar(@{$t2}), 3, 'r2 shared 2 full prefix blocks');
  is($t2->[0], $t1->[0], 'block 0 shared');
  is($t2->[1], $t1->[1], 'block 1 shared');

  # r3 needs 3 blocks (2 shared + 1 fresh), 0 free -> fails atomically without leaking ref_counts
  my $t3 = $srv->allocate_blocks('r3', 6, $prompt);
  ok(!defined($t3), 'r3 admission fails when no free blocks remain');
  is($srv->{ref_counts}{ $t1->[0] }, 2, 'failed admission did not leak ref_count on block 0');

  # Free r1 and r2 -> cached blocks move to LRU pool (still reusable sequentially!)
  $srv->free_request('r1');
  $srv->free_request('r2');
  is($srv->free_block_count, 4, 'all 4 blocks available (free + evictable LRU)');
  my $t4 = $srv->allocate_blocks('r4', 6, $prompt);
  is($t4->[0], $t1->[0], 'sequential request reused block 0 from LRU prefix cache');
  is($t4->[1], $t1->[1], 'sequential request reused block 1 from LRU prefix cache');
  $srv->free_request('r4');

  # Test cancel() on waiting and running requests
  $srv->enqueue(id => 'c1', prompt_tokens => [ 1, 2 ], max_new_tokens => 4);
  $srv->enqueue(id => 'c2', prompt_tokens => [ 3, 4 ], max_new_tokens => 4);
  $srv->enqueue(id => 'c3', prompt_tokens => [ 5, 6 ], max_new_tokens => 4);
  ok($srv->cancel('c3'), 'cancelled waiting request c3');
  $srv->step(sub { return 99; });
  ok($srv->cancel('c1'), 'marked running request c1 cancelled');
  $srv->step(sub { return 99; });
  is(scalar(@{ $srv->{cancelled} }), 2, 'both c3 (waiting) and c1 (running) recorded as cancelled');
};

done_testing;

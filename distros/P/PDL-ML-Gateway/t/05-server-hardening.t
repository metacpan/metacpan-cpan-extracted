use strict;
use warnings;
use Test::More;
use PDL::ML::Gateway;
use PDL::ML::Gateway::GeminiAdapter;

subtest 'Bearer token authentication' => sub {
  my $gw = PDL::ML::Gateway->new(api_keys => ['tok-alpha', 'tok-beta']);
  my ($ok, $who) = $gw->authenticate('Bearer tok-alpha');
  ok($ok, 'valid bearer token accepted');
  is($who, 'tok-alpha', 'returns matched token');

  ($ok, $who) = $gw->authenticate('Bearer wrong');
  ok(!$ok, 'invalid bearer token rejected');

  ($ok, $who) = $gw->authenticate(undef);
  ok(!$ok, 'missing Authorization header rejected when api_keys configured');

  ($ok, $who) = $gw->authenticate(undef, 'tok-beta');
  ok($ok, 'x-goog-api-key header accepted');
  is($who, 'tok-beta', 'returns matched x-goog-api-key');

  my $closed = PDL::ML::Gateway->new;
  ($ok, $who) = $closed->authenticate(undef);
  ok(!$ok, 'empty api_keys fails closed by default');
};

subtest 'Rate limiting and daily cloud budget' => sub {
  my $gw = PDL::ML::Gateway->new(
    rate_limit_rpm   => 2,
    daily_budget_usd => 5.00,
    budget_models    => { cloud => 1 },
  );
  ok($gw->check_rate_limit('k1', 1000), 'request 1 within RPM');
  ok($gw->check_rate_limit('k1', 1010), 'request 2 within RPM');
  ok(!$gw->check_rate_limit('k1', 1020), 'request 3 exceeds RPM');
  ok($gw->check_rate_limit('k1', 1065), 'window slides after 60s');

  ok($gw->check_budget('cloud', 1000), 'cloud under daily budget');
  $gw->record_spend(5.01, 1000);
  ok(!$gw->check_budget('cloud', 1000), 'cloud blocked once daily budget exceeded');
  ok($gw->check_budget('heavy', 1000), 'local heavy alias unaffected by cloud budget');
};

subtest 'GeminiAdapter translation' => sub {
  my $ad = PDL::ML::Gateway::GeminiAdapter->new;
  my $oai = $ad->gemini_to_openai_request({
    systemInstruction => { parts => [ { text => 'Be concise.' } ] },
    contents => [
      { role => 'USER',  parts => [ { text => 'Hello' } ] },
      { role => 'MODEL', parts => [ { text => 'Hi' } ] },
    ],
    generationConfig => { maxOutputTokens => 128, temperature => 0.2 },
  }, 'coder');

  is($oai->{model}, 'coder', 'model preserved');
  is($oai->{max_tokens}, 128, 'maxOutputTokens mapped to max_tokens');
  is(scalar(@{ $oai->{messages} }), 3, 'systemInstruction prepended to messages');
  is($oai->{messages}[0]{role}, 'system', 'system role set');
  is($oai->{messages}[1]{role}, 'user', 'USER normalized to user');
  is($oai->{messages}[2]{role}, 'assistant', 'MODEL normalized to assistant');

  my $gem = $ad->openai_to_gemini_response({
    choices => [ { message => { content => 'Done' }, finish_reason => 'stop' } ],
    usage   => { prompt_tokens => 10, completion_tokens => 2, total_tokens => 12 },
  });
  is($gem->{candidates}[0]{content}{parts}[0]{text}, 'Done', 'response text mapped');
  is($gem->{usageMetadata}{totalTokenCount}, 12, 'usageMetadata mapped');
};

subtest 'Automatic escalation to cloud' => sub {
  my $gw = PDL::ML::Gateway->new(
    daily_budget_usd              => 5.00,
    escalation_model              => 'cloud',
    escalation_char_threshold     => 100,
    escalate_on_local_unavailable => 1,
  );
  my $local = $gw->add_node(name => 'thor',  url => 'http://thor:8000',  models => ['agent'], priority => 1);
  my $cloud = $gw->add_node(name => 'neon',  url => 'http://neon:8000',  models => ['cloud'], priority => 10);

  my ($n, $esc, $why) = $gw->resolve_route(
    model => 'agent',
    body  => { messages => [ { role => 'user', content => 'short prompt' } ] },
    now   => 1000,
  );
  is($n->{name}, 'thor', 'short prompt stays local');
  ok(!$esc, 'not escalated');
  is($why, 'local', 'reason is local');

  ($n, $esc, $why) = $gw->resolve_route(
    model => 'agent',
    body  => { messages => [ { role => 'user', content => ('x' x 150) } ] },
    now   => 1000,
  );
  is($n->{name}, 'neon', 'long prompt escalates to cloud');
  ok($esc, 'escalated flag set');
  is($why, 'context_threshold', 'reason is context_threshold');

  $gw->record_spend(5.50, 1000);
  ($n, $esc, $why) = $gw->resolve_route(
    model => 'agent',
    body  => { messages => [ { role => 'user', content => ('x' x 150) } ] },
    now   => 1000,
  );
  is($n->{name}, 'thor', 'falls back to local when cloud daily budget exhausted');
  ok(!$esc, 'not escalated when over budget');

  $gw->record_spend(0, 100000); # next UTC day resets budget
  $local->{healthy} = 0;
  ($n, $esc, $why) = $gw->resolve_route(
    model => 'agent',
    body  => { messages => [ { role => 'user', content => 'short prompt' } ] },
    now   => 100000,
  );
  is($n->{name}, 'neon', 'escalates to cloud when local node unhealthy');
  ok($esc, 'escalated flag set on local_unavailable');
  is($why, 'local_unavailable', 'reason is local_unavailable');

  $local->{healthy} = 1;
  ($n, $esc, $why) = $gw->resolve_route(
    model       => 'agent',
    body        => { messages => [ { role => 'user', content => [ { type => 'text', text => ('x' x 150) } ] } ] },
    no_escalate => 1,
    now         => 100000,
  );
  is($n->{name}, 'thor', 'no_escalate opt-out keeps long prompt local');
  ok(!$esc, 'not escalated when no_escalate set');
};

subtest 'GeminiAdapter tool-calling and reasoning_content' => sub {
  my $ad = PDL::ML::Gateway::GeminiAdapter->new;
  my $oai = $ad->gemini_to_openai_request({
    contents => [
      { role => 'user',  parts => [ { text => 'Check weather' } ] },
      { role => 'model', parts => [ { functionCall => { name => 'get_weather', args => { city => 'Seattle' } } } ] },
      { role => 'user',  parts => [ { functionResponse => { name => 'get_weather', response => { temp => 55 } } } ] },
    ],
    tools => [
      { functionDeclarations => [ { name => 'get_weather', description => 'Get weather', parameters => { type => 'object' } } ] },
    ],
  }, 'agent');

  is($oai->{tools}[0]{function}{name}, 'get_weather', 'inbound functionDeclarations mapped to OpenAI tools');
  is($oai->{messages}[1]{tool_calls}[0]{function}{name}, 'get_weather', 'inbound functionCall mapped to assistant tool_calls');
  is($oai->{messages}[2]{role}, 'tool', 'inbound functionResponse mapped to role tool');

  my $gem = $ad->openai_to_gemini_response({
    choices => [{
      finish_reason => 'tool_calls',
      message => {
        reasoning_content => 'Need to call tool',
        content           => '',
        tool_calls        => [ { id => 'c1', type => 'function', function => { name => 'get_weather', arguments => '{"city":"Seattle"}' } } ],
      },
    }],
    usage => { prompt_tokens => 1000, completion_tokens => 500, total_tokens => 1500 },
  });

  is($gem->{candidates}[0]{content}{parts}[0]{text}, 'Need to call tool', 'reasoning_content preserved as thought part');
  ok($gem->{candidates}[0]{content}{parts}[0]{thought}, 'thought flag set on reasoning_content part');
  is($gem->{candidates}[0]{content}{parts}[1]{functionCall}{name}, 'get_weather', 'outbound tool_calls mapped to functionCall');
};

subtest 'Spend estimation and recording' => sub {
  my $gw = PDL::ML::Gateway->new(daily_budget_usd => 0.001);
  my $cost = $gw->estimate_cost_usd({ prompt_tokens => 1_000_000, completion_tokens => 1_000_000 });
  ok($cost > 0.70, "estimated cost > 0.70 USD (got $cost)");
  $gw->_maybe_record_spend('cloud', {}, { prompt_tokens => 10_000, completion_tokens => 10_000 });
  ok(!$gw->check_budget('cloud'), 'recorded spend trips daily budget cap');
};

done_testing;

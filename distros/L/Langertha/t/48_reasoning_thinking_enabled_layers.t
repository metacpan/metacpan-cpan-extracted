#!/usr/bin/env perl
# ABSTRACT: thinking_enabled across engines, layers and wires -- the k382 review-fix coverage

use strict;
use warnings;

use Test2::Bundle::More;
use JSON::MaybeXS;

use lib 't/lib';
use Test::MockAsyncHTTP;

use Langertha::Reasoning;
use Langertha::Engine::LlamaCpp;
use Langertha::Engine::OpenAI;
use Langertha::Engine::Gemini;
use Langertha::Engine::DeepSeek;
use Langertha::Engine::Ollama;

# karr k382 (review fixes): the tri-state thinking_enabled switch is one concern
# with reasoning_effort, resolved per layer (a per-request value for either
# replaces both engine attributes; only a same-layer contradiction croaks, at
# the engine constructor or at request build). Where a wire has no form for it
# the switch is dropped with a carp, once per engine, never a croak: Gemini 2.5
# Pro cannot switch thinking off, Ollama GPT-OSS has no level-free on-switch.
# Gemini 2.5 Flash / Flash-Lite spell off as thinkingBudget 0, and a per-request
# off switch replaces the engine's thinking_budget (one concern, karr k384);
# the 2.5 TTS / image ids take no thinkingConfig at all (karr k422). DeepSeek spells the bare on-switch thinking.type (V3.x and, since
# k386, V4; V4's off stays reasoning_effort none), llama.cpp as a
# real-boolean chat_template_kwargs.enable_thinking, OpenAI's ADR 0025
# temperature gate reads an off switch as effort none. It is a canonical chat_f
# control and must never reach the wire raw. Wire shapes of the non-llama.cpp
# engines are documentation-derived (advisor), not live-verified.

my $json = JSON::MaybeXS->new->canonical(1)->utf8(1);

sub raw {
  my ( $engine, $builder, %extra ) = @_;
  return $engine->$builder( $engine->chat_messages('hi'), %extra )->content;
}

# ( decoded body, number of carps, raw text ) for one request build
sub probe {
  my ( $engine, $builder, %extra ) = @_;
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  my $text = raw( $engine, $builder, %extra );
  return ( $json->decode($text), scalar(@warns), $text );
}

sub llama    { Langertha::Engine::LlamaCpp->new( url => 'http://localhost:1/v1', @_ ) }
sub openai   { Langertha::Engine::OpenAI->new( api_key => 'k', url => 'http://localhost:1/v1', @_ ) }
sub gem25    { Langertha::Engine::Gemini->new( api_key => 'k', model => 'gemini-2.5-flash', @_ ) }
sub deepseek { Langertha::Engine::DeepSeek->new( api_key => 'k', @_ ) }
sub ollama   { Langertha::Engine::Ollama->new( url => 'http://localhost:1', @_ ) }

# --- 1. Gemini 2.5: a budget layer plus a per-request off switch (k384) ---
# The request's off switch replaces the engine budget: off is thinkingBudget 0.
{
  my ( $b, $carps, $text ) = probe( gem25( thinking_budget => 512 ), 'chat_request',
    controls => { thinking_enabled => 0 } );
  like( $text, qr/"thinkingBudget":0\b/, 'Gemini 2.5 budget 512 + per-request thinking_enabled 0: thinkingBudget 0' );
  unlike( $text, qr/512/, '... the engine budget is replaced, not sent' );
  is( $carps, 0, '... no carp, no croak' );
  my ( undef, undef, $on ) = probe( gem25( thinking_budget => 512 ), 'chat_request',
    controls => { thinking_enabled => 1 } );
  like( $on, qr/"thinkingBudget":512/, 'Gemini 2.5 budget 512 + per-request thinking_enabled 1: the agreeing budget stays' );
  my ( undef, $on_carps, $from_off ) = probe( gem25( thinking_budget => 0 ), 'chat_request',
    controls => { thinking_enabled => 1 } );
  unlike( $from_off, qr/thinking/i, 'Gemini 2.5 budget 0 + per-request thinking_enabled 1: the off budget is replaced, nothing sent' );
  is( $on_carps, 1, '... and the bare on-switch is dropped with a carp' );
  my ( undef, $b_carps, $budget ) = probe( gem25( thinking_enabled => 0 ), 'chat_request',
    controls => { thinking_budget => 512 } );
  like( $budget, qr/"thinkingBudget":512/, 'Gemini 2.5 engine thinking_enabled 0 + per-request thinking_budget 512: the request budget wins' );
  is( $b_carps, 0, '... no carp, no croak (a cross-layer contradiction)' );
}

# --- 2. Gemini 2.5: engine off switch alone (k384) ---
{
  my $e = gem25( thinking_enabled => 0 );
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  my $one = raw( $e, 'chat_request' );
  my $two = raw( $e, 'chat_request' );
  like( $one, qr/"thinkingBudget":0\b/, 'Gemini 2.5 Flash engine thinking_enabled 0 alone: thinkingBudget 0' );
  is( $one, $two, '... on every request' );
  is( scalar(@warns), 0, '... and no carp' );
  my ( undef, undef, $stream ) = probe( gem25( thinking_enabled => 0 ), 'chat_stream_request' );
  like( $stream, qr/"thinkingBudget":0\b/, '... the streaming request too' );
}

# --- 2b. Gemini 2.5 Flash-Lite: off is 0, not the 512 budget floor (k384) ---
{
  my ( undef, $carps, $text ) = probe( gem25( model => 'gemini-2.5-flash-lite', thinking_enabled => 0 ), 'chat_request' );
  like( $text, qr/"thinkingBudget":0\b/, 'gemini-2.5-flash-lite thinking_enabled 0: thinkingBudget 0' );
  is( $carps, 0, '... no carp' );
}

# --- 2c. Gemini 2.5 Pro cannot switch off: dropped with a carp (k384) ---
{
  my ( undef, $carps, $text ) = probe( gem25( model => 'gemini-2.5-pro', thinking_enabled => 0 ), 'chat_request' );
  unlike( $text, qr/thinking/i, 'gemini-2.5-pro thinking_enabled 0: nothing reasoning-related sent' );
  is( $carps, 1, '... one carp' );
  my ( undef, $ctrl_carps, $ctrl ) = probe( gem25( model => 'gemini-2.5-pro', thinking_budget => 1024 ), 'chat_request',
    controls => { thinking_enabled => 0 } );
  unlike( $ctrl, qr/thinking/i, 'gemini-2.5-pro budget 1024 + per-request off: the engine budget is replaced too, nothing sent' );
  is( $ctrl_carps, 1, '... one carp' );
}

# --- 2d. Gemini 2.5 TTS / image ids take no thinkingConfig (k422) ---
for my $model (qw( gemini-2.5-flash-preview-tts gemini-2.5-pro-preview-tts gemini-2.5-flash-image gemini-2.5-flash-image-preview )) {
  my $e = gem25( model => $model, thinking_enabled => 0 );
  ok( !$e->supports('thinking_budget'), "$model: no thinking_budget capability" );
  ok( !$e->supports('reasoning_effort'), '... and no reasoning_effort' );
  my ( undef, undef, $off ) = probe( $e, 'chat_request' );
  unlike( $off, qr/thinking/i, "$model thinking_enabled 0: no thinkingConfig" );
  my ( undef, undef, $budget ) = probe( gem25( model => $model, thinking_budget => 512 ), 'chat_request' );
  unlike( $budget, qr/thinking/i, "$model thinking_budget 512: no thinkingConfig" );
}
ok( gem25( model => 'gemini-2.5-flash-lite' )->supports('thinking_budget'),
  'gemini-2.5-flash-lite keeps thinking_budget (the k422 row is only TTS / image)' );

# --- 2e. a same-layer budget contradiction croaks, at new and at request build (k384) ---
{
  my $contradiction = qr/thinking_enabled => [01] contradicts thinking_budget -?\d+/;
  for my $pair ( [ 0 => 512 ], [ 0 => -1 ], [ 1 => 0 ] ) {
    my ( $switch, $budget ) = @$pair;
    ok( !eval { gem25( thinking_enabled => $switch, thinking_budget => $budget ); 1 },
      "Gemini 2.5 new: thinking_enabled $switch + thinking_budget $budget croaks" );
    like( $@, $contradiction, '... naming the contradiction' );
    ok( !eval { raw( gem25(), 'chat_request', controls => { thinking_enabled => $switch, thinking_budget => $budget } ); 1 },
      "Gemini 2.5 per-request thinking_enabled $switch + thinking_budget $budget croaks" );
    like( $@, $contradiction, '... naming the contradiction' );
  }
  my ( undef, undef, $agree ) = probe( gem25( thinking_enabled => 0, thinking_budget => 0 ), 'chat_request' );
  like( $agree, qr/"thinkingBudget":0\b/, 'Gemini 2.5 thinking_enabled 0 + thinking_budget 0 agree: thinkingBudget 0' );
}

# --- 2f. Gemini 2.5 ids outside Flash / Flash-Lite / Pro cannot switch off (k384 review) ---
# Only Flash and Flash-Lite are documented to take thinkingBudget 0; an unlisted
# 2.5 id (computer-use, a future one) falls to the catch-all row and must behave
# like Pro: nothing sent, the switch dropped with a carp.
for my $model (qw( gemini-2.5-computer-use-preview-10-2025 gemini-2.5-nova )) {
  is( Langertha::Reasoning::Profile->for_model($model)->model_match, qr/\Agemini-2\.5(?!\d)/,
    "$model resolves to the Gemini 2.5 catch-all row" );
  my ( undef, $carps, $text ) = probe( gem25( model => $model, thinking_enabled => 0 ), 'chat_request' );
  unlike( $text, qr/thinkingBudget/, "$model thinking_enabled 0: no thinkingBudget sent" );
  is( $carps, 1, '... one carp' );
}

# --- 2g. the drop carp says "cannot switch thinking off" only where that is true (k384 review) ---
{
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  raw( openai( model => 'gemini-2.5-flash', thinking_enabled => 0 ), 'chat_request' );
  is( scalar(@warns), 1, 'OpenAI wire + gemini-2.5-flash thinking_enabled 0: one carp' );
  unlike( $warns[0] // '', qr/cannot switch thinking off/, '... not claiming Flash cannot switch off (only the wire lacks a form)' );
  like( $warns[0] // '', qr/reasoning wire 'openai' has no off switch/, '... naming the wire' );
  @warns = ();
  raw( openai( model => 'gemini-2.5-pro', thinking_enabled => 0 ), 'chat_request' );
  is( scalar(@warns), 1, 'OpenAI wire + gemini-2.5-pro thinking_enabled 0: one carp' );
  like( $warns[0] // '', qr/cannot switch thinking off/, '... Pro: the model cannot switch off' );
}

# --- 3. DeepSeek V3.2: thinking.type ---
{
  my $model = 'deepseek-v3.2';
  my @cases = (
    [ 'effort none',        { reasoning_effort => 'none' }, 'disabled' ],
    [ 'thinking_enabled 0', { thinking_enabled => 0 },      'disabled' ],
    [ 'thinking_enabled 1', { thinking_enabled => 1 },      'enabled'  ],
    [ 'effort high',        { reasoning_effort => 'high' }, 'enabled'  ],
  );
  for my $case (@cases) {
    my ( $label, $attrs, $type ) = @$case;
    my ($b) = probe( deepseek( model => $model, %$attrs ), 'chat_request' );
    is_deeply( $b->{thinking}, { type => $type }, "DeepSeek $model $label: thinking.type $type" );
    my ($c) = probe( deepseek( model => $model ), 'chat_request', controls => $attrs );
    is_deeply( $c->{thinking}, { type => $type }, "DeepSeek $model per-request $label: thinking.type $type" );
  }
}

# --- 4. DeepSeek V4 ---
{
  my ($off) = probe( deepseek( thinking_enabled => 0 ), 'chat_request' );
  is( $off->{reasoning_effort}, 'none', 'DeepSeek V4 thinking_enabled 0: reasoning_effort none' );
  ok( !exists $off->{thinking}, '... and no thinking object' );
  # k386: the create-chat-completion reference lists thinking {type: enabled|disabled}
  # for V4 too, so a bare on-switch is sent as thinking.type enabled, no carp.
  my ( $on, $carps ) = probe( deepseek( thinking_enabled => 1 ), 'chat_request' );
  is_deeply( $on->{thinking}, { type => 'enabled' }, 'DeepSeek V4 thinking_enabled 1: thinking.type enabled' );
  ok( !exists $on->{reasoning_effort}, '... and no reasoning_effort' );
  is( $carps, 0, '... and no carp' );
  my ( $ctrl, $ctrl_carps ) = probe( deepseek(), 'chat_request', controls => { thinking_enabled => 1 } );
  is_deeply( $ctrl->{thinking}, { type => 'enabled' }, 'DeepSeek V4 per-request thinking_enabled 1: thinking.type enabled' );
  is( $ctrl_carps, 0, '... and no carp' );
  # k386: with an explicit level the on-switch is implied, so V4 sends only the effort.
  my ($high) = probe( deepseek( model => 'deepseek-flash', thinking_enabled => 1, reasoning_effort => 'high' ), 'chat_request' );
  is( $high->{reasoning_effort}, 'high', 'DeepSeek V4 thinking_enabled 1 + reasoning_effort high: reasoning_effort high' );
  ok( !exists $high->{thinking}, '... and no thinking object' );
}

# --- 4b. DeepSeek: a same-layer contradiction croaks, a cross-layer one does not ---
for my $model (qw( deepseek-flash deepseek-v3.2 )) {
  my $contradiction = qr/thinking_enabled => [01] contradicts effort '\w+'/;
  for my $pair ( { reasoning_effort => 'high', thinking_enabled => 0 },
                 { reasoning_effort => 'none', thinking_enabled => 1 } ) {
    my $label = "$model per-request effort $pair->{reasoning_effort} + thinking_enabled $pair->{thinking_enabled}";
    my $ok = eval { raw( deepseek( model => $model ), 'chat_request', controls => $pair ); 1 };
    ok( !$ok, "DeepSeek $label: croaks" );
    like( $@, $contradiction, '... naming the contradiction' );
  }
  my ( $b, $carps ) = probe( deepseek( model => $model, reasoning_effort => 'high' ), 'chat_request',
    controls => { thinking_enabled => 0 } );
  my $off = $model eq 'deepseek-v3.2'
    ? ( ( $b->{thinking} // {} )->{type} // '' ) eq 'disabled'
    : ( $b->{reasoning_effort} // '' ) eq 'none';
  ok( $off, "DeepSeek $model engine high + per-request thinking_enabled 0: no croak, thinking off" );
}
ok( !eval { deepseek( reasoning_effort => 'high', thinking_enabled => 0 ); 1 },
  'DeepSeek new: reasoning_effort high + thinking_enabled 0 croaks at construction' );
like( $@, qr/contradicts effort/, '... naming the contradiction' );

# --- 4c. Anthropic: constructor contradictions (list-form args; the HashRef form
#         hits the unrelated Role::Langfuse BUILDARGS bug, card k387) ---
{
  require Langertha::Engine::Anthropic;
  my $contradiction = qr/thinking_enabled => [01] contradicts effort '\w+'/;
  for my $pair ( [ high => 0 ], [ none => 1 ] ) {
    my ( $effort, $switch ) = @$pair;
    ok( !eval { Langertha::Engine::Anthropic->new( api_key => 'k', effort => $effort, thinking_enabled => $switch ); 1 },
      "Anthropic new: effort $effort + thinking_enabled $switch croaks" );
    like( $@, $contradiction, '... naming the contradiction' );
  }
  for my $pair ( [ high => 1 ], [ none => 0 ] ) {
    my ( $effort, $switch ) = @$pair;
    ok( eval { Langertha::Engine::Anthropic->new( api_key => 'k', effort => $effort, thinking_enabled => $switch ); 1 },
      "Anthropic new: effort $effort + thinking_enabled $switch constructs" );
  }
}

# --- 5. undef per-request values keep the engine's ---
{
  my ($b) = probe( llama( reasoning_effort => 'high' ), 'chat_request',
    controls => { reasoning_effort => undef, effort => undef, thinking_enabled => undef } );
  is( $b->{reasoning_effort}, 'high', 'undef per-request controls: engine effort high stays' );
  is_deeply( $b->{chat_template_kwargs}, { enable_thinking => JSON::MaybeXS::true }, '... and thinking stays on' );
  my ($c) = probe( llama( thinking_enabled => 0 ), 'chat_request',
    controls => { thinking_enabled => undef } );
  is_deeply( $c->{chat_template_kwargs}, { enable_thinking => JSON::MaybeXS::false }, 'undef thinking_enabled keeps the engine off switch' );
}

# --- 6. constructor contradictions croak at new ---
for my $case ( [ LlamaCpp => \&llama ], [ OpenAI => \&openai ] ) {
  my ( $name, $make ) = @$case;
  ok( !eval { $make->( thinking_enabled => 1, reasoning_effort => 'none' ); 1 }, "$name new: thinking_enabled 1 + effort none croaks" );
  ok( !eval { $make->( thinking_enabled => 0, reasoning_effort => 'low' ); 1 }, "$name new: thinking_enabled 0 + effort low croaks" );
  ok( eval { $make->( thinking_enabled => 0, reasoning_effort => 'none' ); 1 }, "$name new: 0 + none is fine" );
}

# --- 7. Ollama native, per-request controls ---
for my $builder (qw( chat_request chat_stream_request )) {
  my $q = ollama( model => 'qwen3:8b' );
  my ($off) = probe( $q, $builder, controls => { thinking_enabled => 0 } );
  ok( JSON::MaybeXS::is_bool( $off->{think} ) && !$off->{think}, "qwen3 $builder thinking_enabled 0: think false" );
  my ($on) = probe( $q, $builder, controls => { thinking_enabled => 1 } );
  ok( JSON::MaybeXS::is_bool( $on->{think} ) && $on->{think}, "qwen3 $builder thinking_enabled 1: think true" );

  my $g = ollama( model => 'gpt-oss:20b' );
  my ($goff) = probe( $g, $builder, controls => { thinking_enabled => 0 } );
  is( $goff->{think}, 'low', "gpt-oss $builder thinking_enabled 0: think \"low\" (the floor)" );
  my ( $gon, $carps ) = probe( ollama( model => 'gpt-oss:20b' ), $builder, controls => { thinking_enabled => 1 } );
  ok( !exists $gon->{think}, "gpt-oss $builder thinking_enabled 1: no think" );
  is( $carps, 1, '... and one carp' );

  ok( !eval { raw( $q, $builder, controls => { thinking_enabled => 0, reasoning_effort => 'low' } ); 1 },
    "Ollama $builder: contradicting pair croaks" );
}

# --- 8. caller chat_template_kwargs edge values ---
{
  my ( $b, undef, $text ) = probe( llama( reasoning_effort => 'none' ), 'chat_request', chat_template_kwargs => undef );
  is_deeply( $b->{chat_template_kwargs}, { enable_thinking => JSON::MaybeXS::false }, 'caller undef: ours is sent' );
  unlike( $text, qr/"chat_template_kwargs":null/, '... never null' );
  my ($s) = probe( llama( reasoning_effort => 'none' ), 'chat_request', chat_template_kwargs => 'custom' );
  is( $s->{chat_template_kwargs}, 'custom', 'caller string value replaces ours whole' );
}

# --- 9. Reasoning on a budget model (k384) ---
{
  my $r = eval { Langertha::Reasoning->new( model => 'gemini-2.5-pro', thinking_enabled => 0 ) };
  ok( $r, 'gemini-2.5-pro thinking_enabled 0 constructs' );
  ok( !$r->has_effort, '... with no effort' );
  ok( !$r->has_thinking_budget, '... and no budget (Pro has no off value)' );
  ok( $r->drops_thinking_enabled_on('gemini'), '... drops on gemini' );
  ok( !$r->drops_thinking_enabled_on('chat_template_kwargs'), '... but not on chat_template_kwargs' );

  for my $model (qw( gemini-2.5-flash gemini-2.5-flash-lite )) {
    my $f = eval { Langertha::Reasoning->new( model => $model, thinking_enabled => 0 ) };
    ok( $f, "$model thinking_enabled 0 constructs" );
    ok( !$f->has_effort, '... with no effort' );
    is( $f->thinking_budget, 0, '... normalized to thinking_budget 0 (the profile off_value)' );
    ok( !$f->drops_thinking_enabled_on('gemini'), '... not dropped on gemini' );
    is_deeply( { $f->to('gemini') }, { thinkingConfig => { thinkingBudget => 0 } }, '... serialized as thinkingBudget 0' );
  }
}

# --- (a) carp exactly once over three requests ---
{
  my $e = openai( thinking_enabled => 1 );
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  raw( $e, 'chat_request' ) for 1 .. 3;
  is( scalar(@warns), 1, 'thinking_enabled 1 on a plain OpenAI engine: exactly one carp over three requests' );
}

# --- (b) end to end through chat_f: a canonical control, never raw on the wire ---
{
  my $mock = Test::MockAsyncHTTP->new( responses => [
    Test::MockAsyncHTTP->mock_json_response({
      model   => 'default',
      choices => [ { index => 0, finish_reason => 'stop', message => { role => 'assistant', content => 'ok' } } ],
    }),
  ] );
  my $engine = llama( reasoning_effort => 'high', _async_http => $mock );
  my $response = $engine->chat_f( messages => ['hi'], thinking_enabled => 0 )->get;
  is( $response->content, 'ok', 'chat_f returns the response' );
  my ($request) = $mock->requests;
  my $body = $json->decode( $request->content );
  is_deeply( $body->{chat_template_kwargs}, { enable_thinking => JSON::MaybeXS::false }, 'chat_f: engine high + thinking_enabled 0 control: thinking off' );
  ok( !exists $body->{reasoning_effort}, '... no reasoning_effort' );
  ok( !exists $body->{thinking_enabled}, '... thinking_enabled not raw on the wire' );
  ok( !exists $body->{controls}, '... controls hash never reaches the wire' );
}

# --- (c) OpenAI temperature gate: the off switch is effort none ---
{
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  my ($engine_off) = probe( openai( model => 'gpt-5.5', temperature => 0.7, thinking_enabled => 0 ), 'chat_request' );
  is( $engine_off->{temperature}, 0.7, 'gpt-5.5 engine thinking_enabled 0: temperature kept (like effort none)' );
  my ($ctrl_off) = probe( openai( model => 'gpt-5.5', temperature => 0.7 ), 'chat_request',
    controls => { thinking_enabled => 0 } );
  is( $ctrl_off->{temperature}, 0.7, 'gpt-5.5 per-request thinking_enabled 0: temperature kept' );
  ok( !grep( { /dropping temperature/ } @warns ), '... no temperature carp' );
  my ($default) = probe( openai( model => 'gpt-5.5', temperature => 0.7 ), 'chat_request' );
  ok( !exists $default->{temperature}, 'gpt-5.5 with no reasoning control: temperature still dropped (discriminates)' );
}

done_testing;

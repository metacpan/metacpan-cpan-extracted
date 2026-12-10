#!/usr/bin/env perl
# ABSTRACT: k133/k135 Anthropic wire drift — model-scoped temperature + forced-tool
#           corrections, thinking.display, native structured-output routing.

# k133: native structured output (output_config.format, exercised in
# t/77_response_format_*) plus the per-model correction that clears the
# forced-tool caps on Fable/Mythos 5.1 so chat_f auto-routes a forced named tool
# through the native path instead of a tool_choice the model 400s on.
# k135: temperature is deprecated on the Messages API and 400s on a growing set
# of models (Opus 4.7+ and the 5-series); and thinking.display now defaults to
# "omitted", leaving $response->thinking empty unless the caller asks for
# "summarized" via the new thinking_display knob.
#
# Every assertion below is sabotage-verifiable: the model_capability_corrections
# table on Engine::Anthropic, the supports('temperature') gate in
# AnthropicCompatible, and the thinking_display serializer in
# Langertha::Reasoning each have a comment saying which assertions go red when
# they are reverted.

use strict;
use warnings;

use Test2::Bundle::More;
use lib 't/lib';
use JSON::MaybeXS;

use Langertha::Engine::Anthropic;
use Test::MockAsyncHTTP;

my $json = JSON::MaybeXS->new->canonical(1)->utf8(1);

sub engine {
  return Langertha::Engine::Anthropic->new(
    api_key => 'k', response_size => 128, @_,
  );
}

sub body {
  my ( $model, %extra ) = @_;
  my $e = engine( model => $model );
  return $json->decode( $e->chat_request( $e->chat_messages('p'), %extra )->content );
}

# ( $result, \@carps ) for $code: the "dropping temperature" carps it raised
# are collected (the drop is loud, ADR 0025 k214 Update), anything else is
# passed on.
sub with_temperature_drops {
  my ($code) = @_;
  my @drops;
  local $SIG{__WARN__} = sub {
    return push @drops, $_[0] if $_[0] =~ /dropping temperature/;
    warn @_;
  };
  my $result = $code->();
  return ( $result, \@drops );
}

# ---------------------------------------------------------------------------
# k135 point 1: temperature capability is per-MODEL.
#   The verified 400-set (broader than the ticket's Opus 4.7/4.8): Opus 4.7,
#   Opus 4.8, Opus 5, Sonnet 5, Fable 5(.1), Mythos 5(.1). Still allowed on
#   Opus 4.6 / Sonnet 4.6 / Haiku 4.5 and the retired 3.5 line.
# Sabotage: drop a qr// temperature row from model_capability_corrections and
#   its `ok !supports` below flips to true.
# ---------------------------------------------------------------------------
for my $m (qw(
  claude-opus-4-7 claude-opus-4-8 claude-opus-4-8-20260514 claude-opus-5
  claude-sonnet-5 claude-fable-5 claude-fable-5-1 claude-mythos-5 claude-mythos-5-1
)) {
  ok !engine( model => $m )->supports('temperature'),
    "temperature capability cleared for $m (Messages API 400s on non-default)";
}

for my $m (qw(
  claude-opus-4-6 claude-sonnet-4-6 claude-haiku-4-5 claude-3-5-sonnet-20240620
)) {
  ok engine( model => $m )->supports('temperature'),
    "temperature capability kept for $m (still accepts sampling params)";
}

# The registry is genuinely model-scoped: two models of one engine disagree.
isnt !!engine( model => 'claude-opus-4-8' )->supports('temperature'),
     !!engine( model => 'claude-opus-4-6' )->supports('temperature'),
  'same engine, different model => different temperature capability';

# ---------------------------------------------------------------------------
# k135 point 1: the capability gate keeps temperature off the wire — from the
# engine attribute AND from a per-request control — for a model that rejects it,
# while a model that accepts it still emits it.
# Sabotage: remove the supports('temperature') guard in _temperature_kwargs and
#   temperature reappears on opus-4-8 here.
# ---------------------------------------------------------------------------
{
  my $suppressed = body( 'claude-opus-4-8', );
  # attribute path
  my $e = engine( model => 'claude-opus-4-8', temperature => 0.5 );
  my ( $attr, $attr_drops ) = with_temperature_drops( sub {
    $json->decode( $e->chat_request( $e->chat_messages('p') )->content ) } );
  ok !exists $attr->{temperature},
    'opus-4-8: engine-attribute temperature is suppressed on the wire';
  is scalar @$attr_drops, 1, 'opus-4-8: the attribute drop carps';
  like $attr_drops->[0],
    qr/\ALangertha::Engine::Anthropic: dropping temperature=0\.5 -- model 'claude-opus-4-8' does not take a temperature/,
    'opus-4-8: the carp names the engine, the value and the model';

  my ( $per_req, $per_req_drops ) = with_temperature_drops( sub {
    body( 'claude-opus-4-8', controls => { temperature => 0.9 } ) } );
  ok !exists $per_req->{temperature},
    'opus-4-8: per-request temperature control is suppressed too';
  is scalar @$per_req_drops, 1, 'opus-4-8: the per-request drop carps';
  like $per_req_drops->[0], qr/dropping temperature=0\.9 -- model 'claude-opus-4-8'/,
    'opus-4-8: the carp names the per-request value';

  my $kept = do {
    my $k = engine( model => 'claude-3-5-sonnet-20240620', temperature => 0.5 );
    $json->decode( $k->chat_request( $k->chat_messages('p') )->content );
  };
  is $kept->{temperature}, 0.5,
    'claude-3-5-sonnet: temperature still reaches the wire (allowed model)';
}

# ---------------------------------------------------------------------------
# k133 point 2: forced tool use (tool_choice `any` / named `tool`) 400s on
#   Fable 5.1 and Mythos 5.1 ONLY — their 5.0 siblings still allow it. The
#   correction clears tool_choice_named + tool_choice_any there; auto/none stay.
# Sabotage: drop the fable-5-1 / mythos-5-1 rows and these flip.
# ---------------------------------------------------------------------------
for my $m (qw( claude-fable-5-1 claude-mythos-5-1 )) {
  my $e = engine( model => $m );
  ok !$e->supports('tool_choice_named'), "$m clears tool_choice_named (forced tool 400s)";
  ok !$e->supports('tool_choice_any'),   "$m clears tool_choice_any (forced tool 400s)";
  ok  $e->supports('tool_choice_auto'),  "$m keeps tool_choice_auto";
  ok  $e->supports('tool_choice_none'),  "$m keeps tool_choice_none";
  # The keystone precondition: chat_f auto-routes a forced named tool through
  # response_format (native output_config.format) exactly when
  # !tool_choice_named && response_format_json_schema. Both hold here, so a
  # forced tool becomes native structured output instead of a 400.
  ok  $e->supports('response_format_json_schema'),
    "$m keeps response_format_json_schema (native structured-output route stays open)";
}

# The 5.0 siblings are unaffected — the correction is selective on the ".1".
for my $m (qw( claude-fable-5 claude-mythos-5 )) {
  my $e = engine( model => $m );
  ok $e->supports('tool_choice_named'), "$m keeps tool_choice_named (forced tool allowed)";
  ok $e->supports('tool_choice_any'),   "$m keeps tool_choice_any";
}

# ---------------------------------------------------------------------------
# k135 point 2: thinking.display. Default wire is "omitted" -> empty
#   $response->thinking; the thinking_display knob emits thinking.display so a
#   caller can ask for "summarized".
# Sabotage: remove the display branch in Langertha::Reasoning::to_anthropic and
#   the display assertions go red.
# ---------------------------------------------------------------------------
{
  # effort + display -> both fields present.
  my $d = body( 'claude-opus-4-8', controls => { reasoning_effort => 'high', thinking_display => 'summarized' } );
  is_deeply $d->{thinking}, { type => 'adaptive', display => 'summarized' },
    'opus-4-8: thinking_display emits thinking.display alongside type:adaptive';
  is $d->{output_config}{effort}, 'high', 'opus-4-8: effort still lands under output_config';

  # No display knob -> no display key (default, unchanged behaviour).
  my $plain = body( 'claude-opus-4-8', controls => { reasoning_effort => 'high' } );
  ok !exists $plain->{thinking}{display},
    'opus-4-8: no display key when thinking_display is unset (wire default omitted)';

  # display-only (no effort) still turns summaries on via a thinking block.
  my $only = do {
    my $e = engine( model => 'claude-opus-4-8', thinking_display => 'summarized' );
    $json->decode( $e->chat_request( $e->chat_messages('p') )->content );
  };
  is_deeply $only->{thinking}, { type => 'adaptive', display => 'summarized' },
    'opus-4-8: thinking_display alone emits an adaptive thinking block with display';
  ok !exists $only->{output_config},
    'opus-4-8: display-only request emits no output_config (no effort set)';

  # Fable-class models never carry a thinking block (type:disabled 400s), so
  # display cannot ride on one there — documented limitation.
  my $fable = body( 'claude-fable-5-1', controls => { reasoning_effort => 'high', thinking_display => 'summarized' } );
  ok !exists $fable->{thinking},
    'fable-5-1: no thinking block, so no display (fable-class always-on thinking)';
  is $fable->{output_config}{effort}, 'high',
    'fable-5-1: effort still lands under output_config';
}

# ---------------------------------------------------------------------------
# k393: the Claude 5.5 / 5.2 generation (llm-advisor, Anthropic docs read
#   2026-12-09, documentation-derived, not live-verified).
#   - claude-haiku-5-5 400s on a non-default temperature / top_p / top_k; the
#     opus-5 / sonnet-5 rows already cover opus-5-5 and sonnet-5-5.
#   - Forced tool use (tool_choice `any` / named `tool`) 400s on Opus 5.5,
#     Sonnet 5.5, Fable 5.2 and Mythos 5.2. Haiku 5.5 accepts it.
#   A cleared flag must also keep the field off the Messages wire: the
#   Anthropic envelope decides tool_choice through Role::Chat::_gate_tool_choice
#   like every other envelope (ADR 0002 k239 Update), so a forced `any` drops
#   with a carp instead of reaching a model that answers 400.
# Sabotage: drop the haiku-5-5 row and its temperature assertions flip; drop a
#   5.5 / 5.2 forced-tool row and its supports() / wire assertions flip; remove
#   the _gate_tool_choice call in AnthropicCompatible::_normalize_tool_params and
#   `any` reaches the wire on every forced-tool-less model again.
# ---------------------------------------------------------------------------

# ( $result, \@carps ) for $code: the "dropping tool_choice" carps it raised.
sub with_tool_choice_drops {
  my ($code) = @_;
  my @drops;
  local $SIG{__WARN__} = sub {
    return push @drops, $_[0] if $_[0] =~ /dropping tool_choice/;
    warn @_;
  };
  my $result = $code->();
  return ( $result, \@drops );
}

my $TOOL_SCHEMA = {
  type => 'object', properties => { city => { type => 'string' } }, required => ['city'],
};
my $TOOL = { name => 'extract', description => 'Extract', input_schema => $TOOL_SCHEMA };

my @NO_FORCED_TOOL = qw(
  claude-opus-5-5 claude-opus-5-5-20261120 claude-sonnet-5-5
  claude-fable-5-2 claude-mythos-5-2
);

# --- temperature on haiku-5-5 ----------------------------------------------
for my $m (qw( claude-haiku-5-5 claude-haiku-5-5-20261120 )) {
  ok !engine( model => $m )->supports('temperature'),
    "k393: temperature capability cleared for $m (non-default sampling 400s)";
}
for my $m (@NO_FORCED_TOOL) {
  ok !engine( model => $m )->supports('temperature'),
    "k393: temperature capability cleared for $m (existing 5-series rows)";
}
ok engine( model => 'claude-haiku-4-5' )->supports('temperature'),
  'k393: claude-haiku-4-5 keeps temperature (the haiku-5-5 row is not a haiku family clear)';
ok engine( model => 'claude-haiku-5-55' )->supports('temperature'),
  'k393: claude-haiku-5-55 keeps temperature (multi-digit guard, no haiku-5-5 match)';
{
  my $e = engine( model => 'claude-haiku-5-5', temperature => 0.5 );
  my ( $b, $drops ) = with_temperature_drops( sub {
    $json->decode( $e->chat_request( $e->chat_messages('p') )->content ) } );
  ok !exists $b->{temperature}, 'k393: haiku-5-5: engine-attribute temperature is off the wire';
  is scalar @$drops, 1, 'k393: haiku-5-5: the drop carps';

  my $k = engine( model => 'claude-haiku-4-5', temperature => 0.5 );
  is $json->decode( $k->chat_request( $k->chat_messages('p') )->content )->{temperature}, 0.5,
    'k393: haiku-4-5: temperature still reaches the wire';
}

# --- forced tool use on opus/sonnet-5-5, fable/mythos-5-2 --------------------
for my $m (@NO_FORCED_TOOL) {
  my $e = engine( model => $m );
  ok !$e->supports('tool_choice_named'), "k393: $m clears tool_choice_named (forced tool 400s)";
  ok !$e->supports('tool_choice_any'),   "k393: $m clears tool_choice_any (forced tool 400s)";
  ok  $e->supports('tool_choice_auto'),  "k393: $m keeps tool_choice_auto";
  ok  $e->supports('tool_choice_none'),  "k393: $m keeps tool_choice_none";
  ok  $e->supports('response_format_json_schema'),
    "k393: $m keeps response_format_json_schema (chat_f's native rewrite route)";
}
# Neighbours that must not match the new rows.
for my $m (qw( claude-haiku-5-5 claude-opus-5 claude-sonnet-5 claude-fable-5 claude-mythos-5 )) {
  my $e = engine( model => $m );
  ok $e->supports('tool_choice_named'), "k393: $m keeps tool_choice_named";
  ok $e->supports('tool_choice_any'),   "k393: $m keeps tool_choice_any";
}
# Multi-digit guard (as ADR 0023 k196): a longer minor is another model.
for my $m (qw( claude-opus-5-50 claude-sonnet-5-55 claude-fable-5-20 claude-mythos-5-21 )) {
  my $e = engine( model => $m );
  ok $e->supports('tool_choice_named'), "k393: $m keeps tool_choice_named (no 5-5 / 5-2 match)";
  ok $e->supports('tool_choice_any'),   "k393: $m keeps tool_choice_any (no 5-5 / 5-2 match)";
}

# The wire: a forced `any` (and a named tool chat_request is handed directly)
# is dropped with a carp where the model rejects forced tool use; the tools stay.
for my $m ( @NO_FORCED_TOOL, qw( claude-fable-5-1 claude-mythos-5-1 ) ) {
  for my $tc ( { type => 'any' }, 'required', { type => 'tool', name => 'extract' } ) {
    my $label = ref $tc ? $tc->{type} : $tc;
    my ( $b, $drops ) = with_tool_choice_drops( sub {
      body( $m, tools => [$TOOL], tool_choice => $tc ) } );
    ok !exists $b->{tool_choice}, "k393: $m: forced tool_choice '$label' is off the wire";
    is scalar @{ $b->{tools} // [] }, 1, "k393: $m: the tools stay on the wire";
    is scalar @$drops, 1, "k393: $m: the '$label' drop carps";
  }
  # auto passes; parallel_tool_use still folds into an auto block.
  is_deeply body( $m, tools => [$TOOL], tool_choice => { type => 'auto' } )->{tool_choice},
    { type => 'auto' }, "k393: $m: tool_choice auto still reaches the wire";
  my ( $ptu, $ptu_drops ) = with_tool_choice_drops( sub {
    my $e = engine( model => $m, parallel_tool_use => 0 );
    $json->decode( $e->chat_request( $e->chat_messages('p'),
      tools => [$TOOL], tool_choice => { type => 'any' } )->content );
  } );
  is_deeply $ptu->{tool_choice}, { type => 'auto', disable_parallel_tool_use => JSON->true },
    "k393: $m: dropped forced choice + parallel_tool_use => auto block with the parallel switch";
}
{
  my ( $b, $drops ) = with_tool_choice_drops( sub {
    body( 'claude-haiku-5-5', tools => [$TOOL], tool_choice => { type => 'any' } ) } );
  is_deeply $b->{tool_choice}, { type => 'any' }, 'k393: haiku-5-5: forced any reaches the wire';
  is scalar @$drops, 0, 'k393: haiku-5-5: no drop carp';
}

# --- chat_f end to end (mocked transport) ------------------------------------
{
  my $reply = {
    id => 'msg_1', type => 'message', role => 'assistant', model => 'm',
    content => [ { type => 'text', text => '{"city":"Berlin"}' } ],
    stop_reason => 'end_turn', usage => { input_tokens => 1, output_tokens => 1 },
  };
  my $call = sub {
    my ( $m, %args ) = @_;
    my $mock = Test::MockAsyncHTTP->new(
      responses => [ Test::MockAsyncHTTP->mock_json_response($reply) ] );
    my $e = engine( model => $m, _async_http => $mock );
    my ( $r, $drops ) = with_tool_choice_drops( sub {
      $e->chat_f( messages => ['Which city?'], tools => [$TOOL], %args )->get } );
    my ($req) = $mock->requests;
    return ( $r, $json->decode( $req->content ), $drops );
  };

  # Forced named tool: ADR 0005 rewrite to native output_config.format + a
  # synthetic ToolCall, no tool_choice and no tools on the wire.
  for my $m (@NO_FORCED_TOOL) {
    my ( $r, $b ) = $call->( $m, tool_choice => { type => 'tool', name => 'extract' } );
    ok !exists $b->{tool_choice} && !exists $b->{tools},
      "k393: $m chat_f: forced named tool sends no tool_choice / tools";
    is $b->{output_config}{format}{type}, 'json_schema',
      "k393: $m chat_f: forced named tool rewritten to output_config.format";
    ok $r->tool_call && $r->tool_call->synthetic && $r->tool_call->name eq 'extract',
      "k393: $m chat_f: Response carries the synthetic extract ToolCall";
    is_deeply $r->tool_call_args('extract'), { city => 'Berlin' },
      "k393: $m chat_f: synthetic ToolCall arguments from the structured reply";
  }

  # Forced `any`: no rewrite exists, so the builder drops it with a carp.
  my ( undef, $any, $any_drops ) = $call->( 'claude-sonnet-5-5', tool_choice => { type => 'any' } );
  ok !exists $any->{tool_choice}, 'k393: sonnet-5-5 chat_f: forced any is off the wire';
  is scalar @$any_drops, 1, 'k393: sonnet-5-5 chat_f: the drop carps';

  # Haiku 5.5 keeps native forced tool use.
  my ( undef, $haiku ) = $call->( 'claude-haiku-5-5', tool_choice => { type => 'tool', name => 'extract' } );
  is_deeply $haiku->{tool_choice}, { type => 'tool', name => 'extract' },
    'k393: haiku-5-5 chat_f: forced named tool stays native';
  ok !exists $haiku->{output_config}, 'k393: haiku-5-5 chat_f: no output_config.format rewrite';
}

# --- streaming: chat_stream_request goes through the same gate ---------------
# Sabotage: remove the _gate_tool_choice call in _normalize_tool_params (shared
# by chat_request and chat_stream_request) and opus-5-5 streams `any` again.
{
  my $stream_body = sub {
    my ($m) = @_;
    my $e = engine( model => $m );
    return with_tool_choice_drops( sub {
      $json->decode( $e->chat_stream_request( $e->chat_messages('p'),
        tools => [$TOOL], tool_choice => { type => 'any' } )->content ) } );
  };
  my ( $opus, $opus_drops ) = $stream_body->('claude-opus-5-5');
  ok !exists $opus->{tool_choice}, 'k393: opus-5-5 stream: forced any is off the wire';
  is scalar @$opus_drops, 1, 'k393: opus-5-5 stream: the drop carps';
  my ( $haiku, $haiku_drops ) = $stream_body->('claude-haiku-5-5');
  is_deeply $haiku->{tool_choice}, { type => 'any' }, 'k393: haiku-5-5 stream: forced any stays';
  is scalar @$haiku_drops, 0, 'k393: haiku-5-5 stream: no drop carp';
}

# --- chat_with_tools_f: the loop's request carries no tool_choice ------------
# Pins only that the tool loop's turn request (build_tool_chat_request) sends no
# tool_choice at all; it passes with or without the k393 rows, which therefore
# cannot reach the loop.
for my $m (@NO_FORCED_TOOL) {
  my $e = engine( model => $m );
  my $b = $json->decode( $e->build_tool_chat_request(
    $e->chat_messages('p'), $e->format_tools( [ { name => 'extract',
      description => 'Extract', inputSchema => $TOOL_SCHEMA } ] ) )->content );
  ok !exists $b->{tool_choice}, "k393: $m tool loop turn: no tool_choice on the wire";
}

done_testing;

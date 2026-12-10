#!/usr/bin/env perl
# ABSTRACT: Langfuse ids and timestamps come out the same on the engine role and the plugin

use strict;
use warnings;

use Test2::Bundle::More;

use Langertha::Engine::OpenAI;
use Langertha::Plugin::Langfuse;
use Langertha::Role::Langfuse ();

# Langertha::Role::Langfuse (on the engine) and Langertha::Plugin::Langfuse stamp
# the same Langfuse events, so their ids and timestamps must be byte for byte the
# same: one formatter in the role, the plugin reusing it (k431). langfuse_timestamp
# is a public hook the sibling dists call (ADR 0028) and keeps its exact format;
# the k418 rounding of _langfuse_iso_after is covered in t/72_langfuse.t.

my $engine = Langertha::Engine::OpenAI->new(
  api_key             => 'testkey',
  model               => 'gpt-4o-mini',
  langfuse_public_key => 'pk-lf-test',
  langfuse_secret_key => 'sk-lf-test',
  langfuse_url        => 'https://langfuse.test.invalid',
);
my $plugin = Langertha::Plugin::Langfuse->new(
  host       => $engine,
  public_key => 'pk-lf-test',
  secret_key => 'sk-lf-test',
  url        => 'https://langfuse.test.invalid',
);

# Freeze the clock in both packages, whichever of them reads it.
my @now;
{
  no warnings qw( redefine prototype );
  *Langertha::Role::Langfuse::gettimeofday   = sub { @now };
  *Langertha::Plugin::Langfuse::gettimeofday = sub { @now };
}

sub plugin_stamp {
  $plugin->_batch( [] );
  $plugin->create_trace( name => 'stamp' );
  return $plugin->_batch->[-1]{timestamp};
}

subtest 'fixed instants render to the exact Langfuse stamp' => sub {
  my @cases = (
    [ [ 0, 0 ],                  '1970-01-01T00:00:00.000Z', 'epoch zero' ],
    [ [ 1735689600, 0 ],         '2025-01-01T00:00:00.000Z', 'whole second' ],
    [ [ 1735689600, 999 ],       '2025-01-01T00:00:00.000Z', 'sub-millisecond truncates' ],
    [ [ 1735689600, 1000 ],      '2025-01-01T00:00:00.001Z', 'one millisecond' ],
    [ [ 1735689600, 999_999 ],   '2025-01-01T00:00:00.999Z', 'last microsecond of the second' ],
    [ [ 1709208000, 500_000 ],   '2024-02-29T12:00:00.500Z', 'leap day' ],
    [ [ 1767225599, 999_999 ],   '2025-12-31T23:59:59.999Z', 'last instant of a year' ],
    [ [ 4102444799, 123_456 ],   '2099-12-31T23:59:59.123Z', 'far future' ],
  );
  for my $case (@cases) {
    my ( $instant, $want, $label ) = @$case;
    @now = @$instant;
    is( $engine->langfuse_timestamp,                    $want, "$label: engine langfuse_timestamp" );
    is( $engine->_langfuse_timestamp,                   $want, "$label: engine private alias" );
    is( Langertha::Role::Langfuse->langfuse_timestamp,  $want, "$label: role as a class" );
    is( $engine->_langfuse_iso_after( [@$instant], 0 ), $want, "$label: _langfuse_iso_after, zero delta" );
    is( plugin_stamp(),                                 $want, "$label: plugin event timestamp" );
  }
};

subtest 'engine, plugin and _langfuse_iso_after agree on a sweep of instants' => sub {
  srand(431);
  my $mismatch = 0;
  for ( 1 .. 2000 ) {
    @now = ( int( rand(4_102_444_800) ), int( rand(1_000_000) ) );
    my $engine_ts = $engine->langfuse_timestamp;
    my $plugin_ts = plugin_stamp();
    my $after_ts  = $engine->_langfuse_iso_after( [@now], 0 );
    next if $engine_ts eq $plugin_ts && $engine_ts eq $after_ts
         && $engine_ts =~ /\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/;
    diag "@now: engine $engine_ts, plugin $plugin_ts, iso_after $after_ts" if $mismatch++ < 5;
  }
  is( $mismatch, 0, 'all 2000 instants format identically' );
};

subtest 'trace ids and event ids: same seed, same ids on engine and plugin' => sub {
  my $uuid_v4 = qr/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/;
  @now = ( 1735689600, 0 );
  for my $seed ( 1, 42, 431, 65535 ) {
    srand($seed);
    my $engine_trace = $engine->langfuse_trace( name => 'ids' );
    my $engine_event = $engine->_langfuse_batch->[-1];
    srand($seed);
    my $plugin_trace = $plugin->create_trace( name => 'ids' );
    my $plugin_event = $plugin->_batch->[-1];
    like( $engine_trace, $uuid_v4, "seed $seed: engine trace id is a UUID v4" );
    is( $plugin_trace,        $engine_trace,        "seed $seed: plugin trace id matches" );
    like( $engine_event->{id}, $uuid_v4, "seed $seed: engine event id is a UUID v4" );
    is( $plugin_event->{id},  $engine_event->{id},  "seed $seed: plugin event id matches" );
    isnt( $engine_event->{id}, $engine_trace, "seed $seed: event id differs from trace id" );
  }
  srand(7);
  my $role_id = Langertha::Role::Langfuse->_langfuse_id;
  srand(7);
  is( $engine->_langfuse_id, $role_id, 'the role answers as a class and as an engine alike' );
};

done_testing;

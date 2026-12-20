#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);

use_ok('PDL::ML::Serve::MemoryGuard');
use_ok('PDL::ML::Serve::Adapter::Gemini');
use_ok('PDL::ML::Serve::Adapter::OpenAI');

subtest 'MemoryGuard read_meminfo and pressure checks' => sub {
    my ($fh, $tmp) = tempfile(UNLINK => 1);
    print {$fh} "MemTotal:       16384000 kB\nMemAvailable:    2048 kB\nSwapTotal:       1000 kB\nSwapFree:         500 kB\n";
    close $fh;

    my $mg   = PDL::ML::Serve::MemoryGuard->new(min_avail_kb => 1024, max_swap_pct => 80);
    my $info = $mg->read_meminfo($tmp);
    is($info->{MemAvailable}, 2048, 'read_meminfo parsed MemAvailable');
    is($info->{SwapTotal},    1000, 'read_meminfo parsed SwapTotal');
    is_deeply($mg->read_meminfo($tmp . '.missing'), {}, 'missing meminfo returns empty hashref');

    my ($ok, $msg) = $mg->check_pressure($info);
    ok($ok, 'healthy fixture passes');
    is($msg, 'ok', 'healthy message is ok');

    # Boundary: exact threshold passes
    my ($eq_ok) = $mg->check_pressure({ MemAvailable => 1024, SwapTotal => 1000, SwapFree => 200 });
    ok($eq_ok, 'exact threshold (MemAvailable == min, swap == 80%) passes');

    # No swap configured
    my ($noswap_ok) = $mg->check_pressure({ MemAvailable => 2048, SwapTotal => 0, SwapFree => 0 });
    ok($noswap_ok, 'SwapTotal == 0 does not divide by zero');

    # Low MemAvailable rejected
    my ($ok2, $msg2) = $mg->check_pressure({ MemAvailable => 512, SwapTotal => 1000, SwapFree => 900 });
    ok(!$ok2, 'low MemAvailable rejected');
    like($msg2, qr/low MemAvailable/, 'diagnostic mentions low MemAvailable');

    # High swap rejected
    my ($ok3, $msg3) = $mg->check_pressure({ MemAvailable => 4096, SwapTotal => 1000, SwapFree => 100 });
    ok(!$ok3, 'high swap rejected');
    like($msg3, qr/high swap usage/, 'diagnostic mentions high swap usage');

    # Disabled min_avail_kb => 0
    my $mg0 = PDL::ML::Serve::MemoryGuard->new(min_avail_kb => 0, max_swap_pct => 100);
    my ($ok4) = $mg0->check_pressure({ MemAvailable => 1, SwapTotal => 100, SwapFree => 0 });
    ok($ok4, 'min_avail_kb => 0 and max_swap_pct => 100 disable guards');
};

subtest 'Gemini adapter' => sub {
    my $gem = PDL::ML::Serve::Adapter::Gemini->new;

    # Wrapped request + systemInstruction + generationConfig
    my ($payload, $opts) = $gem->request_to_internal({
        request => {
            systemInstruction => { parts => [ { text => 'Be concise.' } ] },
            contents          => [ { role => 'USER', parts => [ { text => 'hi' } ] } ],
            generationConfig  => { maxOutputTokens => 64, temperature => 0.2, topP => 0.9, topK => 40 },
        },
    });
    is(scalar(@$payload), 2, 'systemInstruction prepended');
    is($payload->[0]{role}, 'system', 'first message role is system');
    is($payload->[1]{role}, 'user', 'normalized USER -> user');
    is($opts->{max_tokens},  64,  'extracted max_tokens');
    is($opts->{temperature}, 0.2, 'extracted temperature');
    is($opts->{top_p},       0.9, 'extracted top_p');
    is($opts->{top_k},       40,  'extracted top_k');

    # Plain prompt fallback
    my ($p2, $o2) = $gem->request_to_internal({ prompt => 'plain prompt' });
    is($p2, 'plain prompt', 'plain prompt passthrough');
    is_deeply($o2, {}, 'empty generationConfig yields empty opts');

    # Full response + usage
    my $resp = $gem->internal_to_response('hello', { prompt_tokens => 5, completion_tokens => 3, total_tokens => 8 });
    is($resp->{candidates}[0]{content}{parts}[0]{text}, 'hello', 'Gemini response formatted');
    is($resp->{usageMetadata}{totalTokenCount}, 8, 'usageMetadata populated');

    # Streaming chunks: non-final omits finishReason; final sets STOP + usageMetadata
    my $c1 = $gem->internal_to_stream_chunk('hel', undef, 0);
    ok(!exists $c1->{candidates}[0]{finishReason}, 'non-final chunk omits finishReason');
    ok(!exists $c1->{usageMetadata}, 'non-final chunk without usage omits usageMetadata');
    my $c2 = $gem->internal_to_stream_chunk('lo', { prompt_tokens => 1, completion_tokens => 2, total_tokens => 3 }, 1);
    is($c2->{candidates}[0]{finishReason}, 'STOP', 'final chunk sets finishReason STOP');
    is($c2->{usageMetadata}{totalTokenCount}, 3, 'final chunk includes usageMetadata');
};

subtest 'OpenAI adapter' => sub {
    my $oai   = PDL::ML::Serve::Adapter::OpenAI->new(model => 'gemma4');
    my $chat1 = $oai->format_chat_response('world');
    my $chat2 = $oai->format_chat_response(undef, model => 'custom', id => 'fixed-id');
    is($chat1->{choices}[0]{message}{content}, 'world', 'OpenAI chat completion formatted');
    is($chat1->{model}, 'gemma4', 'uses default model');
    isnt($chat1->{id}, $oai->format_chat_response('x')->{id}, 'generated ids are unique within same second');
    is($chat2->{id}, 'fixed-id', 'custom id respected');
    is($chat2->{model}, 'custom', 'override model respected');
    is($chat2->{choices}[0]{message}{content}, '', 'undef text coerces to empty string');
};

done_testing();

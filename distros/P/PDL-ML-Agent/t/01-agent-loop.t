#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile tempdir);
use File::Spec;
use JSON::PP qw(decode_json);
use PDL::ML::Agent;

subtest 'ToolRegistry schemas, approval hook, truncation, and core tools' => sub {
    my $dir  = tempdir(CLEANUP => 1);
    my $file = File::Spec->catfile($dir, 'sample.txt');

    my $tools = PDL::ML::Agent::ToolRegistry->new(
        max_output    => 16,
        approval_hook => sub { my ($name, $args) = @_; return $name ne 'write_file' || ($args->{path} // '') eq $file; },
    );
    $tools->register_core_tools(root => $dir);
    $tools->register(
        name    => 'boom',
        execute => sub { die "tool boom\n" },
    );
    $tools->register(
        name    => 'big',
        execute => sub { return 'A' x 100 },
    );

    my %by_name = map { $_->{name} => $_ } @{ $tools->schemas };
    is_deeply($by_name{read_file}{input_schema}{required},  [ 'path' ],            'read_file declares required path schema');
    is_deeply($by_name{write_file}{input_schema}{required}, [ 'path', 'content' ], 'write_file declares required schema');

    my $denied = $tools->execute('write_file', { path => '/tmp/nope', content => 'x' });
    ok(!$denied->{ok}, 'approval hook blocked unapproved write_file');

    my $w = $tools->execute('write_file', { path => $file, content => 'hello' });
    ok($w->{ok}, 'approved write_file succeeded');
    my $r = $tools->execute('read_file', { path => $file });
    is($r->{output}, 'hello', 'read_file round-trip');

    my $outside_dir = tempdir(CLEANUP => 1);
    my $outside_file = File::Spec->catfile($outside_dir, 'target.txt');
    open my $ofh, '>:raw', $outside_file or die $!;
    print {$ofh} 'orig';
    close $ofh;

    my $esc = $tools->execute('read_file', { path => $outside_file });
    ok(!$esc->{ok} && $esc->{error} =~ /escapes root/, 'read_file blocks path outside root');

    my $no_hook = PDL::ML::Agent::ToolRegistry->new;
    $no_hook->register_core_tools(root => $dir);
    my $fail_closed = $no_hook->execute('write_file', { path => $file, content => 'x' });
    ok(!$fail_closed->{ok} && $fail_closed->{error} =~ /no approval_hook/, 'mutating tool fails closed without approval_hook');

    # Regression tests: trailing .., existing symlink, and dangling symlink
    my $allow_all = PDL::ML::Agent::ToolRegistry->new(approval_hook => sub { 1 });
    $allow_all->register_core_tools(root => $dir);

    my $dotdot = $allow_all->execute('write_file', { path => "$dir/..", content => 'x' });
    ok(!$dotdot->{ok} && $dotdot->{error} =~ /disallowed trailing/, 'write_file rejects trailing ..');

    SKIP: {
        skip 'symlink is unimplemented on MSWin32', 3 if $^O eq 'MSWin32';
        my $existing_link = File::Spec->catfile($dir, 'existing_link.txt');
        symlink($outside_file, $existing_link) or die "symlink failed: $!";
        my $sym_exist = $allow_all->execute('write_file', { path => $existing_link, content => 'pwn' });
        ok(!$sym_exist->{ok} && $sym_exist->{error} =~ /Symlink/, 'write_file rejects existing symlink');

        my $dangling_target = File::Spec->catfile($outside_dir, 'dangling_target.txt');
        my $dangling_link   = File::Spec->catfile($dir, 'dangling_link.txt');
        symlink($dangling_target, $dangling_link) or die "symlink failed: $!";
        my $sym_dang = $allow_all->execute('write_file', { path => $dangling_link, content => 'pwn' });
        ok(!$sym_dang->{ok} && $sym_dang->{error} =~ /Symlink/, 'write_file rejects dangling symlink');
        ok(!-e $dangling_target, 'dangling symlink target was not created');
    }

    my $unk = $tools->execute('no_such_tool', {});
    ok(!$unk->{ok}, 'unknown tool returns ok => 0');
    like($unk->{error}, qr/Unknown tool/, 'unknown tool error message');

    my $err = $tools->execute('boom', {});
    ok(!$err->{ok}, 'throwing tool caught cleanly');
    like($err->{error}, qr/tool boom/, 'exception message preserved');

    my $trunc = $tools->execute('big', {});
    ok($trunc->{ok}, 'oversized output succeeds');
    like($trunc->{output}, qr/\A A{16}\n\.\.\.\[truncated\]\z/x, 'output truncated at max_output');
};

subtest 'Context compaction preserves system prompt and avoids orphaned tool messages' => sub {
    my $ctx = PDL::ML::Agent::Context->new(max_chars => 60);
    $ctx->append({ role => 'system',    content => 'sys' });
    $ctx->append({ role => 'assistant', content => '', tool_calls => [ { id => 'c1', name => 'x', arguments => { a => '1' x 40 } } ] });
    $ctx->append({ role => 'tool',      tool_call_id => 'c1', name => 'x', content => 'result-1' });
    $ctx->append({ role => 'user',      content => 'next question ' . ('z' x 40) });

    my $msgs = $ctx->messages;
    is($msgs->[0]{role}, 'system', 'system prompt preserved at index 0');
    ok(!(grep { ($_->{role} // '') eq 'tool' } @$msgs), 'orphaned tool message dropped with its assistant turn');
};

subtest 'Agent Loop multi-turn, object provider, max_steps, and Trace JSONL' => sub {
    my (undef, $transcript) = tempfile(UNLINK => 1);
    my (undef, $trace_file) = tempfile(UNLINK => 1);
    my $ctx   = PDL::ML::Agent::Context->new(max_chars => 2000, transcript_path => $transcript);
    my $trace = PDL::ML::Agent::Trace->new(path => $trace_file);
    my $tools = PDL::ML::Agent::ToolRegistry->new;
    $tools->register(
        name    => 'add',
        execute => sub { my ($a) = @_; return ($a->{x} // 0) + ($a->{y} // 0); },
    );

    my $turn = 0;
    my $loop = PDL::ML::Agent::Loop->new(
        tools   => $tools,
        context => $ctx,
        trace   => $trace,
        provider => sub {
            my ($msgs, $schemas) = @_;
            $turn++;
            if ($turn == 1) {
                return { tool_calls => [ { id => 'c1', name => 'add', arguments => { x => 20, y => 22 } } ] };
            }
            return { text => 'The sum is 42.' };
        },
    );

    my $out = $loop->run('What is 20 + 22?');
    is($out->{status}, 'completed', 'agent loop completed');
    is($out->{steps},  2,           'completed in 2 steps');
    is($out->{text},   'The sum is 42.', 'returned final answer');
    is(scalar(@{ $trace->events }), 2, 'recorded 2 trace events');

    open my $tfh, '<:raw', $trace_file or die $!;
    my @tlines = <$tfh>;
    close $tfh;
    is(scalar(@tlines), 2, 'wrote 2 JSONL trace lines');
    is(decode_json($tlines[0])->{tool_calls}, 1, 'trace line 1 recorded 1 tool_call');

    # Object provider (->chat) + max_steps_exceeded
    my $obj_prov = bless {}, 'MockChatProvider';
    {
        no strict 'refs';
        *{'MockChatProvider::chat'} = sub {
            return { tool_calls => [ { id => 'loop', name => 'add', arguments => { x => 1, y => 1 } } ] };
        };
    }
    my $bounded = PDL::ML::Agent::Loop->new(
        provider  => $obj_prov,
        tools     => $tools,
        max_steps => 3,
    );
    my $over = $bounded->run('loop forever');
    is($over->{status}, 'max_steps_exceeded', 'max_steps guardrail stops infinite tool loops');
    is($over->{steps},  3,                    'stopped at max_steps == 3');
};

done_testing();

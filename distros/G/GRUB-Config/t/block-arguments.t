use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my (@seen, $saved, @resumed);
my $runtime = GRUB::Config::Runtime->new(
    variables => { command => 'runblock' },
    dispatch_command => sub ($env, $request, $context) {
        my $name = $request->{name};
        if ($name eq 'save') {
            $saved = $request->{block};
            push @seen, ['save', $request->{argv}];
            return { status => 0 };
        }
        if ($name eq 'runblock' || $name eq 'again' || $name eq 'saved') {
            my $block = $name eq 'saved' ? $saved : $request->{block};
            my $count = $name eq 'again' ? 2 : 1;
            my $resume;
            $resume = sub ($env, $result, $context) {
                push @resumed, $result->{status};
                return { action => { type => 'execute_block', block => $block, resume => $resume } }
                    if --$count;
                return { status => 0 };
            };
            return { action => { type => 'execute_block', block => $block, resume => $resume } };
        }
        return { type => 'unhandled' } if $name eq 'f';
        push @seen, [$name, $request->{argv}];
        return { status => $name eq 'fail' ? 7 : 0 };
    },
);

my $source = <<'GRUB';
save alpha {
  # retain source spelling, including a quoted brace
  record '}' "$1"
  runblock { record nested; }
}
GRUB
my $ast = GRUB::Config::Parser->parse($source);
my $node = $ast->{body}{items}[0]{statement};
is($node->{block}{source}, <<'BLOCK' =~ s/\n\z//r, 'preserves exact source including comments and nested braces');
{
  # retain source spelling, including a quoted brace
  record '}' "$1"
  runblock { record nested; }
}
BLOCK
my $program = GRUB::Config::Compiler->compile($ast);
is($program->{version}, 5, 'uses version 5');
$runtime->run($program);
is(\@seen, [['save', ['alpha', $node->{block}{source}]]], 'handler receives block source without executing it');
@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f { saved; }
f dynamic
GRUB
is(\@seen, [['record', ['}', 'dynamic']], ['record', ['nested']]],
    'retained block and nested blocks execute later in the current positional scope');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
$command { record dynamic; }
again { record twice; fail; }
record after
GRUB
is(\@seen, [['record', ['dynamic']], ['record', ['twice']], ['fail', []],
    ['record', ['twice']], ['fail', []], ['record', ['after']]],
    'expanded command names and repeated execution schedule without recursion');
is(\@resumed, [0, 7, 7], 'continuations receive each block status');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  runblock { record "$1"; shift; setparams changed; record "$1"; }
  record "$1"
  runblock { record before; return 7; record bad; }
  record bad
}
f original next
record "$?"
GRUB
is(\@seen, [['record', ['original']], ['record', ['changed']], ['record', ['changed']],
    ['record', ['before']], ['record', ['0']]],
    'blocks share caller scope and return skips the remainder after the handler resumes');
is(\@resumed, [0, 7], 'return status reaches continuation before command completes');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
for x in a b; do
  runblock { record "$x"; break; record bad; }
  record bad
done
record end
for x in a b; do
  runblock { continue; record bad; }
  record bad
done
record done
GRUB
is(\@seen, [['record', ['a']], ['record', ['end']], ['record', ['done']]],
    'loop transfers cross block boundaries without executing skipped commands');
is(\@resumed, [0, 0, 0], 'loop transfers resume each handler before propagation');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
for x in one; do
  runblock { runblock { break; }; record bad; }
  record bad
done
record end
GRUB
is(\@seen, [['record', ['end']]], 'nested handlers resume in order before a break leaves both blocks');
is(\@resumed, [0, 0], 'nested block continuations both run');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
function f { record "$1"; }
f { record not-executed; }
! runblock { fail; }
record "$?"
runblock { for x in one two; do record "$x"; break; done; record inner-end; }
GRUB
is(\@seen, [['record', ['{ record not-executed; }']], ['fail', []], ['record', ['1']],
    ['record', ['one']], ['record', ['inner-end']]],
    'functions receive block source, negation applies to handler status, and internal breaks stay local');
is(\@resumed, [7, 0], 'continuations run for negated commands and internal loops');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
for x in one; do
  runblock { for y in two; do runblock { break 2; }; record bad; done; record bad; }
  record bad
done
record end
GRUB
is(\@seen, [['record', ['end']]], 'multi-level break unwinds nested block and loop frames');
is(\@resumed, [0, 0], 'all crossed continuations run for a multi-level break');

@seen = ();
@resumed = ();
$runtime->run(compile_text(<<'GRUB'));
for x in one; do
  again { record once; break; }
  record bad
done
record end
GRUB
is(\@seen, [['record', ['once']], ['record', ['end']]],
    're-execution requested during a pending break does not execute block statements');
is(\@resumed, [0, 0], 'handler can finish repeated scheduling before pending break propagates');

my (@source_seen, $source_block);
my $source_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @source_seen, $request->{argv};
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        $source_block = $context->block;
        return { action => { type => 'execute_block', block => $source_block,
            resume => sub ($env, $result, $ctx) {
                is($ctx->block, $source_block, 'continuation context exposes the executed capability');
                return { status => $result->{status} };
            } } };
    },
);
$source_runtime->run(compile_text('function f { source { record "$1"; }; }' . "\nf shared\n"));
is(\@source_seen, [['shared']], 'source handler can schedule its block in the caller scope');

my $boot_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { status => 0, action => { type => 'boot', observation => {} } }
            if $request->{name} eq 'boot';
        return { action => { type => 'execute_block', block => $request->{block},
            resume => sub { die 'boot must not resume handler' } } };
    },
);
is($boot_runtime->run(compile_text("runblock { boot; }\n"))->{outcome}, 'boot_requested',
    'boot terminates without resuming the handler');

my $limited = GRUB::Config::Runtime->new(
    limits => { frames => 1 },
    dispatch_command => sub ($env, $request, $context) {
        return { action => { type => 'execute_block', block => $request->{block}, resume => sub { { status => 0 } } } };
    },
);
like('' . dies { $limited->run(compile_text("runblock { }\n")) },
    qr/limit: frame limit exceeded/, 'block frames obey run-wide limits');

my $bad_resume = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { action => { type => 'execute_block', block => $request->{block},
            resume => sub { die "resume failed\n" } } };
    },
);
my $exception = dies { $bad_resume->run(compile_text("runblock { }\n")) };
like("$exception", qr/callback: block continuation failed: resume failed/, 'continuation exceptions are surfaced');

my $bad = compile_text("runblock { record x; }\n");
my ($record) = grep { ref($_) eq 'HASH' && exists $_->{block} } $bad->{constants}->@*;
$record->{block}{address} = 0;
like('' . dies { $runtime->run($bad) }, qr/invalid_ir/, 'rejects block entry overlapping main code');
$bad = compile_text("runblock { record x; }\n");
($record) = grep { ref($_) eq 'HASH' && exists $_->{block} } $bad->{constants}->@*;
delete $record->{block}{source};
like('' . dies { $runtime->run($bad) }, qr/invalid_ir.*command block/, 'validates block without ordinary operands');

my $other = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { action => { type => 'execute_block', block => $saved, resume => sub { { status => 0 } } } };
    },
);
like('' . dies { $other->run(compile_text("runblock\n")) },
    qr/callback: invalid block capability/, 'rejects capability belonging to another environment');

done_testing;

use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my (@seen, %source);
my $rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} =~ /\A(?:f|g)\z/;
        die "intentional error\n" if $request->{name} eq 'explode';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => $request->{name} eq 'fail' ? 7 : 0 };
    },
    source_command => sub ($env, $argv, $context) {
        die "unknown source\n" if !exists $source{$argv->[0]};
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text($source{$argv->[0]}),
        ) } };
    },
    select_menu => sub ($items, $selected, $context) { return { type => 'item', key => $items->[0]{key} } },
);

$source{child} = <<'GRUB';
return 7; record skipped
record next; record skipped
record final
GRUB
$rt->run(compile_text(<<'GRUB'));
function f { source child; record skipped; }
f
record caller
GRUB
is(\@seen, [['record', ['next']], ['record', ['final']], ['record', ['caller']]],
    'source loader proceeds through units; return skips remaining commands in each unit');

@seen = ();
$source{child} = <<'GRUB';
return 7
g; record after_g
record final; record after_final
GRUB
$rt->run(compile_text(<<'GRUB'));
function g { record g_first; record skipped; }
function f { source child; record after_source; }
f
GRUB
is(\@seen, [
    ['record', ['g_first']], ['record', ['after_g']], ['record', ['final']],
    ['record', ['after_final']], ['record', ['after_source']],
], 'called function inherits the flag and clears it on completion');

@seen = ();
$source{inner} = "return 3; record skipped\n";
$source{outer} = "source inner; record skipped\nrecord later; record skipped\n";
$rt->run(compile_text("function f { source outer; record skipped; }\n! f\nrecord \"\$?\"\n"));
is(\@seen, [['record', ['later']], ['record', ['1']]],
    'nested sources share return state and function-call negation is applied on completion');

@seen = ();
$rt->run(compile_text(<<'GRUB'));
function f {
  while return 5; do record skipped; done
  record skipped
}
f
record "$?"
function f {
  for x in one two; do return 4; record skipped; done
  record skipped
}
f
record "$?"
GRUB
is(\@seen, [['record', ['5']], ['record', ['4']]],
    'condition and loop-body return checks preserve status and execute cleanup');

@seen = ();
$rt->run(compile_text(<<'GRUB'));
function f { if return 2; then record skipped; else record skipped; fi; record skipped; }
f
record "$?"
GRUB
is(\@seen, [['record', ['2']]], 'condition return bypasses both branches');

@seen = ();
$source{child} = <<'GRUB';
! return 7; record skipped
g; function g { record inherited; record skipped; }
record resumed; record second
GRUB
$rt->run(compile_text("function f { source child; record parent; }\nf\n"));
is(\@seen, [
    ['record', ['inherited']], ['record', ['resumed']],
    ['record', ['second']], ['record', ['parent']],
], 'return negation does not clear the flag; later-unit registrations still execute');

@seen = ();
$rt->run(compile_text(<<'GRUB'));
function f { return bad; record invalid; return 0; record skipped; }
f
record "$?"
GRUB
is(\@seen, [['record', ['invalid']], ['record', ['0']]],
    'invalid return does not set the flag; zero-status return does');

@seen = ();
$rt->run(compile_text(<<'GRUB'));
menuentry title {
  return 2; record skipped
  record later; record skipped
}
GRUB
$rt->boot_menu;
is(\@seen, [['record', ['later']]], 'menu execution advances to later units with the flag retained');
$rt->run(compile_text("record reset_one; record reset_two\n"));
is([@seen[-2, -1]], [['record', ['reset_one']], ['record', ['reset_two']]],
    'menu return flag is released at execution-scope exit');

@seen = ();
$source{child} = "return 2\nexplode\n";
like('' . dies { $rt->run(compile_text("function f { source child; }\nf\n")) },
    qr/intentional error/, 'callback errors remain explicit during return propagation');
$rt->run(compile_text("record first; record second\n"));
is(\@seen, [['record', ['first']], ['record', ['second']]],
    'local execution binding releases the flag after an exception');

my $bad = compile_text("record one\nrecord two\n");
$bad->{code}[1][1] = scalar $bad->{code}->@*;
like('' . dies { $rt->run($bad) }, qr/invalid_ir/, 'invalid return-check targets are rejected');
my $cross = compile_text("record one\nfunction f { record body; }\n");
$cross->{code}[1][1] = $cross->{constants}[1]{address};
like('' . dies { $rt->run($cross) }, qr/invalid_ir.*branch crosses/,
    'return checks cannot jump into another frame range');

done_testing;

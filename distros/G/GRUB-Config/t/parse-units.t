use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub parse_text ($text) { GRUB::Config::Parser->parse($text) }
sub compile_text ($text) { GRUB::Config::Compiler->compile(parse_text($text)) }

my $ast = parse_text(<<'GRUB');
# comment
record one; record two
if yes; then
  record three
fi; record four
record "multi
line"; record five
record continued\
word
GRUB
is($ast->{body}{units}, [
    { start => 0, end => 0 },
    { start => 0, end => 2 }, { start => 2, end => 4 },
    { start => 4, end => 6 }, { start => 6, end => 7 },
], 'top-level units respect continuations, quotes, and nested constructs');

my $menu_ast = parse_text("menuentry title {\nrecord one; record two\nrecord three\n}\n");
is($menu_ast->{body}{items}[0]{statement}{body}{units},
    [{ start => 0, end => 0 }, { start => 0, end => 2 }, { start => 2, end => 3 }],
    'menu source retains its own unit boundaries');
is(parse_text("# only a comment\n\n")->{body}{units},
    [{ start => 0, end => 0 }, { start => 0, end => 0 }], 'empty lines retain empty units');
is(parse_text('')->{body}{units}, [], 'empty input has no AST units');

my @seen;
my $runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => $request->{name} eq 'fail' ? 7 : 0 };
    },
);
$runtime->run(compile_text(<<'GRUB'));
fail
f "$?"; function f { record "$1"; }
GRUB
is(\@seen, [['fail', []], ['record', ['7']]],
    'a same-unit function is registered before commands without changing status');

@seen = ();
$runtime->run(compile_text("fail\nfunction f { record replaced; }\nrecord \"\$?\"\n"));
is(\@seen, [['fail', []], ['record', ['7']]], 'a definition-only unit preserves the incoming status');

@seen = ();
my $fresh = GRUB::Config::Runtime->new(dispatch_command => sub ($env, $request, $context) {
    return { type => 'unhandled' } if $request->{name} eq 'f';
    push @seen, $request->{name};
    return { status => 0 };
});
like('' . dies { $fresh->run(compile_text("f\nfunction f { record later; }\n")) },
    qr/unsupported: unknown command f/, 'later-unit functions are unavailable earlier');
is(\@seen, [], 'later definition was not executed');

@seen = ();
$runtime->run(compile_text('f; function f { record first; }; function f { record second; }' . "\n"));
is(\@seen, [['record', ['second']]], 'last same-unit function definition takes effect');

@seen = ();
my $menu_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    select_menu => sub ($items, $selected, $context) { return { type => 'item', key => $items->[0]{key} } },
);
$menu_rt->run(compile_text("menuentry title { f; function f { record menu; }; }\n"));
$menu_rt->boot_menu;
is(\@seen, [['record', ['menu']]], 'menu body registers same-unit definitions before its commands');

@seen = ();
my $source_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        my $child = GRUB::Config::Runtime->new_child(
            parent => $context->interpreter,
            opcodes => compile_text("f; function f { record child; }\n"),
        );
        return { action => { type => 'execute_child', child => $child } };
    },
);
$source_rt->run(compile_text("source file\n"));
is(\@seen, [['record', ['child']]], 'sourced programs use their own unit boundaries');

my $program = compile_text("record one; record two\nrecord three\nmenuentry x { record four\nrecord five; }\n");
is(scalar($program->{parse_units}->@*), 5, 'IR records main and deferred menu unit boundaries');
is($program->{parse_units}[0]{start}, 0, 'first unit starts at entry');
is($program->{parse_units}[0]{end}, 4, 'same-line commands share a unit');
$runtime->run($program);
pass('valid unit metadata is accepted by the runtime');
my $empty_program = compile_text("\nrecord one\n\nrecord two\n\n");
is($empty_program->{parse_units}, [
    { start => 0, end => 0 }, { start => 0, end => 2 },
    { start => 2, end => 2 }, { start => 2, end => 4 }, { start => 4, end => 4 },
], 'IR preserves empty units as zero-length ranges');
$runtime->run($empty_program);
pass('runtime accepts empty unit ranges');
my $empty_only = compile_text("\n# comment\n");
$runtime->run($empty_only);
is([map { $_->{end} - $_->{start} } $empty_only->{parse_units}->@*], [0, 0, 1],
    'empty-only input retains empty ranges and a synthetic instruction range');

my $missing = parse_text("record one\n");
delete $missing->{body}{units};
like(dies { GRUB::Config::Compiler->compile($missing) }, qr/units.*expected array/,
    'compiler rejects AST without unit boundaries');
my $bad = parse_text("record one; record two\n");
$bad->{body}{units} = [{ start => 0, end => 1 }, { start => 1, end => 2 }];
like(dies { GRUB::Config::Compiler->compile($bad) }, qr/unit boundary disagrees/,
    'compiler rejects boundaries inconsistent with separators');
for my $invalid ([], [{ start => 0, end => 999 }], [{ start => 1, end => 2 }]) {
    my $bad_ir = compile_text("record one\n");
    $bad_ir->{parse_units} = $invalid;
    like('' . dies { $runtime->run($bad_ir) }, qr/invalid_ir.*parse unit/,
        'runtime rejects malformed unit metadata');
}
my $old_ir = compile_text("record one\n");
$old_ir->{version} = 4;
like('' . dies { $runtime->run($old_ir) }, qr/invalid_ir.*header/, 'version 4 IR is rejected');
delete $old_ir->{parse_units};
$old_ir->{version} = 5;
like('' . dies { $runtime->run($old_ir) }, qr/invalid_ir.*header/, 'unit metadata is required');

done_testing;

use v5.38;
use Test2::V0;
use Storable qw(dclone);
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my @seen;
my $runtime = GRUB::Config::Runtime->new(
    variables => { greeting => 'hello world' },
    dispatch_command => sub ($env, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 1 } if $request->{name} eq 'no';
        return { status => 0 } if $request->{name} eq 'yes' || $request->{name} eq 'record';
        return { type => 'unhandled' };
    },
);
my $result = $runtime->run(compile_text('record "$greeting"; no && record bad || yes' . "\n"));
is(\@seen, [['record', ['hello world']], ['no', []], ['yes', []]],
    'expands quoted variables and honors conditional jumps');
is($result->{status}, 0, 'returns command status');
is($result->{state}{variables}{'?'}, '0', 'keeps special status variable current');

@seen = ();
my $condition_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => $request->{name} eq 'no' ? 7 : 1 };
    },
);
my $condition_result = $condition_runtime->run(compile_text('no; while check "$?"; do body; done' . "\n"));
is(\@seen, [['no', []], ['check', ['7']]], 'first while condition sees the preceding command status');
is($condition_result->{status}, 1, 'zero-iteration while retains its condition status');

@seen = ();
$runtime->run(compile_text("record (hd0) foo(bar) !\n"));
is(\@seen, [['record', ['(hd0)', 'foo(bar)', '!']]], 'passes parentheses and ! as command arguments');
is($runtime->run(compile_text("! yes\n"))->{status}, 1, 'negates successful command status');
is($runtime->run(compile_text("! no\n"))->{status}, 0, 'negates test-failure status');
is($runtime->run(compile_text(q{"!" yes} . "\n"))->{status}, 1, 'recognizes quoted modifier');
my $dynamic_bang = GRUB::Config::Runtime->new(
    variables => { modifier => '!' },
    dispatch_command => sub { return { status => 7 } },
);
is($dynamic_bang->run(compile_text("\$modifier example\n"))->{status}, 0,
    'recognizes an expanded modifier and converts other error statuses to success');
is($runtime->run(compile_text("!\n"))->{status}, 18, 'missing modified command returns bad-argument status');

@seen = ();
my $loop = compile_text("for item in one two; do record \$item; break; done\n");
$runtime->run($loop);
is(\@seen, [['record', ['one']]], 'runs loop control without executing input as Perl');

@seen = ();
my %source = (
    child => "record child\n",
);
my $source_runtime;
$source_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        if ($request->{name} eq 'setvar') {
            $env->set_var($request->{argv}[0], $request->{argv}[1]);
            return { status => 7 };
        }
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        die 'unknown source' if !exists $source{$argv->[0]};
        my $child = GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text($source{$argv->[0]}),
        );
        return { action => { type => 'execute_child', child => $child } };
    },
);
$source{child} = "setvar loaded yes\n";
my $sourced = $source_runtime->run(compile_text("source child\n"));
is($sourced->{status}, 7, 'source completion propagates child status');
is($sourced->{state}{variables}{loaded}, 'yes', 'source child shares environment with parent');
$source{child} = "break\n";
@seen = ();
$source_runtime->run(compile_text("for item in one two; do source child; record bad; done\nrecord end\n"));
is(\@seen, [['record', ['end']]], 'source loop control unwinds into the parent');
$source{child} = "setvar loaded yes\n";
is($source_runtime->run(compile_text("! source child\n"))->{status}, 0,
    'negation runs after a sourced child completes');
$source{child} = "break\n";
is($source_runtime->run(compile_text("for item in one; do ! source child; done\n"))->{status}, 1,
    'negation survives a source-to-parent loop transfer');
is($runtime->run(compile_text("for item in one; do ! break; done\n"))->{status}, 1,
    'negated loop control transfers with its inverted status');
is($runtime->run(compile_text("for item in one; do ! continue; done\n"))->{status}, 1,
    'negated continue preserves its status at for-loop exhaustion');
@seen = ();
is($runtime->run(compile_text('for item in one; do ! break 0; record "$?"; done' . "\n"))->{status}, 0,
    'negated invalid break falls through');
is(\@seen, [['record', ['0']]], 'negated bad-argument status is visible to the next command');
@seen = ();
$runtime->run(compile_text('for item in one; do ! break 00; record after; done' . "\n"));
is(\@seen, [['record', ['after']]], 'a zero-padded zero count does not transfer control');

my $legacy_pipeline = compile_text("record before\nrecord after\n");
push $legacy_pipeline->{constants}->@*, { stages => [{ address => 3 }, { address => 4 }] };
$legacy_pipeline->{code}[1] = [15, $legacy_pipeline->{constants}->$#*];
push $legacy_pipeline->{code}->@*, [8], [8];
push $legacy_pipeline->{source_map}->@*, { ast_path => '$.stage0' }, { ast_path => '$.stage1' };
@seen = ();
like('' . dies { $runtime->run($legacy_pipeline) }, qr/unsupported: pipeline opcode/,
    'rejects legacy pipeline opcode before execution');
is(\@seen, [], 'pipeline validation fails before dispatch');
like('' . dies { GRUB::Config::Runtime->new_child(parent => $runtime, opcodes => $legacy_pipeline) },
    qr/unsupported: pipeline opcode/, 'child constructor rejects legacy pipeline');

my $legacy_redirect = compile_text("record before\nrecord after\n");
push $legacy_redirect->{constants}[1]{operands}->@*, {
    type => 'redirection', operator => '>',
    target => { type => 'word', raw => 'log', parts => [{ type => 'text', raw => 'log' }] },
};
like('' . dies { $runtime->run($legacy_redirect) }, qr/unsupported: redirection operand/,
    'rejects legacy redirection operand before execution');
is(\@seen, [], 'redirection validation fails before dispatch');
like('' . dies { GRUB::Config::Runtime->new_child(parent => $runtime, opcodes => $legacy_redirect) },
    qr/unsupported: redirection operand/, 'child constructor rejects legacy redirection');
my $deferred_redirect = compile_text("record before\nfunction f { record after; }\n");
my ($deferred_command) = grep {
    ref($_) eq 'HASH' && ref($_->{name}) eq 'HASH'
        && $_->{operands}->@* && $_->{operands}[0]{raw} eq 'after'
} $deferred_redirect->{constants}->@*;
push $deferred_command->{operands}->@*, dclone($legacy_redirect->{constants}[1]{operands}[-1]);
like('' . dies { $runtime->run($deferred_redirect) }, qr/unsupported: redirection operand/,
    'rejects redirection in an uncalled deferred body');
is(\@seen, [], 'deferred-body validation happens before main dispatch');
my $control_redirect = compile_text("break\n");
push $control_redirect->{constants}[0]{command}{operands}->@*,
    dclone($legacy_redirect->{constants}[1]{operands}[-1]);
like('' . dies { $runtime->run($control_redirect) }, qr/unsupported: redirection operand/,
    'rejects redirection on loop-control opcode');
@seen = ();
$runtime->run(compile_text(qq{record 'a|b' "x>y" x\\<y\n}));
is(\@seen, [['record', ['a|b', 'x>y', 'x<y']]], 'passes quoted and escaped operators as arguments');
my $bad = compile_text("yes\n");
$bad->{code}[0][0] = 999;
my $invalid = dies { $runtime->run($bad) };
like("$invalid", qr/invalid_ir/, 'rejects unknown opcodes before execution');

@seen = ();
$runtime->run(compile_text("case foobar in 'foo*') record wrong ;; foo*) record match ;; esac\n"));
is(\@seen, [['record', ['match']]], 'case patterns distinguish quoted and wildcard characters');

my (@offers, @menu_commands);
my $menu_runtime = GRUB::Config::Runtime->new(
    variables => { default => 'advanced>debian' },
    dispatch_command => sub ($env, $request, $context) {
        push @menu_commands, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    select_menu => sub ($items, $selected, $context) {
        push @offers, [scalar(@$items), $selected ? $selected->{title} : undef, $context->path];
        die 'unresolved menu' if !$selected;
        return { type => 'item', key => $selected->{key} };
    },
);
$menu_runtime->run(compile_text(<<'GRUB'));
submenu Advanced --class debian --class=gnu --id advanced {
  menuentry Debian --id debian { record kernel; }
}
GRUB
is(\@menu_commands, [], 'menu bodies are deferred');
my $boot = $menu_runtime->boot_menu;
is(\@offers, [[1, 'Advanced', []], [1, 'Debian', ['menu-1']]],
    'resolves a path through a deferred submenu');
is(\@menu_commands, [['record', ['kernel']]], 'executes only the selected entry');
is($boot->{selected_key}, 'menu-2', 'returns selected runtime key');
is($boot->{state}{menus}{root}[0]{options}{class}, ['debian', 'gnu'], 'retains menu classes');
@offers = ();
$menu_runtime->boot_menu;
is(\@offers, [[1, 'Advanced', []], [1, 'Debian', ['menu-1']]],
    'reuses the submenu without duplicate registration');
is($menu_runtime->run(compile_text("record later\n"))->{selected_key}, undef,
    'a later configuration run does not report a previous selection');

my (@source_body_calls, $source_menu_item);
my $source_menu_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        push @source_body_calls, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    select_menu => sub ($items, $selected, $context) {
        $source_menu_item = $items->[0];
        return { type => 'item', key => $items->[0]{key} };
    },
);
$source_menu_runtime->run(compile_text(
    q{menuentry --users=admin,operator --unrestricted --hotkey=a --source 'record "$1" "$#"' From source arg} . "\n"
));
is(\@source_body_calls, [], '--source menu bodies remain deferred until selected');
$source_menu_runtime->boot_menu;
is(\@source_body_calls, [['record', ['From', '3']]],
    '--source body executes with the menu positional parameters');
is($source_menu_item->{options}{users}, 'admin,operator', 'preserves --users metadata');
is($source_menu_item->{options}{unrestricted}, 1, 'preserves --unrestricted metadata');
is($source_menu_item->{options}{hotkey}, 'a', 'preserves --hotkey metadata');

my (@submenu_source_calls, @submenu_offers);
my $submenu_source_runtime = GRUB::Config::Runtime->new(
    variables => { default => 'Advanced>Inner' },
    dispatch_command => sub ($env, $request, $context) {
        push @submenu_source_calls, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    select_menu => sub ($items, $selected, $context) {
        push @submenu_offers, [map { $_->{title} } @$items];
        return { type => 'item', key => $selected->{key} };
    },
);
$submenu_source_runtime->run(compile_text(
    q{submenu --source 'menuentry Inner { record "$1"; }' Advanced outer} . "\n"
));
$submenu_source_runtime->boot_menu;
is(\@submenu_offers, [['Advanced'], ['Inner']],
    '--source compiles submenu content as a deferred nested menu');
is(\@submenu_source_calls, [['record', ['Inner']]],
    'submenu source bodies retain menu positional arguments');

like('' . dies {
    my $runtime = GRUB::Config::Runtime->new(
        dispatch_command => sub { return { status => 0 } },
    );
    $runtime->run(compile_text(q{menuentry --source 'record bad' title { record bad; }} . "\n"));
}, qr/menu source and block body are mutually exclusive/,
    'rejects --source together with a brace-delimited body');
like('' . dies {
    my $runtime = GRUB::Config::Runtime->new(
        dispatch_command => sub { return { status => 0 } },
    );
    $runtime->run(compile_text("menuentry title\n"));
}, qr/menu entry requires a block or --source body/,
    'rejects a menu declaration without either supported body form');

my @menu_params;
my $param_menu = GRUB::Config::Runtime->new(
    variables => { default => 'advanced>debian', version => 'old' },
    dispatch_command => sub ($env, $request, $context) {
        if ($request->{name} eq 'change') {
            $env->set_var('version', 'new');
        } else {
            push @menu_params, [$request->{name}, $request->{argv}];
        }
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text('record "$1" "$2" "$#"' . "\n"),
        ) } };
    },
    select_menu => sub ($items, $selected, $context) {
        die 'unresolved menu' if !$selected;
        return { type => 'item', key => $selected->{key} };
    },
);
$param_menu->run(compile_text(<<'GRUB'));
submenu Advanced --id advanced outer {
  record "$1" "$2" "$#"
  menuentry Debian --class linux "$version" --id debian "two words" --custom -- --id {
    record "$1" "$2" "$3" "$4" "$5" "$#"
    source child
  }
  change
}
GRUB
$param_menu->boot_menu;
is(\@menu_params, [
    ['record', ['Advanced', 'outer', '2']],
    ['record', ['Debian', 'old', 'two words', '--custom', '--id', '5']],
    ['record', ['Debian', 'old', '5']],
], 'menu and source frames receive registration-time non-option arguments');

my $choice_calls = 0;
my $choice = GRUB::Config::Runtime->new(
    variables => { default => 'stale' },
    dispatch_command => sub { return { status => 0 } },
    select_menu => sub ($items, $selected, $context) {
        ++$choice_calls;
        return { type => 'input', input => { type => 'selector', value => '1' } } if !$selected;
        return { type => 'item', key => $selected->{key} };
    },
);
$choice->run(compile_text("menuentry one { yes; }\nmenuentry two { yes; }\n"));
is($choice->boot_menu->{selected_key}, 'menu-2', 'accepts replacement selector input');
is($choice_calls, 2, 'reoffers the menu after input');

my $script_calls = 0;
my $script_menu = GRUB::Config::Runtime->new(
    dispatch_command => sub { return { status => 0 } },
    compile_input => sub ($source) { compile_text($source) },
    select_menu => sub ($items, $selected, $context) {
        return { type => 'input', input => { type => 'script', source => "menuentry new { yes; }\n" } }
            if !$script_calls++;
        return { type => 'item', key => $items->[0]{key} };
    },
);
$script_menu->run(compile_text("yes\n"));
is($script_menu->boot_menu->{selected_key}, 'menu-1', 'executes explicitly compiled replacement input');

my $ambiguous;
my $duplicates = GRUB::Config::Runtime->new(
    variables => { default => 'duplicate' },
    dispatch_command => sub { return { status => 0 } },
    select_menu => sub ($items, $selected, $context) {
        $ambiguous = !defined $selected;
        $items->[0]{title} = 'changed snapshot';
        return { type => 'item', key => $items->[0]{key} };
    },
);
$duplicates->run(compile_text("menuentry duplicate { yes; }\nmenuentry duplicate { yes; }\n"));
my $duplicate_result = $duplicates->boot_menu;
ok($ambiguous, 'duplicate selector remains unresolved');
is($duplicate_result->{state}{menus}{root}[0]{title}, 'duplicate', 'menu callback receives snapshots');

my %handlers;
$handlers{insmod} = sub { $handlers{newcmd} = sub { return { status => 5 } }; return { status => 0 } };
my $dynamic = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if !$handlers{$request->{name}};
        return $handlers{$request->{name}}->();
    },
);
is($dynamic->run(compile_text("insmod module\nnewcmd\n"))->{status}, 5,
    'dispatch sees dynamically available commands');

$source{child} = "function childfunc { record defined; }\n";
@seen = ();
$source_runtime->run(compile_text("source child\nchildfunc\n"));
is(\@seen, [['childfunc', []]], 'recognized generic command takes precedence over function');
my $function_runtime;
$function_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'childfunc';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text($source{$argv->[0]}),
        ) } };
    },
);
@seen = ();
$function_runtime->run(compile_text("source child\nchildfunc\n"));
is(\@seen, [['record', ['defined']]], 'sourced function retains its owning program');
is($function_runtime->run(compile_text("function childfunc { no; }\n! childfunc\n"))->{status}, 1,
    'negation waits for function completion');

@seen = ();
$function_runtime->run(compile_text(<<'GRUB'));
function isolated { break; record in_function; }
for item in one two; do isolated; record after_function; done
GRUB
is(\@seen, [
    ['isolated', []],
    ['record', ['after_function']],
    ['isolated', []],
    ['record', ['after_function']],
], 'recognized dispatcher commands do not call function bodies');
my $scope_runtime = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'isolated';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
);
@seen = ();
$scope_runtime->run(compile_text(<<'GRUB'));
function isolated { break; record in_function; }
for item in one two; do isolated; record after_function; done
GRUB
is(\@seen, [
    ['record', ['in_function']], ['record', ['after_function']],
    ['record', ['in_function']], ['record', ['after_function']],
], 'function loop control cannot unwind the caller loop');

my $limit_runtime = GRUB::Config::Runtime->new(
    limits => { instructions => 3 },
    dispatch_command => sub { return { status => 0 } },
);
like('' . dies { $limit_runtime->run(compile_text("while yes; do yes; done\n")) },
    qr/limit.*instruction/s, 'instruction budget terminates looping code');
my $boot_error = GRUB::Config::Runtime->new(
    dispatch_command => sub { return { action => { type => 'boot', observation => {} } } },
);
like('' . dies { $boot_error->run(compile_text("yes\n")) },
    qr/callback.*boot status/s, 'boot actions require a valid status');
my $boot_request = GRUB::Config::Runtime->new(
    dispatch_command => sub { return { status => 0, action => {
        type => 'boot', observation => { kernel => '/vmlinuz' },
    } } },
);
my $boot_event = $boot_request->run(compile_text("boot\n"));
is($boot_event->{outcome}, 'boot_requested', 'boot callback terminates emulation');
is($boot_event->{observations}, [{ kernel => '/vmlinuz' }], 'retains simulated boot observation');

my $cause = bless {}, 'TestCallbackCause';
my $throwing = GRUB::Config::Runtime->new(
    dispatch_command => sub { die $cause },
);
my $callback_error = dies { $throwing->run(compile_text("yes\n")) };
is($callback_error->{kind}, 'callback', 'callback exceptions are structured');
ok($callback_error->{cause} == $cause, 'preserves callback exception identity');
is($callback_error->{pc}, 0, 'callback errors include instruction location');

my $recursive = GRUB::Config::Runtime->new(
    dispatch_command => sub { return { status => 0 } },
    source_command => sub ($env, $argv, $context) {
        my $child = GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text("yes\n"),
        );
        $child->run;
        return { status => 0 };
    },
);
like('' . dies { $recursive->run(compile_text("source x\n")) },
    qr/already running/, 'source callbacks cannot recursively execute a child');
is($recursive->run(compile_text("yes\n"))->{status}, 0, 'failed execution releases the environment');

my $cyclic = compile_text("yes\n");
$cyclic->{untrusted} = $cyclic;
like('' . dies { $runtime->run($cyclic) }, qr/invalid_ir.*cyclic/s, 'rejects cyclic IR');
my $object_ir = compile_text("yes\n");
$object_ir->{untrusted} = bless {}, 'TestRuntimeObject';
like('' . dies { $runtime->run($object_ir) }, qr/invalid_ir.*plain data/s, 'rejects objects in IR');
my $bad_body = compile_text("function f { yes; }\n");
$bad_body->{code}[-1][0] = 0;
like('' . dies { $runtime->run($bad_body) }, qr/invalid_ir/, 'rejects malformed deferred bodies');
my $bad_word = compile_text("yes\n");
$bad_word->{constants}[0]{name}{raw} = 'no';
like('' . dies { $runtime->run($bad_word) }, qr/invalid_ir.*word parts/s, 'rejects inconsistent word parts');

done_testing;

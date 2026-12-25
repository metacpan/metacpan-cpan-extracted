use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my (@seen, %sources);
my $runtime = GRUB::Config::Runtime->new(
    translations => { 'count $#' => 'count $#' },
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} =~ /\A(?:f|g)\z/;
        push @seen, [$request->{name}, $request->{argv}];
        return { status => $request->{name} eq 'fail' ? 7 : 0 };
    },
    source_command => sub ($env, $argv, $context) {
        die 'unknown source' if !exists $sources{$argv->[0]};
        my $child = GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text($sources{$argv->[0]}),
        );
        return { action => { type => 'execute_child', child => $child } };
    },
    select_menu => sub ($items, $selected, $context) {
        return { type => 'item', key => $items->[0]{key} };
    },
);

$sources{change} = 'shift; setparams "from source" tail' . "\n";
$runtime->run(compile_text(<<'GRUB'));
function g { shift; setparams nested; record "$1" "$#"; }
function f {
  record "$1" "$2" "$#"
  source change
  record "$1" "$2" "$#" $"count $#"
  g one two
  record "$1" "$2" "$#"
  for item; do record "$item"; done
  setparams
  record "$#"
}
f first second third
GRUB
is(\@seen, [
    ['record', ['first', 'second', '3']],
    ['record', ['from source', 'tail', '2', 'count 2']],
    ['record', ['nested', '1']],
    ['record', ['from source', 'tail', '2']],
    ['record', ['from source']], ['record', ['tail']],
    ['record', ['0']],
], 'source mutation is shared; nested function has independent positional state');

@seen = ();
$sources{nested} = "source change\n";
$runtime->run(compile_text('function f { source nested; record "$1" "$#"; }' . "\nf original\n"));
is(\@seen, [['record', ['from source', '2']]], 'nested sources share positional scope with the caller');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  shift 0x2
  record "$1" "$#"
  shift 0
  shift ""
  record "$1" "$#"
  shift 99
  record "$?" "$1" "$#"
  shift bad
  record "$?"
  shift 1 2
  record "$?"
  shift
  record "$#"
  shift
  record "$?"
}
f one two three
GRUB
is(\@seen, [
    ['record', ['three', '1']], ['record', ['three', '1']],
    ['record', ['18', 'three', '1']], ['record', ['18']], ['record', ['18']],
    ['record', ['0']], ['record', ['18']],
], 'shift handles counts and invalid input without modifying arguments');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  for item; do
    record "$item"
    shift
  done
  record "$#"
}
f a b c
GRUB
is(\@seen, [['record', ['a']], ['record', ['b']], ['record', ['c']], ['record', ['0']]],
    'positional iteration snapshots arguments before shifting');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  "shift" 01
  ! shift 4
  record "$?" "$1" "$#"
  setparams "" "two words"
  record "$1" "$2" "$#"
  return 0x7
}
f one two
record "$?"
GRUB
is(\@seen, [
    ['record', ['0', 'two', '1']], ['record', ['', 'two words', '2']], ['record', ['7']],
], 'quoted control names, negation, empty arguments and base-prefixed numbers work');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
shift invalid too many
record "$?"
setparams one
record "$?"
return
record "$?"
GRUB
is(\@seen, [['record', ['0']], ['record', ['17']], ['record', ['18']]],
    'controls outside a scope follow upstream status rules');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function g { fail; return; record bad; }
function f {
  g
  record "$?"
  for item in one; do return 7; record bad; done
  record bad
}
f
record "$?"
! f
record "$?"
GRUB
is(\@seen, [
    ['fail', []], ['record', ['7']], ['record', ['7']],
    ['fail', []], ['record', ['7']], ['record', ['0']],
], 'return preserves status, unwinds loops, and respects function negation');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function g { return 7; }
function f {
  for item in one; do
    ! g
    record "$?"
    break
  done
  record after
}
f
GRUB
is(\@seen, [['record', ['0']], ['record', ['after']]],
    'nested function return leaves caller loop intact');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  return bad
  record "$?"
  ! return bad
  record "$?"
  return 1x
  record "$?"
  return 1 extra
  record "$?"
  return 18446744073709551616
  record "$?"
  ! return 3
  record bad
}
f
record "$?"
GRUB
is(\@seen, [
    ['record', ['10']], ['record', ['0']], ['record', ['18']], ['record', ['18']],
    ['record', ['11']], ['record', ['0']],
], 'invalid return arguments fall through; negated valid return transfers');
like('' . dies { $runtime->run(compile_text("function f { return 2147483648; }\nf\n")) },
    qr/unsupported: return status outside signed 32-bit range/, 'large return status is explicit');
my $returned = $runtime->run(compile_text("function f { return 7; }\nf\n"));
is(ref($returned->{status}), '', 'return status remains a plain scalar');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
menuentry item more {
  shift
  record "$1" "$#"
  source change
  record "$1" "$2" "$#"
}
GRUB
$runtime->boot_menu;
is(\@seen, [['record', ['more', '1']], ['record', ['from source', 'tail', '2']]],
    'menu and source share mutable positional scope');

$sources{ret} = "return 2\n";
is($runtime->run(compile_text("function f { source ret; }\nf\n"))->{status}, 2,
    'return in source scope propagates to the function');
is($runtime->run(compile_text("record recovered\n"))->{status}, 0, 'a subsequent run starts with clean return state');
my $menu_return = GRUB::Config::Runtime->new(
    dispatch_command => sub { return { status => 0 } },
    select_menu => sub ($items, $selected, $context) { return { type => 'item', key => $items->[0]{key} } },
);
$menu_return->run(compile_text("menuentry only { return 2; }\n"));
is($menu_return->boot_menu->{status}, 2, 'return in menu scope is supported');

@seen = ();
$sources{ret} = 'return; record "$?"' . "\n";
$runtime->run(compile_text("source ret\n"));
is(\@seen, [['record', ['18']]], 'return in a source without a scope is a bad-argument status');

done_testing;

use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my (@seen, @patterns);
my ($glob_env, $glob_context);
my %matches = (
    '/boot/vmlinuz-*' => ['/boot/vmlinuz-2', '/boot/vmlinuz-1'],
    '/boot/?' => ['two words', '$untouched*?', ''],
    '/boot/\**' => ['/boot/*literal'],
    '/boot/\?*' => ['/boot/?literal'],
    '/boot/\\\\*' => ['/boot/\literal'],
    'cmd*' => ['record'],
);
my $rt = GRUB::Config::Runtime->new(
    variables => { pattern => '/boot/vmlinuz-*', protected => '*?',
        escaped => '/boot/\*', mixed => '/boot/\?*' },
    translations => { protected => '*?' },
    glob_expand => sub ($env, $pattern, $context) {
        die 'glob_expand requires list context' if !wantarray;
        ($glob_env, $glob_context) = ($env, $context);
        push @patterns, $pattern;
        return ($matches{$pattern} // [])->@*;
    },
    dispatch_command => sub ($env, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    source_command => sub ($env, $argv, $context) {
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text("record /boot/vmlinuz-*\n"),
        ) } };
    },
    select_menu => sub ($items, $selected, $context) {
        return { type => 'item', key => $items->[0]{key} };
    },
);
$rt->run(compile_text(<<'GRUB'));
record before /boot/vmlinuz-* /boot/? after
record "/boot/*" '/boot/?' /boot/\* "$pattern" $"protected" ""
record /boot/'*'* /boot/\?* /boot/\\*
record /boot/$"protected"* /boot/"$protected"*
record $pattern /absent/'*'? vmlinuz-*
cmd* by-name
source child
record $escaped $mixed
GRUB
is($glob_env->get_var('pattern'), '/boot/vmlinuz-*', 'callback receives shared environment');
isa_ok($glob_context->interpreter, ['GRUB::Config::Runtime']);
is(\@patterns, [
    '/boot/vmlinuz-*', '/boot/?', '/boot/\**', '/boot/\?*', '/boot/\\\\*',
    '/boot/\*\?*', '/boot/\*\?*', '/boot/vmlinuz-*', '/absent/\*?', 'vmlinuz-*',
    'cmd*', '/boot/vmlinuz-*', '/boot/\\\\\?*',
], 'only active wildcards invoke the callback; protected characters remain escaped');
is(\@seen, [
    ['record', ['before', '/boot/vmlinuz-2', '/boot/vmlinuz-1', 'two words', '$untouched*?', '', 'after']],
    ['record', ['/boot/*', '/boot/?', '/boot/*', '/boot/vmlinuz-*', '*?', '']],
    ['record', ['/boot/*literal', '/boot/?literal', '/boot/\literal']],
    ['record', ['/boot/*?*', '/boot/*?*']],
    ['record', ['/boot/vmlinuz-2', '/boot/vmlinuz-1', '/absent/*?', 'vmlinuz-*']],
    ['record', ['by-name']],
    ['record', ['/boot/vmlinuz-2', '/boot/vmlinuz-1']],
    ['record', ['/boot/\*', '/boot/\?*']],
], 'inserts complete results once in callback order, falls back, and shares with source children');

@seen = ();
@patterns = ();
my $result = $rt->run(compile_text(<<'GRUB'));
for x in /boot/vmlinuz-*; do record "$x"; done
menuentry Title /boot/vmlinuz-* { record "$1" "$2" "$3"; }
case cmd* in record) record selected;; esac
case anything in *) record pattern;; esac
GRUB
is(\@seen, [
    ['record', ['/boot/vmlinuz-2']], ['record', ['/boot/vmlinuz-1']],
    ['record', ['selected']], ['record', ['pattern']],
], 'loop lists expand and case patterns do not use filesystem globbing');
is(\@patterns, ['/boot/vmlinuz-*', '/boot/vmlinuz-*', 'cmd*'],
    'menu headers and single-value case selectors use the shared expansion path');
is($result->{state}{menus}{root}[0]{title}, 'Title', 'expanded menu header retains its title');
$rt->boot_menu;
is($seen[-1], ['record', ['Title', '/boot/vmlinuz-2', '/boot/vmlinuz-1']],
    'menu body receives all wildcard-expanded positional arguments');
like('' . dies { $rt->run(compile_text("/boot/vmlinuz-*\n")) },
    qr/expansion: expected exactly one expanded word/, 'multiple command-name matches are rejected');
like('' . dies { $rt->run(compile_text("case /boot/vmlinuz-* in x) record bad;; esac\n")) },
    qr/expansion: expected exactly one expanded word/, 'multiple selector matches are rejected');

my $literal_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($env, $request, $context) {
        is($request->{argv}, ['/boot/*?*', '/boot/\*'], 'absent callback preserves literal words without protection escapes');
        return { status => 0 };
    },
);
$literal_rt->run(compile_text(<<'GRUB'));
record /boot/'*?'* /boot/\\*
GRUB
like(dies { GRUB::Config::Runtime->new(dispatch_command => sub {}, glob_expand => []) },
    qr/glob_expand must be a callback/, 'constructor rejects invalid capability');
for my $bad (undef, [], {}) {
    my $invalid_rt = GRUB::Config::Runtime->new(
        dispatch_command => sub { die 'must not dispatch' },
        glob_expand => sub { return ($bad) },
    );
    my $error = dies { $invalid_rt->run(compile_text("record /*\n")) };
    isa_ok($error, ['GRUB::Config::Runtime::Error']);
    like("$error", qr/callback: glob_expand must return a list/, 'invalid result is not treated as no match');
    is($error->{pc}, 0, 'invalid result includes instruction location');
}
my $cause = bless {}, 'GlobFailure';
my $failing_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub { die 'must not dispatch' },
    glob_expand => sub { die $cause },
);
my $error = dies { $failing_rt->run(compile_text("record /*\n")) };
like("$error", qr/callback: glob_expand callback failed/, 'callback failure aborts expansion');
is($error->{cause}, $cause, 'original exception is preserved');
is($error->{ast_path}, '$.body.items[0].statement', 'callback failure includes AST location');

done_testing;

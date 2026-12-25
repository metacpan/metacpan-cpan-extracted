use v5.38;
use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;
use GRUB::Config::Runtime;

sub compile_text ($text) {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($text));
}

my $program = compile_text(<<'GRUB');
record $"Hello" pre$"second"$"Hello" '$"single"' \$"escaped" $""
for x in $"loop"; do record $x; done
case $"selector" in $"pattern") record matched;; esac
function f { record $"deferred"; }
menuentry $"title" { record $"body"; }
record $"literal $(not a substitution)" $"a\"b" $"back\\slash" $"line\
continued"
GRUB
is($program->{translatable_strings},
    ['Hello', 'second', '', 'loop', 'selector', 'pattern', 'title',
     'literal $(not a substitution)', 'a"b', 'back\\\\slash', 'linecontinued',
     'deferred', 'body'],
    'extracts unique message keys from all compiled word locations');

my $unsupported = compile_text('record $(echo $"hidden") $"visible"' . "\n");
is($unsupported->{translatable_strings}, ['visible'],
    'does not extract inside unsupported opaque substitutions');
my $nested = compile_text('record $(echo "$(echo $"hidden")" $"also hidden") $"outside"' . "\n");
is($nested->{translatable_strings}, ['outside'], 'skips nested opaque substitutions');
my $quoted = compile_text(<<'GRUB');
record "ordinary \$\"not translated\"" '$"also not translated"' \$"not-a-translation" $"real"
GRUB
is($quoted->{translatable_strings}, ['real'], 'ordinary quotes and escaped dollars are not translation segments');

my (@seen, $env);
my %initial = (
    'Hello' => 'Bonjour',
    'Hello $name' => 'Salut ${name}; $secret',
    'empty' => '',
    '' => 'empty key',
    'wild' => '*?',
);
my $rt = GRUB::Config::Runtime->new(
    translations => \%initial,
    variables => { name => 'Ada $secret', secret => 'hidden' },
    dispatch_command => sub ($environment, $request, $context) {
        $env = $environment;
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
);
$initial{Hello} = 'mutated';
$rt->run(compile_text(<<'GRUB'));
record pre$"Hello"post $"Hello $name" $"empty" $"" $"missing" $"wild"
GRUB
is(\@seen, [['record', ['preBonjourpost', 'Salut Ada $secret; ', '', 'empty key', 'missing', '*?']]],
    'expands quoted translations, falls back, and interpolates only allowed variables once');

@seen = ();
$rt->run(compile_text(<<'GRUB'));
record $"escaped \$secret" $"value $name" $"literal $(unterminated"
GRUB
is(\@seen, [['record', ['escaped $secret', 'value Ada $secret', 'literal $(unterminated']]],
    'does not treat escaped dollars or substitution-like text as ordinary expansions');

$env->set_translation('escaped \\$secret', 'attempt $secret');
@seen = ();
$rt->run(compile_text('record $"escaped \$secret"' . "\n"));
is(\@seen, [['record', ['attempt ']]], 'escaped original variable cannot authorize interpolation');
$env->set_translation('allowed $name', 'backslash \\\\$name and \$name and $new');
@seen = ();
$rt->run(compile_text('record $"allowed $name"' . "\n"));
is(\@seen, [['record', ['backslash \\Ada $secret and $name and ']]],
    'translation interpolation honors backslash parity and does not expand introduced variables');
$env->set_translation('allowed $name', 'before ${unclosed');
@seen = ();
$rt->run(compile_text('record $"allowed $name"' . "\n"));
is(\@seen, [['record', ['before ']]], 'unterminated template variable stops interpolation safely');
ok($env->has_translation(''), 'empty translation key is present');
is($env->get_translation(''), 'empty key', 'translation getter accepts empty key');
$env->set_translation('Hello', '');
ok($env->has_translation('Hello'), 'empty translation remains present');
is($env->get_translation('Hello'), '', 'empty translation is retained');
$env->unset_translation('Hello');
ok(!$env->has_translation('Hello'), 'translation can be removed');
like(dies { $env->set_translation([], 'x') }, qr/invalid translation key/, 'invalid translation key is rejected');
like(dies { $env->set_translation('x', []) }, qr/invalid translation value/, 'invalid translation value is rejected');
like(dies { GRUB::Config::Runtime->new(dispatch_command => sub {}, translations => { x => undef }) },
    qr/invalid translation value/, 'invalid initial translation is rejected');
my $snapshot = $rt->snapshot;
$snapshot->{translations}{empty} = 'changed';
is($rt->snapshot->{translations}{empty}, '', 'snapshot does not expose the translation table');

@seen = ();
my $source_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($environment, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    source_command => sub ($environment, $argv, $context) {
        my $child_program = compile_text('record $"child"' . "\n");
        is($child_program->{translatable_strings}, ['child'], 'source handler can inspect child keys');
        $environment->set_translation('child', 'enfant');
        $environment->set_translation('parent', 'parent translated');
        my $child = GRUB::Config::Runtime->new_child(parent => $context->interpreter, opcodes => $child_program);
        return { action => { type => 'execute_child', child => $child } };
    },
);
$source_rt->run(compile_text('source child; record $"parent"' . "\n"));
is(\@seen, [['record', ['enfant']], ['record', ['parent translated']]],
    'source handler translations are shared by child and parent');

@seen = ();
my $words_rt = GRUB::Config::Runtime->new(
    translations => { item => 'two words', title => 'Translated title' },
    dispatch_command => sub ($environment, $request, $context) {
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
);
my $words_result = $words_rt->run(compile_text(<<'GRUB'));
for x in $"item"; do record "$x"; done
menuentry $"title" { record body; }
GRUB
is(\@seen, [['record', ['two words']]], 'translated loop words retain spaces');
is($words_result->{state}{menus}{root}[0]{title}, 'Translated title', 'menu title is translated');

@seen = ();
my $special_rt = GRUB::Config::Runtime->new(
    translations => { 'count $# arg $1' => 'number $# argument $1' },
    dispatch_command => sub ($environment, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
);
$special_rt->run(compile_text(<<'GRUB'));
record $"count $# arg $1"
function f { record $"count $# arg $1"; }
f one two
GRUB
is(\@seen, [['record', ['number  argument ']], ['record', ['number 2 argument ']]],
    'translation interpolation follows GRUB special-variable scope rules');

@seen = ();
my $scope_rt = GRUB::Config::Runtime->new(
    dispatch_command => sub ($environment, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, $request->{argv};
        return { status => 0 };
    },
    source_command => sub ($environment, $argv, $context) {
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text('record $"$#"' . "\n"),
        ) } };
    },
);
$scope_rt->run(compile_text("source x\nfunction f { source x; }\nf a b\n"));
is(\@seen, [[''], ['2']], 'source children inherit the caller translation scope');

@seen = ();
my $pattern_rt = GRUB::Config::Runtime->new(
    translations => { pat => '*?', sel => '*?' },
    dispatch_command => sub ($environment, $request, $context) {
        push @seen, $request->{name};
        return { status => 0 };
    },
);
$pattern_rt->run(compile_text('case $"sel" in $"pat") match;; esac' . "\n"));
is(\@seen, ['match'], 'translated pattern metacharacters are literal');
@seen = ();
$pattern_rt->run(compile_text('case xx in $"pat") bad;; esac' . "\n"));
is(\@seen, [], 'translated pattern metacharacters do not match arbitrary text');

my $old = compile_text("record old\n");
delete $old->{translatable_strings};
$rt->run($old);
pass('message metadata remains optional');
for my $invalid ({}, [undef], ['x', 'x'], [[]]) {
    my $bad = compile_text("record x\n");
    $bad->{translatable_strings} = $invalid;
    like('' . dies { $rt->run($bad) }, qr/invalid_ir.*translatable_strings/,
        'invalid message metadata is rejected');
}

done_testing;

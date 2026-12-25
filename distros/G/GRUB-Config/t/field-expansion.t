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
my $runtime = GRUB::Config::Runtime->new(
    variables => {
        words => " \ta  b\r\nc\t", blank => " \r\n\t",
        other => "x y", unusual => "a\x0bb\x0cc\x{a0}d",
        paths => '/one/* /two/?', cmd => 'record extra', IFS => ':', colon => 'a:b c',
    },
    translations => { marker => '* ?' },
    dispatch_command => sub ($env, $request, $context) {
        return { type => 'unhandled' } if $request->{name} eq 'f';
        push @seen, [$request->{name}, $request->{argv}];
        return { status => 0 };
    },
    glob_expand => sub ($env, $pattern, $context) {
        push @patterns, $pattern;
        return ('matched', 'two words') if $pattern eq '/one/*';
        return ();
    },
    source_command => sub ($env, $argv, $context) {
        return { action => { type => 'execute_child', child => GRUB::Config::Runtime->new_child(
            parent => $context->interpreter, opcodes => compile_text(<<'GRUB'),
record "$@" "$*"
shift
setparams "from source" "" end
record "$@"
GRUB
        ) } };
    },
    select_menu => sub ($items, $selected, $context) {
        return { type => 'item', key => $items->[0]{key} };
    },
);

$runtime->run(compile_text(<<'GRUB'));
record $words "$words" $blank "$blank" $missing "$missing" $unusual $colon
record pre${words}post pre${blank}post $words$other
record ""$blank $blank"" x"$missing"y
GRUB
is(\@seen, [
    ['record', ['a', 'b', 'c', " \ta  b\r\nc\t", " \r\n\t", '', "a\x0bb\x0cc\x{a0}d", 'a:b', 'c']],
    ['record', ['prea', 'b', 'cpost', 'prepost', 'a', 'b', 'cx', 'y']],
    ['record', ['', '', 'xy']],
], 'unquoted values split on GRUB whitespace only, ignoring IFS and preserving adjacent or quoted text');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
record $@ $* "$@" "$*" pre"$@"post pre"$*"post
function f {
  record $@ $* "$@" "$*"
  record pre"$@"post pre$@post pre"$*"post pre$*post
  record "$@""$@" $@$@
  record ${@} "${@}" ${*} "${*}"
}
f
f "a b" "" c
GRUB
is(\@seen, [
    ['record', ['', '', 'prepost', 'prepost']],
    ['record', ['', '']],
    ['record', ['prepost', 'prepost', 'prepost', 'prepost']],
    ['record', ['']],
    ['record', ['', '']],
    ['record', ['a', 'b', 'c', 'a', 'b', 'c', 'a b', '', 'c', 'a b  c']],
    ['record', ['prea b', '', 'cpost', 'prea', 'b', 'cpost', 'prea b  cpost', 'prea', 'b', 'cpost']],
    ['record', ['a b', '', 'ca b', '', 'c', 'a', 'b', 'ca', 'b', 'c']],
    ['record', ['a', 'b', 'c', 'a b', '', 'c', 'a', 'b', 'c', 'a b  c']],
], 'positional list forms preserve GRUB boundaries, empty values, and adjacent expansion composition');

@seen = ();
@patterns = ();
$runtime->run(compile_text(<<'GRUB'));
function f { record $1 "$1" $2 "$2" $3 "$3" $@ "$@"; }
f " /one/* /two/? " "" '/two/?'
GRUB
is(\@patterns, ['/one/*', '/two/?', '/two/?', '/one/*', '/two/?', '/two/?'],
    'unquoted numbered and list values glob each field, but quoted values remain protected');
is(\@seen, [['record', [
    'matched', 'two words', '/two/?', ' /one/* /two/? ', '',
    '/two/?', '/two/?',
    'matched', 'two words', '/two/?', '/two/?', ' /one/* /two/? ', '', '/two/?',
]]], 'numbered and list parameters retain field and empty-argument semantics');

@seen = ();
$runtime->run(compile_text(<<'GRUB'));
function f {
  record "$@"
  shift
  record "$@"
  source child
  record "$@" "$*"
  setparams
  record $@ "$@" $* "$*"
}
f first "two words" last
GRUB
is(\@seen, [
    ['record', ['first', 'two words', 'last']],
    ['record', ['two words', 'last']],
    ['record', ['two words', 'last', 'two words last']],
    ['record', ['from source', '', 'end']],
    ['record', ['from source', '', 'end', 'from source  end']],
    ['record', ['', '']],
], 'shift and setparams are observed across source frames, including empty scope');

@seen = ();
@patterns = ();
my $result = $runtime->run(compile_text(<<'GRUB'));
record $paths "$paths" $"marker"$paths
for x in $words; do record "$x"; done
menuentry Title $words { record "$@"; }
GRUB
is(\@patterns, ['/one/*', '/two/?', '\* \?/one/*', '/two/?'],
    'each split field retains protected translation and active wildcard metadata');
is(\@seen, [
    ['record', ['matched', 'two words', '/two/?', '/one/* /two/?',
        '* ?/one/*', '/two/?']],
    ['record', ['a']], ['record', ['b']], ['record', ['c']],
], 'wildcards run after splitting, and results are not split or re-expanded');
is($result->{state}{menus}{root}[0]{title}, 'Title', 'menu header is registered');
$runtime->boot_menu;
is($seen[-1], ['record', ['Title', 'a', 'b', 'c']], 'split menu header fields become positional arguments');

like('' . dies { $runtime->run(compile_text("\$cmd\n")) },
    qr/expansion: expected exactly one expanded word/, 'multiple command-name fields are rejected');
like('' . dies { $runtime->run(compile_text("case \$words in x) record bad;; esac\n")) },
    qr/expansion: expected exactly one expanded word/, 'multiple selector fields are rejected');
like('' . dies { $runtime->run(compile_text("case \$blank in x) record bad;; esac\n")) },
    qr/expansion: expected exactly one expanded word/, 'zero selector fields are rejected');
like('' . dies { $runtime->run(compile_text("record \$0\n")) },
    qr/unsupported: the zero positional parameter/, '$0 remains explicitly unsupported');

done_testing;

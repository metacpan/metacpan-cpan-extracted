use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';

use Test::More;
use App::ansised;

*parse_script = \&App::ansised::parse_script;

my $s = parse_script('s/(b)/[$1]/g');
ok $s->{global}, 'g flag';
ok !$s->{print}, 'no p flag';
is 'abcb' =~ s/$s->{re}/$s->{replacement}->()/ger, 'a[b]c[b]', 'capture in replacement';

$s = parse_script('s|a|X|ip');
ok $s->{print}, 'p flag';
ok 'A' =~ $s->{re}, 'i flag and | delimiter';

$s = parse_script('s/a\/b/X/');
ok 'a/b' =~ $s->{re}, 'escaped delimiter in pattern';

$s = parse_script('s/a/x\/y/');
'a' =~ $s->{re};
is $s->{replacement}->(), 'x/y', 'escaped delimiter in replacement';

$s = parse_script('s/(\w+)/\U$1/');
'foo' =~ $s->{re};
is $s->{replacement}->(), 'FOO', '\U in replacement';

$s = parse_script('s/\d+/$&*2/e');
'21' =~ $s->{re};
is $s->{replacement}->(), 42, 'e flag';

$s = parse_script('s/x/\e[1m$&\e[m/');
'x' =~ $s->{re};
is $s->{replacement}->(), "\e[1mx\e[m", 'escape sequence in replacement';

$s = parse_script('s/a.b/X/s');
ok "a\nb" =~ $s->{re}, 's flag';

$s = parse_script('s/日本/X/');
ok '日本語' =~ $s->{re}, 'non-ASCII pattern';

$s = parse_script('s/a/[$d][$pat][$flag][$repl]/');
'a' =~ $s->{re};
is $s->{replacement}->(), '[][][][]', 'no access to internal variables';
$s = parse_script('s/a/(defined $pat ? 1 : 0) . (defined $d ? 1 : 0)/e');
'a' =~ $s->{re};
is $s->{replacement}->(), '00', 'e flag: no access to internal variables';

for my $bad ('y/a/b/', 's/a/b', 's/a/b/q', 's/(/x/', 'sxaxbx', 's a b ') {
    eval { parse_script($bad) };
    like $@, qr/^ansised: /, "reject $bad";
}

eval { parse_script('s/(?:a)/b/', extended => 1) };
like $@, qr{\Aansised: [^\n]*: s/\(\?:a\)/b/\n\z}, 'extended: error message';

# the delimiter in a bracket expression is not special, as in sed
$s = parse_script('s/[/]/X/', extended => 1);
ok 'a/b' =~ $s->{re}, 'extended: delimiter in brackets';
$s = parse_script('s|a[]|]b|X|', extended => 1);
ok 'a|b' =~ $s->{re}, 'extended: delimiter in brackets after ]';

$s = parse_script('s/a\\\\/x/', extended => 1);
ok 'a\\' =~ $s->{re}, 'extended: escaped backslash before delimiter';

done_testing;

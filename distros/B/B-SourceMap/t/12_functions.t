=pod

The operands of the functions of Perl.

=cut

use v5.38;
use utf8;
use Test2::V0;
use B ();

use lib 't/lib';
use Compiled qw(write_module);
use B::SourceMap;

my $BEFORE = q{use feature 'say'; no strict; no warnings; use utf8; sub f; };

# Each as "function <operand> <operand>", with a star after what may be more than one value
sub functions_in ($code) {
    utf8::encode($code);
    my $path = write_module($BEFORE . $code);
    B::SourceMap->record($path, sub { require $path });
    my @lines = split /^/m, $BEFORE . $code;
    my @found;
    for my $function (sort { $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} } B::SourceMap->functions->@*) {
        push @found, join ' ', $function->{text}, map { '<' . _text_of($_, @lines) . '>' . ($_->{is_single} ? '' : '*') } $function->{operands}->@*;
    }
    utf8::decode($_) for @found;
    return \@found;
}

sub _text_of ($range, @lines) {
    return '?' if !$range->{line};
    my @inside = @lines[ $range->{line} - 1 .. $range->{end_line} - 1 ];
    substr($inside[-1], $range->{end_column}) = '';
    return substr join('', @inside), $range->{column};
}

subtest 'a list' => sub {
    is functions_in('sub { say $user->{plan} }'), ['say <$user->{plan}>'], 'a single one';
    is functions_in('sub { print "a", $x, "\n"; 1 }'), ['print <"a"> <$x> <"\n">'], 'several';
    is functions_in('sub { my $y = join(",", $x, $y{a}) . "b" }'), ['join <","> <$x> <$y{a}>'], 'in parentheses';
    is functions_in('sub { $y = sprintf "%d-%d", $x + 1, $y x 2 }'), ['sprintf <"%d-%d"> <$x + 1> <$y x 2>'], 'expressions';
    is functions_in('sub { say $x => 1, ; say(f($x, 1), 2,) }'), [ 'say <$x> <1>', 'say <f($x, 1)>* <2>' ], 'an arrow, and a comma at the end';
    is functions_in('sub { say "a, $x", [1, 2], {a => 1}, $x{b}, sub { 1, 2 } }'), ['say <"a, $x"> <[1, 2]> <{a => 1}> <$x{b}> <sub { 1, 2 }>'], 'a comma inside of one';
    is functions_in('sub { say join ",", $x, 1; say lc $x, 1 }'), [ 'say <join ",", $x, 1>', 'join <","> <$x> <1>', 'say <lc $x> <1>', 'lc <$x>' ], 'one in another one';
    is functions_in("sub { say \$x, # one, two\n  \$y\n  , 3 # four\n}"), ["say <\$x> <\$y> <3>"], 'on several lines';
    is functions_in(qq{sub { say <<END, \$x;\na, b\nEND\n say <<END,\na, b\nEND\n   \$x, 1 }}), [ 'say <<<END> <$x>', 'say <<<END> <?> <1>' ], 'a here-document';
    is functions_in('sub { say "あ", $x; say $あ, 1 }'), [ 'say <"あ"> <$x>', 'say <$あ> <1>' ], 'more than ASCII';
    is functions_in('sub { say $x if $y; say $x for 1; say $x or 1; 1 }'), [ ('say <$x>') x 3 ], 'and what follows';
};

subtest 'a handle' => sub {
    is functions_in('sub { print STDERR $x, 1; say $fh $x; printf {$fh} "%s", $x }'), [ 'print <$x> <1>', 'say <$x>', 'printf <"%s"> <$x>' ], 'is no operand';
    is functions_in('sub { print(STDERR $x, 1); say($fh $x); printf({$fh} "%s", $x) }'), [ 'print <$x> <1>', 'say <$x>', 'printf <"%s"> <$x>' ], 'in parentheses';
    is functions_in('sub { print STDERR ("a", $x); say $fh ("a", $x); say {$fh} ("a", $x); say STDERR ($x) . 1 }'), [ ('print <"a"> <$x>'), ('say <"a"> <$x>') x 2, 'say <($x) . 1>' ],
       'before the parentheses';
};

subtest 'one operand' => sub {
    is functions_in('sub { lc $x->{a}; uc($x) . 1; ord chr $x; int($x) + 1 }'), [ 'lc <$x->{a}>', 'uc <$x>', 'ord <chr $x>', 'chr <$x>', 'int <$x>' ], 'a name';
    is functions_in('sub { -$x; 1 - -$x{a}; ~$x + 1; - f 1, 2 }'), [ '- <$x>', '- <$x{a}>', '~ <$x>', '- <f 1, 2>' ], 'a sign';
    is functions_in('use integer; sub { -$x }'), ['- <$x>'], 'of an integer';
    is functions_in('use feature "bitwise"; sub { ~.$x; ~$x }'), ['~ <$x>'], 'but not the one with a dot';
    is functions_in('sub { lc($x) eq "a" ? 1 : 2; lc $x eq "a" }'), [ 'lc <$x>', 'lc <$x>' ], 'before an operator';
};

subtest 'a match' => sub {
    is functions_in('sub { $x->{a} =~ /b/; 1 + $x !~ m{b}; f($x) =~ $y; $x =~ "b" . $y }'), [ '=~ <$x->{a}>', '!~ <$x>', '=~ <f($x)>', '=~ <$x>' ], 'of a pattern, or an expression';
    is functions_in('sub { $x =~ s/a/$y/; $x{a} =~ s{a}{ $y =~ /b/ }e; $x =~ tr/a/b/r; $x =~ y/a/b/ }'), [ '=~ <$x>', '=~ <$x{a}>', '=~ <$x>', '=~ <$x>' ], 'a substitution, but not in the text of it';
    is functions_in('sub { return $x =~ /a/ ? lc $y =~ /b/ : 1; $x || $y =~ /c/ }'), [ '=~ <$x>', 'lc <$y =~ /b/>', '=~ <$y>', '=~ <$y>' ], 'in an expression';
    is functions_in('sub { /a/; s/a/b/; tr/a/b/; split /,/, $x; grep { /a/ } $x =~ /b/g }'), ['=~ <$x>'], 'but not of $_';
};

subtest 'so many operands' => sub {
    is functions_in('sub { substr $x, 0, 1; substr($x, 1) = 2; index $x, f 1 }'), [ 'substr <$x> <0> <1>', 'substr <$x> <1>', 'index <$x> <f 1>' ], 'each is one value';
};

subtest 'more than one value' => sub {
    is functions_in('sub { say @x, $x; say f, 1; say(($x, 1), 2); say map { $_, 1 } @x }'), [ 'say <@x>* <$x>', 'say <f>* <1>', 'say <($x, 1)>* <2>', 'say <map { $_, 1 } @x>*' ], 'a list';
    is functions_in('sub { say scalar(@x), $x ? 1 : $y, $x // 1, my $z = 1 }'), ['say <scalar(@x)> <$x ? 1 : $y> <$x // 1> <my $z = 1>'], 'always one';
    is functions_in('sub { say $x ? 1 : @y, $x || f }'), ['say <$x ? 1 : @y>* <$x || f>*'], 'maybe one';
};

subtest 'what is left out' => sub {
    is functions_in('sub { say; print STDERR; lc; say for 1; say() }'), [], 'what is about $_';
    is functions_in('sub { "\L$x\E" . "@{[ 1 ]}"; "$x @y" }'), [], 'what is in a string';
    is functions_in('sub { CORE::lc $x; $x->lc($y); f(lc => 1) }'), [], 'what looks different, or is something else';
    is functions_in("\n#line 100\nsub { say \$x, 1 }"), [], 'another line than it says';
};

subtest 'a sprintf that becomes a multiconcat' => sub {
    for my $code ('my $text = sprintf "%s-%s", $_[0], $_[1]; $text', '$::text .= sprintf "%s-%s", $_[0], $_[1]; 1') {
        my $path = write_module("no warnings; sub shown { $code } 1");
        B::SourceMap->record($path, sub { require $path });
        my ($function) = B::SourceMap->functions->@*;
        my $op = B::svref_2object(\&main::shown)->ROOT->first->first->sibling;
        is $op->name, 'multiconcat', $code;
        ok +(grep { $_ == $$op } $function->{multiconcat}->@*), 'its address is one of these';
    }
};

subtest 'what else is known' => sub {
    my $path = write_module(q{use feature 'say'; sub total { say 1, $_[0] } 1});
    B::SourceMap->record($path, sub { require $path });
    my ($function) = B::SourceMap->functions->@*;
    my $op = B::svref_2object(\&main::total)->ROOT->first->first->sibling;
    is $function, { op => 'say', address => $$op, file => $path, text => 'say', line => 1, column => 31, operands => [ T(), T() ] }, 'the op and the place';
    is $function->{multiconcat}, undef, 'and no more';
    is B::SourceMap->functions, [$function], 'the same when asked again';
    B::SourceMap->record($path, sub { });
    is B::SourceMap->functions, [], 'only of the last recording';
};

done_testing;

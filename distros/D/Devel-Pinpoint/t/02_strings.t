=pod

Which variable of a string a warning is about. Perl makes a single op of all of it.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;

my $SETUP = 'no warnings "once"; my ($r, @l) = 1; my $list = []; my $user = { name => "kay", list => [1] }; my ($none, @none, %none); my $i = 0; sub nick { undef }'
    . ' package Nothing { sub TIESCALAR { bless [] } sub FETCH { undef } }';

sub marks_are ($name, @expected) {
    my (@lines, @marks);
    while (my ($line, $marks) = splice @expected, 0, 2) {
        push @lines, $line;
        push @marks, $marks
    }
    my @got = marks_of($SETUP, @lines);
    subtest $name => sub { is $got[$_], $marks[$_], $lines[$_] for 0 .. $#lines };
    return;
}

marks_are 'variables' => (
    '$r = "Hello $user->{name}, your plan is $user->{plan}.";' => '$user->{plan} is undef',
    '$r = "$user->{name}: $none";'                             => '$none is undef',
    '$r = "$user->{name}$user->{plan}";'                       => '$user->{plan} is undef',
    '$r = "a ${none}b $user->{name}";'                         => '${none} is undef',
    '$r = "a $none[0] $none{a}{b} $user->{name}";'             => '$none[0] is undef, $none{a}{b} is undef, $none[0] is undef, $none{a}{b} is undef',
    '$r = "a $user->{list}[1] $user->{list}->[ $i + 2 ] b";'   => '$user->{list}[1] is undef, $user->{list}->[ $i + 2 ] is undef, $user->{list}[1] is undef, $user->{list}->[ $i + 2 ] is undef',
    '$r = "a $list->@* $user->{name} $user->{x}";'             => '$user->{x} is undef',
    '$r = "a ${\ nick()} $user->{name}";'                      => '${\ nick()} is undef',
    '$r = "a @{[ 1, 2 ]} $user->{x} b";'                       => '$user->{x} is undef',
    '$r = "a $user->{name}->a [$user->{y}] -$i->";'            => '$user->{y} is undef',
    '"b" =~ /(a)?b/; $r = "a $1 b";'                           => '$1 is undef',
    '"b" =~ /(a)?b/; my $x; $r = "abc $1 $x";'                 => '$1 is undef, $x is undef, $1 is undef, $x is undef',
    '"b" =~ /(b)/; $r = "$1 $none";'                           => '$none is undef',
    'tie my $tied, "Nothing"; $r = "a $tied $none";'           => '',
    'tie my $tied, "Nothing"; $r = "a $tied $i";'              => '$tied is undef',
    '"b" =~ /(a)?(c)?b/; $r = "$1 $2";'                        => '$1 is undef, $2 is undef, $1 is undef, $2 is undef',
);

marks_are 'text around them' => (
    '$r = "\$x \@y \\\\ \t $none\n";'                 => '$none is undef',
    '$r = "\x{3042} \x41 \N{U+3042} $none";'          => '$none is undef',
    '$r = "a: $none, user@ 50% #1 {$i}";'             => '$none is undef',
    '$r = "a $user->{name} \U$user->{name}\E $none";' => '$none is undef',
    # An octal number is not understood
    '$r = "a \012 $none";' => '',
);

marks_are 'quotes' => (
    '$r = qq{a {$none} b};'             => '$none is undef',
    '$r = qq (a ($none) b);'            => '$none is undef',
    '$r = qq#a $none b#;'               => '$none is undef',
    '$r = qq!a $user->{"x y"} b!;'      => '$user->{"x y"} is undef',
    '$r = lc(qq[a [$none] b]);'         => '$none is undef',
    '$user->{t} = "a $none";'           => '$none is undef',
    'my $t = "a $none";'                => '$none is undef',
    '$r .= "a $none";'                  => '$none is undef',
    '$user->{name} .= "a $none $i";'    => '$none is undef',
    '@l = ("a $i", "b $none", "c $i");' => '$none is undef',
);

marks_are 'concatenations' => (
    q{$r = 'a' . $none . 'b' . $i;}                 => '$none is undef',
    q{$r = $i . 'a' . 'b' . $none;}                 => '$none is undef',
    q{$r = $i . "a\n" . 12 . $none;}                => '$none is undef',
    q{$r = ($i . '-' . $none) . '-';}               => '$none is undef',
    q{$r = $i . ('-' . $none . '-');}               => '$none is undef',
    q{$r = '-' . $i . "<$none>";}                   => '$none is undef',
    q{$r = '-' . lc($i . $none) . '-';}             => '$none is undef',
    q{$r .= $i . '-' . $none;}                      => '$none is undef',
    q{$r .= "<$none>" . '-' . $i;}                  => '$none is undef',
    q{$r = $i . '-' . ($none // $user->{x}) . '-';} => '($none // $user->{x}) is undef',
    q{$r = $i . '-' . nick(1, 2) . '-';}            => 'nick(1, 2) is undef',
);

marks_are 'code in a string' => (
    '$r = "$i@{[ $i . $none ]}";'     => '',
    '$r = qq{$i @{[ "a $none" ]} b};' => '',
    '$r = "@{[ $i + $none ]} $i";'    => '',
    '($r = "b") =~ s/b/"a $none"/e;'  => '',
    '($r = "b") =~ s/b/a $none/;'     => '',
);

is warnings_of(<<'PROGRAM'), <<'WARNINGS', 'here-documents and strings of several lines';
use v5.38;
my ($name, $none) = 'kay';
my $r = <<END . 'x';
Hello $name,
  $none
END
$r = lc << "END";
$none
END
    $r = <<~END;
      Hello $name,

        your plan is $none
      END
$r = "a
  $name $none
";
PROGRAM
Use of uninitialized value $none in concatenation (.) or string at program.pl line 3.
  5 |   $none
    |   ^^^^^ undef
Use of uninitialized value $none in concatenation (.) or string at program.pl line 7.
  8 | $none
    | ^^^^^ undef
Use of uninitialized value $none in concatenation (.) or string at program.pl line 10.
  13 |         your plan is $none
     |                      ^^^^^ undef
Use of uninitialized value $none in concatenation (.) or string at program.pl line 15.
  16 |   $name $none
     |         ^^^^^ undef
WARNINGS

my $wide = "\xE3\x81\x82";
like warnings_of("use v5.38; use utf8;\nmy \$none; my \$r = \"$wide \$none $wide\";"), qr/^  2 \| .*\Q$wide\E.*\n    \| {23}\^{5} undef$/m, 'use utf8';
like warnings_of("use v5.38; use utf8; use open qw(:std :utf8);\nmy \$none; my \$r = \"$wide \$none $wide\";"), qr/^  2 \| .*\Q$wide\E.*\n    \| {23}\^{5} undef$/m,
     'STDERR takes characters';

done_testing;

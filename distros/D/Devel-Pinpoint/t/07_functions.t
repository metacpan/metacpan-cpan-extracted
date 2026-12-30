=pod

Which operand of a function a warning is about.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;

my $SETUP = <<'END' =~ s/\n */ /gr;
no warnings qw(void redundant);
package Tied { sub TIESCALAR { bless [] } sub FETCH { 1 } }
package Text { use overload '""' => sub { '3 pieces' } }
sub nothing { undef }
sub both { (undef, 1) }
sub three { 3 }
my ($r, $none, @l, %h) = 1;
my ($x, $y) = ('text', 2);
my $user = { name => 'kay', map { $_ => '30 years' } 'a' .. 'f' };
my $object = bless [], 'Text';
tie my $tied, 'Tied';
open my $null, '>', '/dev/null';
END

# With two undefined values there are two warnings, and each has both marks.
#
# Each piece of code runs on a line of the same program, with what is marked in it
sub marks_are ($name, @expected) {
    my (@lines, @marks);
    while (my ($line, $marks) = splice @expected, 0, 2) {
        push @lines, $line . ';';
        push @marks, $marks;
    }
    my @got = marks_of($SETUP, @lines);
    subtest $name => sub { is $got[$_], $marks[$_], $lines[$_] for 0 .. $#lines };
    return;
}

marks_are 'what is printed' => (
    'say $null $user->{nmae}'                    => '$user->{nmae} is undef',
    'print $null "a", $user->{nmae}, "\n"'       => '$user->{nmae} is undef',
    'print {$null} $user->{name}, $h{a}'         => '$h{a} is undef',
    'say $null ("a", $h{a} // $none, 1)'         => '$h{a} // $none is undef',
    'printf $null "%s-%d", $user->{name}, $none' => '$none is undef',
    'say $null nothing()'                        => 'nothing() is undef',
    'say $null $user->{name}, $h{a}, three(), 1' => '$h{a} is undef',
    'say $null both(), $h{a}, three()'           => '',
    'say $null both(), $h{a}, 1'                 => 'both() contains undef, $h{a} is undef, both() contains undef, $h{a} is undef',
    'say $null @l, both(), 1'                    => '',
    'three(1, say $null both())'                 => '',
    'three(1), say $null 1, both()'              => '',
    'say $null scalar(nothing())'                => 'scalar(nothing()) is undef',
);

marks_are 'a list' => (
    '$r = join ",", $user->{name}, $h{a}, 1'          => '$h{a} is undef',
    '$r = join $none, 1, 2, 3'                        => '$none is undef',
    '$r = "a" . join(",", $none, 1) . "b"'            => '$none is undef',
    '$r = sprintf "%d", $user->{height}'              => '$user->{height} is undef',
    '$r = sprintf "%s-%s", $user->{name}, $h{a}'      => '$h{a} is undef',
    'my $text = sprintf "%s-%s", $h{a}, $x'           => '$h{a} is undef',
    '$r .= sprintf "%s-%s", $x, $h{a}'                => '$h{a} is undef',
    '$user->{t} .= sprintf "%s-%s", $h{a}, $x'        => '$h{a} is undef',
    '$r = sprintf("%s-%s", $x, $h{a}) . $x'           => '$h{a} is undef',
    '$r .= $x . sprintf "%s-%s", $x, $h{a}'           => '$h{a} is undef',
    '$r = sprintf "%s-%d", $user->{name}, $h{a}'      => '$h{a} is undef',
    '$r = sprintf "%d-%d", $l[7], $none'              => '$l[7] is undef, $none is undef, $l[7] is undef, $none is undef',
    '$r = pack "NN", 1, $h{a}'                        => '$h{a} is undef',
    '$r = join ",", three(), $h{a}, 1'                => '$h{a} is undef',
    '$r = join ",", (1) x 3, $h{a}'                   => '$h{a} is undef',
    'eval { die "a", $h{a} }'                         => '$h{a} is undef',
    '$r = join ",", $h{a}, three()'                   => '$h{a} is undef',
    '$r = $x . join ",", $h{a}, three()'              => '',
    '$r = 1 if join(",", three(), nothing()) && 1'    => '',
    '$r = $r ? join(",", $x, nothing()) : 1'          => 'nothing() is undef',
    '$r = join ",", map { join "-", 1, nothing() } 1' => '',
    '$r = join ",", both(), 1'                        => 'both() contains undef',
    '$r = join ",", both(), $h{a}'                    => 'both() contains undef, $h{a} is undef, both() contains undef, $h{a} is undef',
    '@l = (undef, 1); $r = join ",", @l, 2'           => '@l contains undef',
    'for my $y (1, 2) { $r = join ",", @l, 2 }'       => '@l contains undef, @l contains undef',
);

marks_are 'one operand' => (
    '$r = lc $user->{nmae}'        => '$user->{nmae} is undef',
    '$r = uc($user->{nmae}) . "a"' => '$user->{nmae} is undef',
    '$r = ucfirst nothing()'       => 'nothing() is undef',
    '$r = 1 + int $h{a}'           => '$h{a} is undef',
    '$r = 3 - -$h{a}'              => '$h{a} is undef',
    '$r = chr ord $h{a}'           => '$h{a} is undef',
    '$r = lc for $none'            => '',
);

marks_are 'so many operands' => (
    '$r = substr $h{a}, 0, 1'    => '$h{a} is undef',
    '$r = substr $x, $h{a}, 1'   => '$h{a} is undef',
    '$r = substr $x, 0, $h{a}'   => '$h{a} is undef',
    'substr($x, $h{a}, 0) = "a"' => '$h{a} is undef',
    '$r = index $h{a}, "a"'      => '$h{a} is undef',
    '$r = rindex "a", $h{a}'     => '$h{a} is undef',
    '$r = index $x, "a", $h{a}'  => '',
);

marks_are 'a match' => (
    '$r = $user->{nmae} =~ /a/'    => '$user->{nmae} is undef',
    '$r = 1 if $h{a} !~ /a/ && $x' => '$h{a} is undef',
    '$r = $h{a} =~ $x'             => '$h{a} is undef',
    '($r = $h{a}) =~ s/a/b/'       => '($r = $h{a}) is undef',
    '$r = $h{a} =~ tr/a/b/r'       => '$h{a} is undef',
    '($r = "text") =~ s/t/$none/'  => '',
    '$r = $h{a} =~ s/t/$none/r'    => '',
    '$r = $x =~ /$h{a}/'           => '',
);

marks_are 'what is no number' => (
    '$r = int $user->{a}'                          => '$user->{a} is "30 years"',
    '$r = sprintf "%d", $user->{b}'                => '$user->{b} is "30 years"',
    '$r = sprintf "%d %d", 1, $user->{c}'          => '$user->{c} is "30 years"',
    '$r = substr $user->{d}, $user->{name}'        => '$user->{name} is "kay"',
    '$r = sprintf "%s %d", $user->{e}, $user->{e}' => '',
);

marks_are 'what the program says' => (
    'warn "Use of uninitialized value"'                                  => '',
    'warn "Use of uninitialized value in warn", "\n"'                    => '',
    'my $text = "Use of uninitialized value in warn at "; warn $text, 1' => '',
);

# Not all of the operands are used, or there is another one
marks_are 'no answer is better than a wrong one' => (
    '$r = sprintf q{%2$d}, $none, $h{a}'                 => '',
    '$r = sprintf q{%2$d}, 1, $h{a}'                     => '$h{a} is undef',
    '$r = sprintf "%d", $none, $h{a}'                    => '',
    '$r = sprintf "%%%d%-*.*f", $h{a}, 1, 2, $none'      => '$h{a} is undef, $none is undef, $h{a} is undef, $none is undef',
    '$r = sprintf "%d%p", $none, $h{a}'                  => '',
    '$r = sprintf "%Q%d", $none, $h{a}'                  => '',
    '$r = sprintf "%5.1f %ld", $none, $h{a}'             => '$none is undef, $h{a} is undef, $none is undef, $h{a} is undef',
    '$r = sprintf $none, $h{a}'                          => '',
    '$r = pack "N", $none, $h{a}'                        => '',
    'substr($x, $h{a}, 1) = $none'                       => '',
    'substr($x, $h{a}, 1, $none)'                        => '$h{a} is undef, $none is undef, $h{a} is undef, $none is undef',
    '@l = (undef, (1) x 1000); $r = join ",", @l, $tied' => '',
    '$r = join ",", @l, $h{a}'                           => '',
    '$r = join ",", \\$x, $h{a}'                         => '$h{a} is undef',
    '$r = sprintf "%s %d", $object, "3 pieces"'          => '',
);

is warnings_of(<<'END'), "asked\nArgument \"bad\" isn't numeric in sprintf at program.pl line 4.\n", 'the code of an object is not called again';
use v5.38;
package Name { use overload '""' => sub { say STDERR 'asked'; 'name' } }
my $name = bless {}, 'Name';
my $text = sprintf '%2$s %1$d', 'bad', $name;
END

done_testing;

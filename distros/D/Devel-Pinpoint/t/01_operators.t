=pod

Which operand a warning is about.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;

my $SETUP = 'use Scalar::Util (); my ($r, @l) = 1; my $user = { name => "kay" }; my $none; sub age ($user) { $user->{age} }'
    . ' package Price { use overload "0+" => sub { "five" }, fallback => 1; sub new { bless {}, shift } }';

# Each statement is a line of the same program, with what is marked in it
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

marks_are 'an undefined value' => (
    '$r = $user->{age} + 1;'                                                   => '$user->{age} is undef',
    '$r = 1 + $user->{age};'                                                   => '$user->{age} is undef',
    '$r = $user->{age} < $none;'                                               => '$user->{age} is undef, $none is undef, $user->{age} is undef, $none is undef',
    '$r = 18 <= age($user);'                                                   => 'age($user) is undef',
    '$r = $user->{name} eq $user->{home}{city};'                               => '$user->{home}{city} is undef',
    '$r = ($user->{age} // $none) == 3;'                                       => '($user->{age} // $none) is undef',
    '$r = 2 * ($r + $user->{age}) - 1;'                                        => '$user->{age} is undef',
    '$r = $none x 3;'                                                          => '$none is undef',
    '$r = "a" x $user->{count};'                                               => '$user->{count} is undef',
    '@l = (undef, 1) x $user->{count};'                                        => '$user->{count} is undef',
    '$r = 1; $r += $user->{age};'                                              => '$user->{age} is undef',
    '$r = 1 if $user->{age} > 3 && $user->{x} > 3;'                            => '$user->{age} is undef',
    '$r = 1 +   $user->{age}   ;'                                              => '$user->{age} is undef',
    '$r = 1 << $user->{bits} | $user->{mask};'                                 => '$user->{bits} is undef, $user->{mask} is undef',
    '{ use integer; $r = 1 + $user->{age} }'                                   => '$user->{age} is undef',
    '$r = $user->{name} . $user->{nick};'                                      => '$user->{nick} is undef',
    '$r .= $user->{nick};'                                                     => '$user->{nick} is undef',
    '@l = sort { $a->{n} <=> $b->{n} } {}, { n => 1 };'                        => '$a->{n} is undef',
    'my $sum; $sum += $user->{age};'                                           => '$user->{age} is undef',
    'my $text; $text .= $user->{nick};'                                        => '$user->{nick} is undef',
    'my $product; $product *= $user->{age};'                                   => '$product is undef, $user->{age} is undef, $product is undef, $user->{age} is undef',
    'my $bits; $bits |= $user->{bits}; $bits = undef; $bits ^= $user->{bits};' => '$user->{bits} is undef, $user->{bits} is undef',
    'my $left; { use integer; $left -= $user->{age} }'                         => '$user->{age} is undef',
    '@l = map { $_->{n} + 1 } $user;'                                          => '$_->{n} is undef',
);

marks_are 'a value that is not a number' => (
    '$user->{w} = "3kg"; $r = $user->{w} + 1;'                              => '$user->{w} is "3kg"',
    '$user->{w} = "4kg"; $r = 1 + $user->{w};'                              => '$user->{w} is "4kg"',
    '@$user{qw(w h)} = qw(5kg 2m); $r = $user->{h} * $user->{w};'           => '$user->{w} is "5kg", $user->{h} is "2m"',
    '$user->{w} = "6kg"; $r = $none + $user->{w};'                          => '$user->{w} is "6kg", $none is undef',
    '$user->{w} = "a\nb"; $r = 7 - $user->{w};'                             => '$user->{w} is "a\nb"',
    'my $x = q{a\nb}; my $y = "a\nb"; $r = $x + $y;'                        => '$y is "a\nb", $x is "a\\\\nb"',
    '$user->{w} = "long " x 20; $r = 1 + $user->{w};'                       => '$user->{w} is "long long long long long long long long long long long l..."',
    'my $x = "bad"; my $y = "bad"; $r = $x x $y;'                           => '$y is "bad"',
    'my $x = Scalar::Util::dualvar(2, "bad"); my $y = "bad"; $r = $x + $y;' => '$y is "bad"',
    '$r = 3 + Price->new;'                                                  => 'Price->new is "five"',
    '$r = "3kg" + Price->new;'                                              => 'Price->new is "five", "3kg" is "3kg"',
    '$r = 10; $r -= $user->{name};'                                         => '$user->{name} is "kay"',
    '$r = "3kg" == 3;'                                                      => '"3kg" is "3kg"',
);

marks_are 'no answer is better than a wrong one' => (
    '$r = $user->{$none};'               => '',
    '$r = eval q{$user->{age} + 1};'     => '',
    'warn "Use of uninitialized value";' => '',
);

is warnings_of(<<'END'), <<'END', 'several lines';
use v5.38;
my $user = { name => 'kay' };
my $total = 1 # comment
    + $user->{age} # comment
    # another one
    * 2;
my $size = 1 + length_of(
	$user,
);
sub length_of ($user) { $user->{length} }
END
Use of uninitialized value in multiplication (*) at program.pl line 6.
  4 |     + $user->{age} # comment
    |       ^^^^^^^^^^^^ undef
Use of uninitialized value in addition (+) at program.pl line 7.
  7 | my $size = 1 + length_of(
    |                ^^^^^^^^^^... undef
END

is warnings_of("use v5.38;\nmy \$r =\t'\xE3\x81\x82\xE3\x81\x84' .\t\$ENV{NOTHING_IS_HERE} . 'e\xCC\x81';\n"), <<"END", 'tabs and wide characters';
Use of uninitialized value \$ENV{"NOTHING_IS_HERE"} in concatenation (.) or string at program.pl line 2.
  2 | my \$r =\t'\xE3\x81\x82\xE3\x81\x84' .\t\$ENV{NOTHING_IS_HERE} . 'e\xCC\x81';
    |        \t        \t^^^^^^^^^^^^^^^^^^^^^ undef
END

done_testing;

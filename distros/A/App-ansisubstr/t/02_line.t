use v5.24;
use warnings;
use utf8;
use open IO => ':utf8', ':std';
use Test::More;

use App::ansisubstr;

sub line { App::ansisubstr::ansi_substr_line(@_) }
sub plain { my $s = shift; defined $s ? $s =~ s/\e\[[\d;]*m//gr : undef }

my $text = "あいうえお";
for (
    [ [ $text, 4, 0, 'X'   ], 'あいXうえお' ],
    [ [ $text, 4, 2, 'X'   ], 'あいXえお' ],
    [ [ $text, 5, 3, 'XYZ' ], 'あい◖XYZお' ],
    [ [ $text, 5, 2        ], '◗◖' ],
    [ [ $text, 5, 1, ''    ], 'あい◖えお' ],
    [ [ $text, -3          ], '◗お' ],
    [ [ $text, 0, -1       ], 'あいうえ◖' ],
    [ [ $text, 20, 0, 'X'  ], undef ],
    [ [ $text, 20, 0, 'X', pad => 1 ], $text . ' ' x 10 . 'X' ],
    [ [ $text, 5, 2, undef, lefthalf => '<', righthalf => '>' ], '><' ],
    [ [ '', 0, 0, 'X'      ], 'X' ],
    [ [ '', 0              ], '' ],
) {
    my($args, $expect) = @$_;
    is plain(line(@$args)), $expect,
	sprintf "line(%s)", join ', ', map $_ // 'undef', @$args;
}

like line("\e[45mあいうえお\e[m", 5, 3, "XYZ"),
    qr/^\e\[45mあい◖.*XYZ.*\e\[45mお/, "half keeps color, color resumes";

like line("\e[41mab", 4, 0, "X", pad => 1),
    qr/^\e\[41mab(?:\e\[[\d;]*m)*\e\[m  X\z/, "padding has no color";
is line("ab", 4, 0, "X", pad => 1), "ab  X", "no sequence added to plain text";

# a replacement takes the color at the start of the range, and an
# insertion the color of the character before it
is line("abcdef", 2, 2, "X"), "abXef", "no sequence for plain text";
like line("\e[31mabcdef\e[m", 2, 2, "X"), qr/^\e\[31mab\e\[m\e\[31mX\e\[m\e\[31mef/, "replacement in red";
like line("\e[31mab\e[1mcd\e[mef", 2, 2, "X"), qr/\e\[31m\e\[1mX\e\[m(?!\e\[1)/, "red and bold at the start of the range";
is line("ab\e[31mcdef\e[m", 2, 0, "X"), "abX\e[31mcdef\e[m", "insertion before a color takes the left";
like line("\e[31mab\e[mcdef", 2, 0, "X"), qr/^\e\[31mab\e\[m\e\[31mX\e\[mcdef\z/, "insertion after a color takes the left";
is line("\e[31mab\e[m", 0, 0, "X"), "X\e[31mab\e[m", "insertion at the head has no color";
is line("\e[31mabcdefgh\e[m", 2, 3, ""), "\e[31mab\e[m\e[31mfgh\e[m", "removal leaves no empty color";
is line("\e[31mabcdefgh\e[m", 0, 3, ""), "\e[31mdefgh\e[m", "removal at the head leaves no empty color";
is line("\e[31mabcdefgh\e[m", 2, 0, ""), "\e[31mab\e[m\e[31mcdefgh\e[m", "empty insertion leaves no empty color";
like line("\e[1mab\e[m", 1, 1, "\e[31mX\e[m"), qr/\e\[1m\e\[31mX\e\[m/, "colored replacement over bold";

done_testing;

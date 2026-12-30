=pod

A value that is defined, but cannot be used like this.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;
use Devel::Pinpoint::Function qw(conversions_in);

my $SETUP = <<'END' =~ s/\n */ /gr;
no warnings qw(void);
package Tied { sub TIESCALAR { bless [] } sub FETCH { "\x{3042}" } }
package Text { use overload '""' => sub { "\x{3042}" }, '0+' => sub { 0 }, fallback => 1 }
sub zero { 0 }
sub none { () }
my ($r, @l, %h) = 1;
my $order = { price => 1200, count => 0, half => 0.5, note => 'none', empty => '' };
my $user = { name => 'kay', wide => "\x{3042}\x{3044}", latin => "\xe9", color => '#ff0000' };
my $was_run = 0;
my ($position, $width, $format) = (9, 3, '%s and %s');
my $object = bless [], 'Text';
tie my $tied, 'Tied';
open my $null, '>', '/dev/null';
sub try :prototype(&) { my ($code) = @_; eval { $code->(); 1 } or warn $@ }
END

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

marks_are 'division by zero' => (
    'try { $r = $order->{price} / $order->{count} }'                            => '$order->{count} is 0',
    'try { $r = 1 / $order->{half} + $order->{price} / $h{a} }'                 => '$h{a} is undef, $h{a} is undef',
    'try { $r = 5; $r /= $order->{count} }'                                     => '$order->{count} is 0',
    'try { $r = $order->{price} / ($order->{count} * 2) }'                      => '($order->{count} * 2) is 0',
    'try { $r = $order->{price} % $order->{half} }'                             => '$order->{half} is 0.5',
    'try { use integer; $r = $order->{price} / zero() }'                        => 'zero() is 0',
    'try { use integer; $r = $order->{price} % zero() }'                        => 'zero() is 0',
    'try { no warnings; $r = $order->{price} / $order->{note} }'                => '$order->{note} is "none"',
    'try { no warnings; $r = $order->{price} / $order->{empty} }'               => '$order->{empty} is ""',
    'my $nearly = 1 - 2 ** -53; try { $r = $order->{price} % $nearly }'         => '$nearly is 0.99999999999999989',
    'my $almost = "0.9999999999999999"; try { $r = $order->{price} % $almost }' => '$almost is 0.99999999999999989',
    'try { $r = $order->{price} / 0 }'                                          => '',
    'try { die "Illegal division by zero at ", __FILE__, " line 1.\n" }'        => '',
);

marks_are 'a wide character' => (
    'say $null $user->{wide}'                                                   => '$user->{wide} has U+3042',
    'print $null "a", $user->{wide}, $user->{name}'                             => '$user->{wide} has U+3042',
    'print $null $user->{latin}, "\x{3044}"'                                    => '"\x{3044}" has U+3044',
    'printf $null "%s-%s", $user->{wide}, "a"'                                  => '$user->{wide} has U+3042',
    '@l = ("a", $user->{wide}); say $null @l, 1'                                => '@l has U+3042',
    'say $null @l, none(), 1'                                                   => '',
    'say $null "a", join "", @l'                                                => 'join "", @l has U+3042',
    'say $null $tied'                                                           => '',
    'say $null $object'                                                         => '',
    'printf $null "%5s %d %05.1f", $user->{wide}, 1, 2'                         => '$user->{wide} has U+3042',
    'printf $null "%s-%s-%s", 1, @l'                                            => '@l has U+3042',
    'printf $null "%c%.0s", 256, $user->{wide}'                                 => '',
    '{ no warnings "numeric"; printf $null "%d%s", $user->{wide}, "\x{3044}" }' => '"\x{3044}" has U+3044',
    '{ no warnings "redundant"; printf $null "%s", "\x{3044}", $user->{wide} }' => '"\x{3044}" has U+3044',
    '{ local $\ = "\x{3044}"; say $null $user->{wide} }'                        => '$user->{wide} has U+3042',
    '{ local $\ = "\x{3044}"; print $null $user->{name} }'                      => '',
    '{ local $, = "\x{3042}"; say $null 1, 2 }'                                 => '',
);

# To read a tied $, or to ask an object whether it is true, would run code of the program. Then $was_run gives a mark.
marks_are 'a tied separator' => (
    'package Loud { sub TIESCALAR { bless [] } sub FETCH { $was_run = 9 } }'                                            => '',
    'package False { our @ISA = "Loud"; use overload bool => sub { $was_run = 9; 0 } }'                                 => '',
    'tie $,, "Loud"; print $null $user->{wide}; untie $,; $r = substr $user->{name}, $was_run'                          => '',
    'tie $,, "False"; bless tied $,, "False"; print $null $user->{wide}; untie $,; $r = substr $user->{name}, $was_run' => '',
);

marks_are 'outside of a text' => (
    '$r = substr $user->{name}, $position'                                   => '$user->{name} is 3 characters, $position is 9',
    '$r = substr $user->{name}, 9'                                           => '$user->{name} is 3 characters',
    '$r = substr $user->{name}, $position, $width'                           => '$user->{name} is 3 characters, $position is 9',
    '$r = substr $user->{name}, -$position, $width'                          => '$user->{name} is 3 characters, -$position is -9, $width is 3',
    'try { substr($user->{name}, $position) = "x" }'                         => '$user->{name} is 3 characters, $position is 9',
    'try { substr($user->{name}, $position, 1, "x") }'                       => '$user->{name} is 3 characters, $position is 9',
    '{ use bytes; $r = substr $user->{wide}, $position }'                    => '',
    'my $digits = "01234"; $r = $digits + 1; $r = substr $digits, $position' => '$digits is 5 characters, $position is 9',
    '$! = 2; $r = substr $user->{name}, $! + 5'                              => '$user->{name} is 3 characters, $! + 5 is 7',
    '$! = 99999; my $size = length $!; $r = substr($!, 999) // $size'        => '$! is ' . do { local $! = 99999; length $! } . ' characters',
    'my $short = "x"; $r = substr $short, $position'                         => '$short is 1 character, $position is 9',
);

marks_are 'a number that a function does not take' => (
    'try { $r = sqrt($order->{count} - 4) }' => '$order->{count} - 4 is -4',
    'use Scalar::Util; my $both = Scalar::Util::dualvar(-4, "42"); try { $r = sqrt $both }' => '$both is -4',
    'my $exact = -1.23456789; try { $r = sqrt $exact }' => '$exact is -1.23456789',
    'try { $r = sqrt($object - 1) }' => '$object - 1 is -1',
    'try { $r = log $object }' => '$object is 0',
    'try { no warnings; $r = log $order->{note} }' => '$order->{note} is "none"',
    'try { $r = 1 + log $order->{count} }' => '$order->{count} is 0',
    '$r = chr($order->{count} - 4)' => '$order->{count} - 4 is -4',
    '$r = "-" x ($width - length $user->{color})' => '($width - length $user->{color}) is -4',
    '$r = "-" x (9 ** 9 ** 9)' => '(9 ** 9 ** 9) is Inf',
    'try { $r = hex $user->{wide} }' => '$user->{wide} has U+3042',
    '$r = hex $user->{color}' => '$user->{color} is "#ff0000"',
    '$r = oct($user->{name}) + 1' => '',
    '$r = hex "$user->{color}\n"' => '"$user->{color}\n" is "#ff0000\n"',
    'try { no warnings; $r = log $user->{wide} }' => qq{\$user->{wide} is "\xe3\x81\x82\xe3\x81\x84"},
    '$r = oct "0b12"' => '',
);

marks_are 'a format' => (
    '$r = sprintf "%s and %s", $user->{name}'               => '"%s and %s" needs 2 values, gets 1',
    '$r = sprintf $format, $user->{name}'                   => '$format needs 2 values, gets 1',
    '$r = sprintf "%d%%"'                                   => '"%d%%" needs 1 value, gets 0',
    '$r = sprintf "%s", $user->{name}, $position, $width'   => '$position is not used, $width is not used',
    '@l = (1, 2); $r = sprintf "%s", @l'                    => '"%s" needs 1 value, gets 2',
    '$r = sprintf "%*d", $width'                            => '"%*d" needs 2 values, gets 1',
    '{ no warnings "printf"; $r = sprintf "%vs %s %s", 1 }' => '',
    '$r = sprintf q{%2$s}, $user->{name}'                   => '',
    'printf $null "%s-%s\n", $user->{name}'                 => '"%s-%s\n" needs 2 values, gets 1',
);

subtest 'perl has nothing to say about a format with as many values as it is known to need' => sub {
    my ($known, @wrong) = 0;
    for my $size ('', qw(h hh l ll q L V z t j)) {
        for my $format (map { ("%$size$_", "%*.2$size$_", "%v$size$_") } 'a' .. 'z', 'A' .. 'Z') {
            my $uses = conversions_in($format) // next;
            $known++;
            local $SIG{__WARN__} = sub { push @wrong, "$format: $_[0]" };
            my $text             = sprintf $format, (1) x @$uses;
        }
    }
    is \@wrong, [];
    cmp_ok $known, '>', 300;
};

done_testing;

use strict;
use warnings;
use Test::More;
use Time::HiRes qw(time);
use Date::Parse qw(str2time strptime);
use Date::Language;

# Parenthesised comments are stripped in one linear pass, and input
# longer than 1024 characters is rejected before any parsing.

my $date  = "1 Jan 2024 00:00:00 +0000";
my $epoch = 1704067200;

sub fields { join ",", map { defined $_ ? $_ + 0 : "u" } strptime($_[0]) }

my $want = fields($date);

my @ok = (
    [ "no comment",          $date ],
    [ "one comment",         "1 Jan 2024 (Mon) 00:00:00 +0000" ],
    [ "several comments",    "(x) 1 Jan (y) 2024 00:00:00 +0000 (z)" ],
    [ "nested comment",      "$date (a (b) c)" ],
    [ "deeply nested empty", "$date ((()))" ],
    [ "trailing zone name",  "Mon, $date (UTC)" ],
);
for my $c (@ok) {
    my ($name, $str) = @$c;
    is( str2time($str), $epoch, "str2time: $name" );
    is( fields($str),   $want,  "strptime: $name" );
}

# A comment that swallows the time leaves the date alone.
is( fields("1 Jan 2024 (00:00:00) +0000"), "u,u,u,1,0,124,0,20", "comment replaces the time" );

# An unmatched paren is kept in the string, so the parse fails as before.
my @unbalanced = (
    "$date (unclosed",
    "$date stray)",
    "$date ((x)",
    "$date (x))",
    "($date",
    "$date)",
    "1 Jan (2024 00:00:00 +0000",
    "1 Jan 2024)(00:00:00 +0000",
);
for my $str (@unbalanced) {
    is( str2time($str), undef, "unbalanced fails: $str" );
    is( scalar( my @t = strptime($str) ), 0, "unbalanced strptime empty: $str" );
}

# Length guard: 1024 characters still parse, 1025 do not.
my $pad = 1024 - length($date) - 1;
my $n   = int( $pad / 2 );
my $fit = "$date " . "(" x $n . ")" x $n . ( $pad % 2 ? " " : "" );
is( length $fit, 1024, "guard boundary input is 1024 chars" );
is( str2time($fit), $epoch, "1024 chars of nested comments still parse" );
is( str2time("$fit "), undef, "1025 chars are rejected" );
is( scalar( my @t = strptime("$fit ") ), 0, "strptime rejects 1025 chars" );

my $german = Date::Language->new('German');
is( $german->str2time("1 Jan 2024 (Mo) 00:00:00 +0000"), $epoch, "German: comment stripped" );

# 64 KB of nested parens must not cost quadratic time.
my $deep  = "(" x 32768 . ")" x 32768;
my $start = time;
is( str2time("$date $deep"), undef, "64 KB nested input rejected by str2time" );
is( $german->str2time("1 Jan 2024 $deep"), undef, "64 KB nested input rejected by German" );
my $elapsed = time - $start;
cmp_ok( $elapsed, '<', 2, "64 KB nested input handled fast (${elapsed}s)" );

# Under the length guard, 499 nested pairs cost about what 499 flat pairs
# of the same length cost; a quadratic strip makes them 10x+ slower.
sub best_time {
    my ($str, $best) = @_;
    for ( 1 .. 5 ) {
        my $t0 = time;
        str2time($str) for 1 .. 40;
        my $d = time - $t0;
        $best = $d if !defined $best || $d < $best;
    }
    return $best;
}
my $nested = "$date " . "(" x 499 . ")" x 499;
my $flat   = "$date " . "()" x 499;
is( length $nested, length $flat, "nested and flat inputs have the same length" );
my ( $t_nested, $t_flat ) = ( best_time($nested), best_time($flat) );
cmp_ok( $t_nested, '<', 4 * $t_flat, "nested comments strip in linear time (${t_nested}s vs ${t_flat}s)" );

done_testing;

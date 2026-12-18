use strict;
use warnings;
use Test::More;

use Date::Easter;

# macOS and BSD ship ncal, which prints Easter with -e (Western) and
# -o (Orthodox). It is a second, unrelated implementation. Skip when it
# is missing or is not the BSD one.
my $ncal = `ncal -e 2026 2>/dev/null`;
plan skip_all => 'ncal -e is not available' unless defined $ncal && $ncal =~ /^April\s+5 2026\s*$/;

my %month;
@month{qw(January February March April May June July August September October November December)} = 1 .. 12;

sub ncal {
    my ( $flag, $year ) = @_;
    open( my $pipe, '-|', 'ncal', $flag, $year ) or return;
    my $out = do { local $/; <$pipe> };
    close $pipe;
    return unless defined $out;
    return unless $out =~ /^(\w+)\s+(\d+) \Q$year\E\s*$/;
    return ( $month{$1}, $2 );
}

# ncal uses the Gregorian calendar from 1583 on, so every year in the
# range below is comparable.
my ( @bad_w, @bad_o );
# ncal starts a process per year, so a full run takes minutes. By default
# check every year from 1990 to 2060, every 3rd year from 1583, and every
# 37th year after that up to 9999. EASTER_FULL_NCAL=1 checks every year.
my @years = ( 1990 .. 2060 );
push @years, grep { $_ % 3 == 0 } 1583 .. 1989;
push @years, grep { ( $_ - 2060 ) % 37 == 0 } 2061 .. 9999;
@years = ( 1583 .. 9999 ) if $ENV{EASTER_FULL_NCAL};
for my $year (@years) {
    my @w = ncal( '-e', $year );
    my @o = ncal( '-o', $year );
    push @bad_w, "$year: ncal @w, got " . join( ' ', gregorian_easter($year) )
      if "@w" ne join( ' ', gregorian_easter($year) );
    push @bad_o, "$year: ncal @o, got " . join( ' ', orthodox_easter($year) )
      if "@o" ne join( ' ', orthodox_easter($year) );
}
is( scalar @bad_w, 0, 'gregorian_easter agrees with ncal -e, 1583 to 9999 (sampled)' ) or diag join "\n", grep { defined } @bad_w[ 0 .. 9 ];
is( scalar @bad_o, 0, 'orthodox_easter agrees with ncal -o, 1583 to 9999 (sampled)' ) or diag join "\n", grep { defined } @bad_o[ 0 .. 9 ];

done_testing();

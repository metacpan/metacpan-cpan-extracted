use strict;
use warnings;
use Test::More;

use Date::Passover qw(:all);

# Compare the other holidays, years 1 to 9999, with the Python convertdate
# library (see t/data/README).
my $file = 't/data/holidays-reference.txt';
open my $fh, '<', $file or BAIL_OUT("Cannot read $file: $!");

my %bad;
my $rows = 0;
while ( my $line = <$fh> ) {
    next if $line =~ /^#/;
    my ( $year, @e ) = split ' ', $line;
    $rows++;
    my %got = (
        yomkippur => [ yomkippur($year) ],
        sukkot    => [ sukkot($year) ],
        purim     => [ purim($year) ],
        shavuot   => [ shavuot($year) ],
        hanukkah  => [ hanukkah($year) ],
    );
    my @names = qw(yomkippur sukkot purim shavuot hanukkah);
    for my $i ( 0 .. 4 ) {
        my $want = "$e[2*$i] $e[2*$i+1]";
        my $have = "@{ $got{ $names[$i] } }";
        $bad{ $names[$i] }++ if $have ne $want;
    }
}
close $fh;

is( $rows, 9999, 'reference table has years 1 to 9999' );
is( $bad{$_} || 0, 0, "$_ matches the reference" )
  for qw(yomkippur sukkot purim shavuot hanukkah);

# A few well known dates.
is( yomkippur(2024)->ymd, '2024-10-12', 'Yom Kippur 2024' );
is( sukkot(2024)->ymd,    '2024-10-17', 'Sukkot 2024' );
is( purim(2024)->ymd,     '2024-03-24', 'Purim 2024 (a leap year, Adar II)' );
is( shavuot(2024)->ymd,   '2024-06-12', 'Shavuot 2024' );
is( hanukkah(2024)->ymd,  '2024-12-26', 'Hanukkah 2024 (the candles are lit the evening before)' );
is( hanukkah(2013)->ymd,  '2013-11-28', 'Hanukkah 2013, Thanksgivukkah' );

# Not exported by default.
{
    package Other;
    Date::Passover->import;
    main::ok( !Other->can('hanukkah'), 'hanukkah is not exported by default' );
    main::ok( Other->can('passover'),  'passover is exported by default' );
}
ok( main->can('hanukkah'), 'hanukkah is imported by :all' );

# Errors.
for my $f ( \&yomkippur, \&sukkot, \&purim, \&shavuot, \&hanukkah ) {
    eval { $f->('x') };
    like( $@, qr/not an integer/, 'bad year croaks' );
    eval { $f->(0) };
    like( $@, qr/out of range/, 'year 0 croaks' );
}

done_testing();

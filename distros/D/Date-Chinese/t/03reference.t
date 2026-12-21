use strict;
use warnings;
use Test::More;

use Date::Chinese;

# yearofthe() against an independent count. The sixty-year cycle starts
# at jia-zi, wood rat, which 1984 was; so for any year, the stem is
# (year - 4) mod 10 and the branch is (year - 4) mod 12, counting from
# zero. Each element covers two stems.

my @elements = qw( wood wood fire fire earth earth metal metal water water );
my @animals  = qw( rat ox tiger hare dragon snake horse sheep monkey fowl dog pig );

sub expect {
    my $year = shift;
    my $n    = $year - 4;
    return "Year of the $animals[ $n % 12 ], $elements[ $n % 10 ]";
}

my @wrong;
for my $year ( -3000 .. 5000 ) {
    push @wrong, $year unless yearofthe($year) eq expect($year);
}
is_deeply( \@wrong, [], 'every year from -3000 to 5000 agrees with the count from 1984' );

# Years whose names are well known
is( yearofthe(1984), 'Year of the rat, wood',    '1984: wood rat, the start of a cycle' );
is( yearofthe(2024), 'Year of the dragon, wood', '2024: wood dragon' );
is( yearofthe(2025), 'Year of the snake, wood',  '2025: wood snake' );
is( yearofthe(2026), 'Year of the horse, fire',  '2026: fire horse' );
is( yearofthe(2044), 'Year of the rat, wood',    '2044: sixty years after 1984' );
is( yearofthe(1924), 'Year of the rat, wood',    '1924: sixty years before 1984' );

# The cycle repeats every 60 years and the animals every 12
for my $year ( 1900, 1, 0, -1, -60, 3000 ) {
    is( yearofthe( $year + 60 ), yearofthe($year), "$year and " . ( $year + 60 ) . ' are the same year of the cycle' );
}
my ($animal_2000) = yearofthe(2000) =~ /the (\w+),/;
my ($animal_2012) = yearofthe(2012) =~ /the (\w+),/;
is( $animal_2012, $animal_2000, 'the animals repeat every 12 years' );

# Digit strings, as from a form or a file
is( yearofthe('2026'),  yearofthe(2026), "'2026'" );
is( yearofthe('+2026'), yearofthe(2026), "'+2026'" );

done_testing();

use strict;
use warnings;
use Test::More;

# The test for the birthday tradition, from t/lore/TEMPLATE.t.

use Date::DayOfWeek::Lore qw(lore_data);
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'birthday';

# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2001-01-01' => 'Monday\'s child is fair of face.',
    '2001-01-02' => 'Tuesday\'s child is full of grace.',
    '2001-01-03' => 'Wednesday\'s child is full of woe.',
    '2001-01-04' => 'Thursday\'s child has far to go.',
    '2001-01-05' => 'Friday\'s child is loving and giving.',
    '2001-01-06' => 'Saturday\'s child works hard for his living.',
    '2001-01-07' => 'The child that is born on the Sabbath day is great, and good, and fair, and gay.',
);
# END KNOWN DATES

my $data = lore_data($name);
ok( $data->{title}, "$name has a title" );

for my $date ( sort keys %known ) {
    my ( $y, $m, $d ) = $date =~ /^(-?\d+)-(\d\d)-(\d\d)$/ or die "bad date $date";
    my $position = cycle_position( $data->{cycle} || 'weekday', $d + 0, $m + 0, $y + 0 );
    is( row_text( $data->{rows}{$position} ), $known{$date}, "$name on $date ($position)" );
}

# The text of a row: a line, lines joined with a space, or an object's text.
sub row_text {
    my $row = shift;
    return undef unless defined $row;
    $row = $row->{text} if ref $row eq 'HASH';
    return ref $row eq 'ARRAY' ? join( ' ', @$row ) : $row;
}

done_testing();

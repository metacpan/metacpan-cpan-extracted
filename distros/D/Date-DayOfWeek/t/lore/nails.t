use strict;
use warnings;
use Test::More;

# The test for the nails tradition, from t/lore/TEMPLATE.t.

use Date::DayOfWeek::Lore qw(lore_data);
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'nails';

# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2001-01-01' => 'Cut your nails on a Monday, cut them for news.',
    '2001-01-02' => 'Cut your nails on a Tuesday, a new pair of shoes.',
    '2001-01-03' => 'Cut your nails on a Wednesday, cut them for health.',
    '2001-01-04' => 'Cut your nails on a Thursday, cut them for wealth.',
    '2001-01-05' => 'Cut your nails on a Friday, cut them for woe.',
    '2001-01-06' => 'Cut your nails on a Saturday, a journey to go.',
    '2001-01-07' => 'Cut your nails on a Sunday, you cut them for evil, For all the next week you\'ll be ruled by the devil.',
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

use strict;
use warnings;
use Test::More;

# The test for one tradition. To use it:
#
#   1. Copy this file to t/lore/<name>.t, where <name> is the tradition's
#      data file name (lib/Date/DayOfWeek/Lore/<name>.json).
#   2. Replace CHANGE_ME below with that name.
#   3. Fill in KNOWN DATES with dates from the sources and the exact text
#      the tradition gives for each. Use undef for a day it says nothing
#      about. Check each weekday before you trust it.
#   4. Add t/lore/<name>.t to MANIFEST.
#
# Write this test before the data file, so it fails first (see
# Date::DayOfWeek::Lore::Authoring). The generic checks in t/20lore-files.t
# run on every tradition as well.

use Date::DayOfWeek::Lore qw(lore_data);
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'CHANGE_ME';
plan skip_all => 'This is the template: copy it and replace CHANGE_ME'
    if $name eq 'CHANGE' . '_ME';

# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2026-12-18' => 'The text for a Friday',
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

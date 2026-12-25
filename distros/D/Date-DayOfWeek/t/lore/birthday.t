use strict;
use warnings;
use utf8;
use Test::More;

# The test for the birthday tradition, from t/lore/TEMPLATE.t.

use Date::DayOfWeek::Lore qw( lore lore_data );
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

# --- variants (issue #1) ---
{
    my $data = lore_data($name);
    my $has = $data->{variants} || {};
  {

    sub vtext { my @a = @_; return eval { scalar lore(@a) } }
    is_deeply( [ sort keys %$has ], ['baldwinsville_ny', 'harpers_1887', 'massachusetts', 'northall_1892'], 'the variants are baldwinsville_ny, harpers_1887, massachusetts, northall_1892' );
    # baldwinsville_ny
    is( scalar keys %{ ( $has->{'baldwinsville_ny'} || {} )->{rows} || {} }, 7, 'variant baldwinsville_ny has 7 rows' );
    is( vtext( 20, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'But the child that is born on the Sabbath day Is blithe and bonny, good and gay.', 'variant baldwinsville_ny on 2026-12-20' );
    is( vtext( 21, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Monday\'s child is fair of face,', 'variant baldwinsville_ny on 2026-12-21' );
    is( vtext( 22, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Tuesday\'s child is full of grace,', 'variant baldwinsville_ny on 2026-12-22' );
    is( vtext( 23, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Wednesday\'s child is sour and sad,', 'variant baldwinsville_ny on 2026-12-23' );
    is( vtext( 24, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Thursday\'s child is merry and glad,', 'variant baldwinsville_ny on 2026-12-24' );
    is( vtext( 25, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Friday\'s child is loving and giving,', 'variant baldwinsville_ny on 2026-12-25' );
    is( vtext( 26, 12, 2026, $name, variant => 'baldwinsville_ny' ), 'Saturday\'s child must work for a living;', 'variant baldwinsville_ny on 2026-12-26' );
    ok( ( $has->{'baldwinsville_ny'} || {} )->{sources} && @{ $has->{'baldwinsville_ny'}{sources} } >= 1, 'variant baldwinsville_ny has a source' );
    # harpers_1887
    is( scalar keys %{ ( $has->{'harpers_1887'} || {} )->{rows} || {} }, 7, 'variant harpers_1887 has 7 rows' );
    is( vtext( 20, 12, 2026, $name, variant => 'harpers_1887' ), 'But the child that is born on Sabbath-day Is bonnie and happy, and wise and gay.', 'variant harpers_1887 on 2026-12-20' );
    is( vtext( 21, 12, 2026, $name, variant => 'harpers_1887' ), 'Monday\'s child is fair of face.', 'variant harpers_1887 on 2026-12-21' );
    is( vtext( 22, 12, 2026, $name, variant => 'harpers_1887' ), 'Tuesday\'s child is full of grace.', 'variant harpers_1887 on 2026-12-22' );
    is( vtext( 23, 12, 2026, $name, variant => 'harpers_1887' ), 'Wednesday\'s child is loving and giving.', 'variant harpers_1887 on 2026-12-23' );
    is( vtext( 24, 12, 2026, $name, variant => 'harpers_1887' ), 'Thursday\'s child works hard for a living.', 'variant harpers_1887 on 2026-12-24' );
    is( vtext( 25, 12, 2026, $name, variant => 'harpers_1887' ), 'Friday\'s child is full of woe.', 'variant harpers_1887 on 2026-12-25' );
    is( vtext( 26, 12, 2026, $name, variant => 'harpers_1887' ), 'Saturday\'s child has far to go.', 'variant harpers_1887 on 2026-12-26' );
    ok( ( $has->{'harpers_1887'} || {} )->{sources} && @{ $has->{'harpers_1887'}{sources} } >= 1, 'variant harpers_1887 has a source' );
    # massachusetts
    is( scalar keys %{ ( $has->{'massachusetts'} || {} )->{rows} || {} }, 7, 'variant massachusetts has 7 rows' );
    is( vtext( 20, 12, 2026, $name, variant => 'massachusetts' ), 'The bairn that is born on fair Sunday Is bonny and loving, and blithe and gay.', 'variant massachusetts on 2026-12-20' );
    is( vtext( 21, 12, 2026, $name, variant => 'massachusetts' ), 'Monday\'s bairn is fair in the face,', 'variant massachusetts on 2026-12-21' );
    is( vtext( 22, 12, 2026, $name, variant => 'massachusetts' ), 'Tuesday\'s bairn is full of grace,', 'variant massachusetts on 2026-12-22' );
    is( vtext( 23, 12, 2026, $name, variant => 'massachusetts' ), 'Wednesday\'s bairn is loving and giving,', 'variant massachusetts on 2026-12-23' );
    is( vtext( 24, 12, 2026, $name, variant => 'massachusetts' ), 'Thursday\'s bairn works hard for a living,', 'variant massachusetts on 2026-12-24' );
    is( vtext( 25, 12, 2026, $name, variant => 'massachusetts' ), 'Friday\'s bairn is a child of woe,', 'variant massachusetts on 2026-12-25' );
    is( vtext( 26, 12, 2026, $name, variant => 'massachusetts' ), 'Saturday\'s bairn has far to go.', 'variant massachusetts on 2026-12-26' );
    ok( ( $has->{'massachusetts'} || {} )->{sources} && @{ $has->{'massachusetts'}{sources} } >= 1, 'variant massachusetts has a source' );
    # northall_1892
    is( scalar keys %{ ( $has->{'northall_1892'} || {} )->{rows} || {} }, 7, 'variant northall_1892 has 7 rows' );
    is( vtext( 20, 12, 2026, $name, variant => 'northall_1892' ), 'Sunday\'s child is full of grace,', 'variant northall_1892 on 2026-12-20' );
    is( vtext( 21, 12, 2026, $name, variant => 'northall_1892' ), 'Monday\'s child is full in the face,', 'variant northall_1892 on 2026-12-21' );
    is( vtext( 22, 12, 2026, $name, variant => 'northall_1892' ), 'Tuesday\'s child is solemn and sad,', 'variant northall_1892 on 2026-12-22' );
    is( vtext( 23, 12, 2026, $name, variant => 'northall_1892' ), 'Wednesday\'s child is merry and glad,', 'variant northall_1892 on 2026-12-23' );
    is( vtext( 24, 12, 2026, $name, variant => 'northall_1892' ), 'Thursday\'s child is inclined to thieving,', 'variant northall_1892 on 2026-12-24' );
    is( vtext( 25, 12, 2026, $name, variant => 'northall_1892' ), 'Friday\'s child is free in giving,', 'variant northall_1892 on 2026-12-25' );
    is( vtext( 26, 12, 2026, $name, variant => 'northall_1892' ), 'And Saturday\'s child works hard for his living.', 'variant northall_1892 on 2026-12-26' );
    ok( ( $has->{'northall_1892'} || {} )->{sources} && @{ $has->{'northall_1892'}{sources} } >= 1, 'variant northall_1892 has a source' );
    ok( !eval { lore( 21, 12, 2026, $name, variant => 'no_such_variant' ); 1 }, 'an unknown variant croaks' );
    like( $@, qr/has no variant 'no_such_variant'/, 'and says so' );
  }

    # without a variant, the rows are the ones the tradition always had
    for my $date ( sort keys %known ) {
        my ( $y, $m, $dd ) = split /-/, $date;
        is( scalar lore( $dd + 0, $m + 0, $y + 0, $name ), $known{$date}, "no variant: $date is unchanged" );
    }
}


done_testing();

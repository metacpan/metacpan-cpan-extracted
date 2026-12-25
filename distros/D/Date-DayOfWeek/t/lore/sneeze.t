use strict;
use warnings;
use utf8;
use Test::More;

# The test for the sneeze tradition, from t/lore/TEMPLATE.t.

use Date::DayOfWeek::Lore qw( lore lore_data );
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'sneeze';

# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2001-01-01' => 'If you sneeze on a Monday, you sneeze for danger.',
    '2001-01-02' => 'Sneeze on a Tuesday, kiss a stranger.',
    '2001-01-03' => 'Sneeze on a Wednesday, sneeze for a letter.',
    '2001-01-04' => 'Sneeze on a Thursday something better.',
    '2001-01-05' => 'Sneeze on a Friday, sneeze for sorrow.',
    '2001-01-06' => 'Sneeze on a Saturday, see your sweetheart tomorrow.',
    '2001-01-07' => 'Sneeze on a Sunday, your safety seek: The devil will have you the whole of the week.',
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

# --- variants (issue #13) ---
{
    my $data = lore_data($name);
    my $has = $data->{variants} || {};
  {

    sub vtext { my @a = @_; return eval { scalar lore(@a) } }
    is_deeply( [ sort keys %$has ], ['new_england'], 'the variants are new_england' );
    # new_england
    is( scalar keys %{ ( $has->{'new_england'} || {} )->{rows} || {} }, 1, 'variant new_england has 1 rows' );
    is( vtext( 20, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-20' );
    is( vtext( 21, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-21' );
    is( vtext( 22, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-22' );
    is( vtext( 23, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-23' );
    is( vtext( 24, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-24' );
    is( vtext( 25, 12, 2026, $name, variant => 'new_england' ), undef, 'variant new_england on 2026-12-25' );
    is( vtext( 26, 12, 2026, $name, variant => 'new_england' ), 'If you sneeze on Saturday, you will have company on Sunday.', 'variant new_england on 2026-12-26' );
    ok( ( $has->{'new_england'} || {} )->{sources} && @{ $has->{'new_england'}{sources} } >= 1, 'variant new_england has a source' );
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

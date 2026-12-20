use strict;
use warnings;
use Test::More;

# The test for the sneeze tradition, from t/lore/TEMPLATE.t.

use Date::DayOfWeek::Lore qw(lore_data);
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

done_testing();

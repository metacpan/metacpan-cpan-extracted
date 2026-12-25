use strict;
use warnings;
use Test::More;

# The test for the unlucky tradition, from t/lore/TEMPLATE.t. It checks the
# wording against what the sources print, one date for each weekday.

use Date::DayOfWeek::DataFile qw(find_data_files);
use Date::DayOfWeek::Lore qw( lore lore_data lore_values );
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'unlucky';

# 20 December 2026 is a Sunday, so the week of 20 to 26 December has every weekday.
# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2026-12-20' => undef,
    '2026-12-21' => undef,
    '2026-12-22' => undef,
    '2026-12-23' => undef,
    '2026-12-24' => undef,
    '2026-12-25' => 'It is unlucky to travel on Friday. Never begin a piece of work on Friday; it is bad luck. Seafaring men will not sail on Friday. If you begin a piece of work on Friday, it will be a very short or a very long job. It is bad luck to cut your finger-nails on Friday. As with the superstitious generally, Friday is a very unlucky day. Housekeepers will prefer paying a quarter\'s rent extra to going into a house on that day.',
    '2026-12-26' => undef,
);
# END KNOWN DATES

my $shipped = find_data_files('Lore')->{$name};

{

    my $data = eval { lore_data($name) } || { rows => {} };
    ok( $data->{title}, "$name has a title" );
    ok( scalar @{ $data->{sources} || [] } >= 1, "$name has a source" );
    is( scalar keys %{ $data->{rows} }, 1, "$name has 1 rows" );

    for my $date ( sort keys %known ) {
        my ( $y, $m, $dd ) = $date =~ /^(-?\d+)-(\d\d)-(\d\d)$/ or die "bad date $date";
        my $position = cycle_position( 'weekday', $dd + 0, $m + 0, $y + 0 );
        is( row_text( $data->{rows}{$position} ), $known{$date}, "$name on $date ($position)" );
        is( text_of( $dd + 0, $m + 0, $y + 0, $name ), $known{$date}, "lore() gives the same for $date" );
        is_deeply( list_of( $dd + 0, $m + 0, $y + 0, $name ), defined $known{$date} ? [ $known{$date} ] : [], "lore() in list context for $date" );
    }

    is( scalar( () = eval { lore_values($name) } ), 2, 'lore_values has a key and a text for each row' );

    my %examples = map { $_->{date} . '|' . ( $_->{variant} || '' ) => $_ } @{ $data->{examples} || [] };
    ok( scalar keys %examples >= 1, 'there is at least one example' );
    for my $e ( sort { $a->{date} cmp $b->{date} } values %examples ) {
        my ( $y, $m, $dd ) = split /-/, $e->{date};
        my @opt = defined $e->{variant} ? ( variant => $e->{variant} ) : ();
        is( text_of( $dd + 0, $m + 0, $y + 0, $name, @opt ), $e->{text}, "example $e->{date} $name" . ( $e->{variant} ? " ($e->{variant})" : '' ) );
    }
}

# What lore() gives, or undef if it croaks (the data file is missing).
sub text_of { my @a = @_; return eval { scalar lore(@a) } }
sub list_of { my @a = @_; return eval { [ lore(@a) ] } || ['lore() croaked'] }

# The text of a row: a line, lines joined with a space, or an object's text.
sub row_text {
    my $row = shift;
    return undef unless defined $row;
    $row = $row->{text} if ref $row eq 'HASH';
    return ref $row eq 'ARRAY' ? join( ' ', @$row ) : $row;
}

done_testing();

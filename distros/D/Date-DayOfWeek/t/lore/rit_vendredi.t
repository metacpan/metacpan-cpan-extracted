use strict;
use warnings;
use utf8;
use Test::More;

# The test for the rit_vendredi tradition, from t/lore/TEMPLATE.t. It checks the
# wording against what the sources print, one date for each weekday.

use Date::DayOfWeek::DataFile qw(find_data_files);
use Date::DayOfWeek::Lore qw( lore lore_data lore_values );
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'rit_vendredi';

# 20 December 2026 is a Sunday, so the week of 20 to 26 December has every weekday.
# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2026-12-20' => 'Tel qui rit vendredi, dimanche pleurera.',
    '2026-12-21' => undef,
    '2026-12-22' => undef,
    '2026-12-23' => undef,
    '2026-12-24' => undef,
    '2026-12-25' => 'Tel qui rit vendredi, dimanche pleurera.',
    '2026-12-26' => undef,
);
# END KNOWN DATES

my $shipped = find_data_files('Lore')->{$name};

{

    my $data = eval { lore_data($name) } || { rows => {} };
    ok( $data->{title}, "$name has a title" );
    ok( scalar @{ $data->{sources} || [] } >= 1, "$name has a source" );
    is( scalar keys %{ $data->{rows} }, 2, "$name has 2 rows" );

    for my $date ( sort keys %known ) {
        my ( $y, $m, $dd ) = $date =~ /^(-?\d+)-(\d\d)-(\d\d)$/ or die "bad date $date";
        my $position = cycle_position( 'weekday', $dd + 0, $m + 0, $y + 0 );
        is( row_text( $data->{rows}{$position} ), $known{$date}, "$name on $date ($position)" );
        is( text_of( $dd + 0, $m + 0, $y + 0, $name ), $known{$date}, "lore() gives the same for $date" );
        is_deeply( list_of( $dd + 0, $m + 0, $y + 0, $name ), defined $known{$date} ? [ $known{$date} ] : [], "lore() in list context for $date" );
    }

    is( scalar( () = eval { lore_values($name) } ), 4, 'lore_values has a key and a text for each row' );

    # variant racine_1669
    my $v_racine_1669 = eval { $data->{variants}{'racine_1669'} } || { rows => {} };
    is( scalar keys %{ $v_racine_1669->{rows} }, 2, 'variant racine_1669 has 2 rows' );
    is( text_of( 20, 12, 2026, $name, variant => 'racine_1669' ), 'Tel qui rit Vendredy, Dimãche pleurera.', 'variant racine_1669 on 2026-12-20' );
    is( text_of( 21, 12, 2026, $name, variant => 'racine_1669' ), undef, 'variant racine_1669 on 2026-12-21' );
    is( text_of( 22, 12, 2026, $name, variant => 'racine_1669' ), undef, 'variant racine_1669 on 2026-12-22' );
    is( text_of( 23, 12, 2026, $name, variant => 'racine_1669' ), undef, 'variant racine_1669 on 2026-12-23' );
    is( text_of( 24, 12, 2026, $name, variant => 'racine_1669' ), undef, 'variant racine_1669 on 2026-12-24' );
    is( text_of( 25, 12, 2026, $name, variant => 'racine_1669' ), 'Tel qui rit Vendredy, Dimãche pleurera.', 'variant racine_1669 on 2026-12-25' );
    is( text_of( 26, 12, 2026, $name, variant => 'racine_1669' ), undef, 'variant racine_1669 on 2026-12-26' );

    # variant seventeenth_century
    my $v_seventeenth_century = eval { $data->{variants}{'seventeenth_century'} } || { rows => {} };
    is( scalar keys %{ $v_seventeenth_century->{rows} }, 2, 'variant seventeenth_century has 2 rows' );
    is( text_of( 20, 12, 2026, $name, variant => 'seventeenth_century' ), 'Tel qui rit le vendredy pleure le dimanche', 'variant seventeenth_century on 2026-12-20' );
    is( text_of( 21, 12, 2026, $name, variant => 'seventeenth_century' ), undef, 'variant seventeenth_century on 2026-12-21' );
    is( text_of( 22, 12, 2026, $name, variant => 'seventeenth_century' ), undef, 'variant seventeenth_century on 2026-12-22' );
    is( text_of( 23, 12, 2026, $name, variant => 'seventeenth_century' ), undef, 'variant seventeenth_century on 2026-12-23' );
    is( text_of( 24, 12, 2026, $name, variant => 'seventeenth_century' ), undef, 'variant seventeenth_century on 2026-12-24' );
    is( text_of( 25, 12, 2026, $name, variant => 'seventeenth_century' ), 'Tel qui rit le vendredy pleure le dimanche', 'variant seventeenth_century on 2026-12-25' );
    is( text_of( 26, 12, 2026, $name, variant => 'seventeenth_century' ), undef, 'variant seventeenth_century on 2026-12-26' );

    ok( !eval { lore( 21, 12, 2026, $name, variant => 'no_such_variant' ); 1 }, 'an unknown variant croaks' );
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

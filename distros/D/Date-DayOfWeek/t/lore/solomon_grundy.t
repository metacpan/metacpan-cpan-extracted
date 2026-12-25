use strict;
use warnings;
use utf8;
use Test::More;

# The test for the solomon_grundy tradition, from t/lore/TEMPLATE.t. It checks the
# wording against what the sources print, one date for each weekday.

use Date::DayOfWeek::DataFile qw(find_data_files);
use Date::DayOfWeek::Lore qw( lore lore_data lore_values );
use Date::DayOfWeek::Cycle qw(cycle_position);

my $name = 'solomon_grundy';

# 20 December 2026 is a Sunday, so the week of 20 to 26 December has every weekday.
# KNOWN DATES (YYYY-MM-DD => expected text, or undef)
my %known = (
    '2026-12-20' => 'Buried on Sunday,',
    '2026-12-21' => 'Born on a Monday,',
    '2026-12-22' => 'Christened on Tuesday,',
    '2026-12-23' => 'Married on Wednesday,',
    '2026-12-24' => 'Took ill on Thursday,',
    '2026-12-25' => 'Worse on Friday,',
    '2026-12-26' => 'Died on Saturday.',
);
# END KNOWN DATES

my $shipped = find_data_files('Lore')->{$name};

{

    my $data = eval { lore_data($name) } || { rows => {} };
    ok( $data->{title}, "$name has a title" );
    ok( scalar @{ $data->{sources} || [] } >= 1, "$name has a source" );
    is( scalar keys %{ $data->{rows} }, 7, "$name has 7 rows" );

    for my $date ( sort keys %known ) {
        my ( $y, $m, $dd ) = $date =~ /^(-?\d+)-(\d\d)-(\d\d)$/ or die "bad date $date";
        my $position = cycle_position( 'weekday', $dd + 0, $m + 0, $y + 0 );
        is( row_text( $data->{rows}{$position} ), $known{$date}, "$name on $date ($position)" );
        is( text_of( $dd + 0, $m + 0, $y + 0, $name ), $known{$date}, "lore() gives the same for $date" );
        is_deeply( list_of( $dd + 0, $m + 0, $y + 0, $name ), defined $known{$date} ? [ $known{$date} ] : [], "lore() in list context for $date" );
    }

    is( scalar( () = eval { lore_values($name) } ), 14, 'lore_values has a key and a text for each row' );

    # variant grew_worse
    my $v_grew_worse = eval { $data->{variants}{'grew_worse'} } || { rows => {} };
    is( scalar keys %{ $v_grew_worse->{rows} }, 7, 'variant grew_worse has 7 rows' );
    is( text_of( 20, 12, 2026, $name, variant => 'grew_worse' ), 'Buried on Sunday.', 'variant grew_worse on 2026-12-20' );
    is( text_of( 21, 12, 2026, $name, variant => 'grew_worse' ), 'Born on a Monday,', 'variant grew_worse on 2026-12-21' );
    is( text_of( 22, 12, 2026, $name, variant => 'grew_worse' ), 'Christened on Tuesday,', 'variant grew_worse on 2026-12-22' );
    is( text_of( 23, 12, 2026, $name, variant => 'grew_worse' ), 'Married on Wednesday,', 'variant grew_worse on 2026-12-23' );
    is( text_of( 24, 12, 2026, $name, variant => 'grew_worse' ), 'Took ill on Thursday,', 'variant grew_worse on 2026-12-24' );
    is( text_of( 25, 12, 2026, $name, variant => 'grew_worse' ), 'Grew worse on Friday,', 'variant grew_worse on 2026-12-25' );
    is( text_of( 26, 12, 2026, $name, variant => 'grew_worse' ), 'Died on Saturday,', 'variant grew_worse on 2026-12-26' );

    # variant halliwell_1843
    my $v_halliwell_1843 = eval { $data->{variants}{'halliwell_1843'} } || { rows => {} };
    is( scalar keys %{ $v_halliwell_1843->{rows} }, 7, 'variant halliwell_1843 has 7 rows' );
    is( text_of( 20, 12, 2026, $name, variant => 'halliwell_1843' ), 'Buried on Sunday;', 'variant halliwell_1843 on 2026-12-20' );
    is( text_of( 21, 12, 2026, $name, variant => 'halliwell_1843' ), 'Born on Monday,', 'variant halliwell_1843 on 2026-12-21' );
    is( text_of( 22, 12, 2026, $name, variant => 'halliwell_1843' ), 'Christened on Tuesday,', 'variant halliwell_1843 on 2026-12-22' );
    is( text_of( 23, 12, 2026, $name, variant => 'halliwell_1843' ), 'Married on Wednesday,', 'variant halliwell_1843 on 2026-12-23' );
    is( text_of( 24, 12, 2026, $name, variant => 'halliwell_1843' ), 'Took ill on Thursday,', 'variant halliwell_1843 on 2026-12-24' );
    is( text_of( 25, 12, 2026, $name, variant => 'halliwell_1843' ), 'Worse on Friday,', 'variant halliwell_1843 on 2026-12-25' );
    is( text_of( 26, 12, 2026, $name, variant => 'halliwell_1843' ), 'Died on Saturday,', 'variant halliwell_1843 on 2026-12-26' );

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

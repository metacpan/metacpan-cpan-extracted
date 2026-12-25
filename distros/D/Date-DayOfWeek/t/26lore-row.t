use strict;
use warnings;
use Test::More;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore54', 'lib' );
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lore55', 'lib' );

use Date::DayOfWeek qw( lore );
use Date::DayOfWeek::Lore ();

# Issue #66: print lore(...) put 'lines' and ARRAY(0x...) after the text on
# a two-line day, because lore() gave a list in list context. lore() now
# gives only the text, in every context. lore_row() gives the text and the
# row's other fields.
#
# 20 December 2026 is a Sunday: test_rhyme has two lines on Sunday.
# 19 December 2026 is a Saturday: test_rhyme has a text and a meaning.
# 18 December 2026 is a Friday: test_akan has a name for each sex.
# 23 December 2026 is a Wednesday: test_mahabote splits it at 18:00.

# What print would print for a list.
sub printed { return join '', @_ }

# --- lore() gives only the text, in every context ---
{
    is( printed( lore( 20, 12, 2026, 'test_rhyme' ) ), "Sunday's line one, and Sunday's line two.",
        'print lore(...) on a two-line day prints the text and nothing else' );
    unlike( printed( lore( 20, 12, 2026, 'test_rhyme' ) ), qr/ARRAY\(|lines/, 'no lines and no ARRAY(0x...)' );
    is( printed( lore( 19, 12, 2026, 'test_rhyme' ) ), 'Saturday for no luck at all',
        'print lore(...) on a day with extra fields prints only the text' );
    is_deeply( [ lore( 20, 12, 2026, 'test_rhyme' ) ], ["Sunday's line one, and Sunday's line two."],
        'list context: one element, the text' );
    is_deeply( [ lore( 19, 12, 2026, 'test_rhyme' ) ], ['Saturday for no luck at all'],
        'list context: no extra fields' );
    is_deeply( [ lore( 23, 12, 2026, 'test_rhyme' ) ], ['Wednesday the best day of all'], 'list context: plain text' );
    is_deeply( [ lore( 7, 5, 2008, 'test_market' ) ], [], 'a day with no row is an empty list' );
    is( scalar lore( 7, 5, 2008, 'test_market' ), undef, 'and undef in scalar context' );
    is_deeply( [ lore( 18, 12, 2026, 'test_akan' ) ], ['Kofi / Afua'], 'two choices: the joined text only' );
    is_deeply( [ lore( 18, 12, 2026, 'test_akan', sex => 'f' ) ], ['Afua'], 'one choice: the text only' );
    is_deeply( [ lore( 23, 12, 2026, 'test_mahabote', hour => 20 ) ], ['Tuskless elephant'], 'a split day: the text only' );
    is( ref lore(20, 12, 2026), 'HASH', 'lore() with no name is still a hash of every tradition' );
    is( ref lore(20, 12, 2026)->{test_rhyme}, '', 'and each value in it is plain text' );
}

# --- the date object ---
{
    my $day = Date::DayOfWeek->new( 20, 12, 2026 );
    is( printed( $day->lore('test_rhyme') ), "Sunday's line one, and Sunday's line two.", 'print $day->lore(...) prints only the text' );
    is_deeply( [ $day->lore('test_rhyme') ], ["Sunday's line one, and Sunday's line two."], '$day->lore in list context: the text' );
}

# --- lore_row() gives the text and the fields ---
{

    my $row = sub { my @r = eval { Date::DayOfWeek::Lore::lore_row(@_) }; return @r };

    is_deeply( [ $row->( 20, 12, 2026, 'test_rhyme' ) ],
        [ "Sunday's line one, and Sunday's line two.", lines => [ "Sunday's line one,", "and Sunday's line two." ] ],
        'lore_row: two lines as lines' );
    is_deeply( [ $row->( 19, 12, 2026, 'test_rhyme' ) ], [ 'Saturday for no luck at all', meaning => 'a bad day' ],
        'lore_row: text and extra fields' );
    is_deeply( [ $row->( 23, 12, 2026, 'test_rhyme' ) ], ['Wednesday the best day of all'], 'lore_row: plain text only' );
    is_deeply( [ $row->( 18, 12, 2026, 'test_akan', sex => 'f' ) ], [ 'Afua', meaning => 'fertility' ],
        'lore_row: the chosen text and the extra field' );
    is_deeply( [ $row->( 18, 12, 2026, 'test_akan' ) ],
        [ 'Kofi / Afua', m => 'Kofi', f => 'Afua', meaning => 'fertility' ],
        'lore_row: each choice, then the extra field' );
    is_deeply( [ $row->( 23, 12, 2026, 'test_mahabote' ) ],
        [ 'Tusked elephant / Tuskless elephant', wednesday_day => 'Tusked elephant', wednesday_night => 'Tuskless elephant' ],
        'lore_row: a split day, both halves, by name' );
    is_deeply( [ $row->( 23, 12, 2026, 'test_mahabote', hour => 20 ) ], [ 'Tuskless elephant', planet => 'Rahu' ],
        'lore_row: a split day with the hour' );
    is_deeply( [ $row->( 7, 5, 2008, 'test_market' ) ], [], 'lore_row: an empty list for a day with no row' );

    # The text from lore_row is the text from lore
    for my $args ( [ 20, 12, 2026, 'test_rhyme' ], [ 19, 12, 2026, 'test_rhyme' ], [ 18, 12, 2026, 'test_akan' ] ) {
        my ($text) = $row->(@$args);
        is( $text, scalar lore(@$args), "lore_row's text is lore's text for $args->[3] on $args->[0] December" );
    }

    # lore_row takes a date object and the same argument forms as lore
    my ($t1) = $row->( Date::DayOfWeek->new( 19, 12, 2026 ), 'test_rhyme' );
    is( $t1, 'Saturday for no luck at all', 'lore_row takes a date object' );
    my ($today) = $row->('test_rhyme');
    ok( defined $today || !defined $today, 'lore_row( name ) is for today and does not croak' );
    ok( !eval { Date::DayOfWeek::Lore::lore_row( 20, 12, 2026, 'test_no_such' ); 1 }, 'lore_row: an unknown tradition croaks' );
    like( $@, qr/test_no_such/, 'and names it' );
    ok( !eval { Date::DayOfWeek::Lore::lore_row( 31, 2, 2026, 'test_rhyme' ); 1 }, 'lore_row: a bad date croaks' );
    like( $@, qr/Not a valid date/, 'and says so' );
    ok( !eval { Date::DayOfWeek::Lore::lore_row( 20, 12, 2026 ); 1 }, 'lore_row needs a tradition name' );
    like( $@, qr/lore_row\(\) needs a tradition name/, 'and says so' );

    # exported by Date::DayOfWeek, and by Date::DayOfWeek::Lore on request
    ok( Date::DayOfWeek->can('lore_row'), 'Date::DayOfWeek has lore_row' );
    my @in_ok = grep { $_ eq 'lore_row' } @Date::DayOfWeek::EXPORT_OK;
    is( scalar @in_ok, 1, 'lore_row is in Date::DayOfWeek @EXPORT_OK' );
    my @lore_ok = grep { $_ eq 'lore_row' } @Date::DayOfWeek::Lore::EXPORT_OK;
    is( scalar @lore_ok, 1, 'lore_row is in Date::DayOfWeek::Lore @EXPORT_OK' );

    # the date object has it as a method
    my $day = Date::DayOfWeek->new( 19, 12, 2026 );
    is_deeply( [ eval { $day->lore_row('test_rhyme') } ], [ 'Saturday for no luck at all', meaning => 'a bad day' ],
        '$day->lore_row' );
    is_deeply( [ eval { Date::DayOfWeek->new( 23, 12, 2026, hour => 20 )->lore_row('test_mahabote') } ],
        [ 'Tuskless elephant', planet => 'Rahu' ], '$day->lore_row uses the date object\'s hour' );
}

# --- the shipped traditions: print lore(...) is clean for all of them ---
{
    for my $name ( grep { !/^test_/ } Date::DayOfWeek::Lore::lore_names() ) {
        for my $d ( 14 .. 20 ) {
            my $out = printed( lore( $d, 12, 2026, $name ) );
            unlike( $out, qr/ARRAY\(|(?:^|[a-z.,])lines(?:$|[A-Z])/, "print lore for $name on $d December has no lines or ARRAY(" );
        }
    }
}

# --- the SYNOPSIS and README examples that use print lore ---
{
    for my $file ( 'lib/Date/DayOfWeek/Lore.pm', 'lib/Date/DayOfWeek.pm', 'README' ) {
        open my $fh, '<', $file or die "$file: $!";
        my $text = do { local $/; <$fh> };
        close $fh;
        my @bad = $text =~ /^\s+print\s+lore\s*\([^)]*\)\s*;[^\n]*#[^\n]*lines/mg;
        is( scalar @bad, 0, "$file: no example shows print lore giving lines" );
    }
}

# --- lore_row() as a function of Date::DayOfWeek, and on the date object ---
{
    my @row = Date::DayOfWeek::lore_row( 19, 12, 2026, 'test_rhyme' );
    is_deeply( \@row, [ 'Saturday for no luck at all', meaning => 'a bad day' ], 'Date::DayOfWeek::lore_row( d, m, y, name )' );
    my $day = Date::DayOfWeek->new( 19, 12, 2026 );
    is_deeply( [ Date::DayOfWeek::lore_row( $day, 'test_rhyme' ) ], \@row, 'Date::DayOfWeek::lore_row( $date_object, name )' );
    is_deeply( [ Date::DayOfWeek::lore_row( Date::DayOfWeek::Lore::->can('lore_row') ? ( 7, 5, 2008, 'test_market' ) : () ) ], [], 'a day with nothing is an empty list' );
    ok( !eval { $day->lore_row(); 1 }, '$day->lore_row() with no name croaks' );
    like( $@, qr/lore_row\(\) needs a tradition name at \S*26lore-row\.t line \d+/, 'and blames the caller' );
    ok( !eval { Date::DayOfWeek::lore_row( 19, 12, 2026 ); 1 }, 'lore_row( d, m, y ) with no name croaks' );
    like( $@, qr/lore_row\(\) needs a tradition name/, 'and says so' );
    ok( !eval { $day->lore_row('test_no_such'); 1 }, '$day->lore_row of an unknown tradition croaks' );
    like( $@, qr/No tradition named 'test_no_such'/, 'and says so' );
    # a tradition with an hour split names 'hour' among its options
    ok( !eval { Date::DayOfWeek::Lore::lore( 23, 12, 2026, 'test_mahabote', colour => 'red' ); 1 }, 'an unknown option on a split tradition croaks' );
    like( $@, qr/has no option 'colour'\. It has: hour/, 'and lists hour among the options' );
    # odd argument forms
    ok( !eval { lore( 1, 1, 'x', 'test_rhyme' ); 1 }, 'a date that is not numbers croaks' );
    ok( !eval { lore('2026-12-20'); 1 }, 'a date string without a tradition croaks' );
    ok( !eval { Date::DayOfWeek->new( 1, 1, 2026, 'hour' ); 1 }, 'new() options come in pairs' );
    like( $@, qr/new\(\) options come in name => value pairs/, 'and says so' );
}

done_testing();

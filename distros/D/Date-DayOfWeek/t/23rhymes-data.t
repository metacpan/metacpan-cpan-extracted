use strict;
use warnings;
use Test::More;

use Date::DayOfWeek::Lore ();
use Date::DayOfWeek::Birthday;
use Date::DayOfWeek::Nails;
use Date::DayOfWeek::Sneeze;

# Issue #58: Birthday, Nails and Sneeze move to data files, the first three
# traditions shipped. That is version 2.000.
#
# 1 to 7 January 2001 were Monday to Sunday.

my %rhyme = (
    birthday => [
        [ "The child that is born on the Sabbath day", "is great, and good, and fair, and gay." ],
        "Monday's child is fair of face.",
        "Tuesday's child is full of grace.",
        "Wednesday's child is full of woe.",
        "Thursday's child has far to go.",
        "Friday's child is loving and giving.",
        "Saturday's child works hard for his living.",
    ],
    nails => [
        [ "Cut your nails on a Sunday, you cut them for evil,", "For all the next week you'll be ruled by the devil." ],
        "Cut your nails on a Monday, cut them for news.",
        "Cut your nails on a Tuesday, a new pair of shoes.",
        "Cut your nails on a Wednesday, cut them for health.",
        "Cut your nails on a Thursday, cut them for wealth.",
        "Cut your nails on a Friday, cut them for woe.",
        "Cut your nails on a Saturday, a journey to go.",
    ],
    sneeze => [
        [ "Sneeze on a Sunday, your safety seek:", "The devil will have you the whole of the week." ],
        "If you sneeze on a Monday, you sneeze for danger.",
        "Sneeze on a Tuesday, kiss a stranger.",
        "Sneeze on a Wednesday, sneeze for a letter.",
        "Sneeze on a Thursday something better.",
        "Sneeze on a Friday, sneeze for sorrow.",
        "Sneeze on a Saturday, see your sweetheart tomorrow.",
    ],
);
my %wrapper = ( birthday => \&birthday, nails => \&nails, sneeze => \&sneeze );

{
    Date::DayOfWeek::Lore->import(qw( lore lore_row traditions tradition_info ));

    my %shipped = map { $_ => 1 } grep { !/^test_/ } traditions();
    is_deeply( [ grep { $shipped{$_} } qw( birthday nails sneeze ) ], [qw( birthday nails sneeze )],
        'the three rhymes are among the traditions shipped' );

    for my $name ( sort keys %rhyme ) {
        my $info = tradition_info($name);
        ok( $info->{title}, "$name: a title" );
        is( $info->{cycle}, 'weekday', "$name: the weekday cycle" );
        ok( $info->{full_text}, "$name: the full text" );
        ok( @{ $info->{sources} } >= 1, "$name: a source" );
        is( $info->{verified}, 0, "$name: wording not yet checked against a source" );
        like( $info->{notes} || '', qr/#\d+/, "$name: notes point to the ticket that checks the wording" );

        for my $wday ( 0 .. 6 ) {
            my $date = $wday == 0 ? 7 : $wday;
            my $want = $rhyme{$name}[$wday];
            if ( ref $want ) {
                is( scalar lore( $date, 1, 2001, $name ), "@$want", "$name, weekday $wday: lines joined with a space" );
                is_deeply( [ lore_row( $date, 1, 2001, $name ) ], [ "@$want", lines => $want ], "$name, weekday $wday: lines" );
                is( $wrapper{$name}->( $date, 1, 2001 ), join( "\n", @$want ),
                    "$name(): still joins the two lines with a newline" );
            }
            else {
                is( scalar lore( $date, 1, 2001, $name ), $want, "$name, weekday $wday" );
                is( $wrapper{$name}->( $date, 1, 2001 ), $want, "$name() gives the same" );
            }
        }
    }

    # The wrappers now read the data files
    for my $file (qw( Birthday Nails Sneeze )) {
        open my $fh, '<', "lib/Date/DayOfWeek/$file.pm" or die $!;
        my $code = do { local $/; <$fh> };
        unlike( $code, qr/my \@days = \(/, "$file.pm has no rhyme table of its own" );
        like( $code, qr/lore\(/, "$file.pm calls lore()" );
    }

    # Every module has the same 2.x version, and the tests in t/lore/ run with make test
    my $dist_version;
    for my $file ( 'lib/Date/DayOfWeek.pm', 'lib/Date/Doomsday.pm', glob('lib/Date/DayOfWeek/*.pm') ) {
        open my $fh, '<', $file or die $!;
        my $code = do { local $/; <$fh> };
        my ( $v ) = $code =~ /^(?:our\s+)?\$VERSION\s*=\s*'2\.(\d{3})';/m;
        ok( defined $v, "$file has a 2.xxx version" );
        $dist_version = $v unless defined $dist_version;
        is( $v, $dist_version, "$file has the same version as the others" );
    }
    open my $mf, '<', 'Makefile.PL' or die $!;
    like( do { local $/; <$mf> }, qr{t/lore/\*\.t}, 'Makefile.PL runs t/lore/*.t too' );
    open my $ch, '<', 'Changes' or die $!;
    like( do { local $/; <$ch> }, qr/^2\.000\s+\d{4}-\d\d-\d\d\n/m, 'Changes has a dated 2.000 entry' );
}

done_testing();

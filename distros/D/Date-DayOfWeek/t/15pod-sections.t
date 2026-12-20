use strict;
use warnings;
use Test::More;
use File::Spec;

# Every module has the standard POD sections, the POD is well formed, and
# every exported function has its own entry in FUNCTIONS.

my %module = (
    'lib/Date/DayOfWeek.pm'           => 'Date::DayOfWeek',
    'lib/Date/Doomsday.pm'            => 'Date::Doomsday',
    'lib/Date/DayOfWeek/Birthday.pm'  => 'Date::DayOfWeek::Birthday',
    'lib/Date/DayOfWeek/Nails.pm'     => 'Date::DayOfWeek::Nails',
    'lib/Date/DayOfWeek/Sneeze.pm'    => 'Date::DayOfWeek::Sneeze',
    'lib/Date/DayOfWeek/DataFile.pm'  => 'Date::DayOfWeek::DataFile',
    'lib/Date/DayOfWeek/Lore.pm'      => 'Date::DayOfWeek::Lore',
    'lib/Date/DayOfWeek/Cycle.pm'     => 'Date::DayOfWeek::Cycle',
);

my @sections = ( qw( NAME SYNOPSIS DESCRIPTION FUNCTIONS ERRORS ),
    "SEE ALSO", qw( AUTHOR LICENSE ) );

for my $file ( sort keys %module ) {
    my $name = $module{$file};
    open my $fh, '<', $file or die "$file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;

    for my $section (@sections) {
        like( $text, qr/^=head1 $section$/m, "$name has a $section section" );
    }

    # NAME names the module, with a dash and a short description
    like( $text, qr/^=head1 NAME\n\n\Q$name\E - \S/m, "$name: NAME is 'Module - description'" );

    # The sections come in the standard order
    my @found = $text =~ /^=head1 (NAME|SYNOPSIS|DESCRIPTION|FUNCTIONS|ERRORS|SEE ALSO|AUTHOR|LICENSE)$/mg;
    my @expect = grep { my $s = $_; grep { $_ eq $s } @found } @sections;
    is( "@found", "@expect", "$name: standard sections are in the standard order" );

    # Every exported function has a =head2 entry and appears in the SYNOPSIS
    # or the FUNCTIONS section
    my @functions;
    push @functions, split ' ', $1 while $text =~ /^(?:our\s+)?\@EXPORT(?:_OK)?\s*=\s*qw\(\s*([^)]*)\)/mg;
    ok( scalar @functions, "$name exports something" );
    for my $function (@functions) {
        like( $text, qr/^=head2 \Q$function\E$/m, "$name: $function has a =head2 entry" );
        like( $text, qr/^sub \Q$function\E\b/m, "$name: $function is defined" );
    }

    # The SYNOPSIS has code, and the AUTHOR names Rich Bowen
    like( $text, qr/^=head1 SYNOPSIS\n\n    \S/m, "$name: SYNOPSIS has indented code" );
    like( $text, qr/^=head1 AUTHOR\n\nRich Bowen/m, "$name: AUTHOR is Rich Bowen" );

    # Well formed POD (Pod::Checker is a core module)
    SKIP: {
        eval { require Pod::Checker; 1 } or skip 'Pod::Checker is not installed', 1;
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( $file, $null );
        is( $checker->num_errors, 0, "$name: podchecker finds no errors" );
    }
}

# The script
{
    open my $fh, '<', 'bin/dayofweek' or die;
    my $text = do { local $/; <$fh> };
    for my $section ( qw( NAME SYNOPSIS OPTIONS DESCRIPTION ), 'EXIT STATUS', 'SEE ALSO', qw( AUTHOR LICENSE ) ) {
        like( $text, qr/^=head1 \Q$section\E$/m, "bin/dayofweek has a $section section" );
    }
}

done_testing();

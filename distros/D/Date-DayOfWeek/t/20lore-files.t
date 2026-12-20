use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'data', 'lib' );

use Date::DayOfWeek::DataFile qw(read_data_file);
use Date::DayOfWeek::Lore qw( lore_data validate_lore );
use Date::DayOfWeek::Cycle qw( cycle_info cycle_position );

# Issue #60: generic checks for every tradition file, the authoring guide,
# and the per-tradition test template.

# Checks one tradition: it loads, it validates, it has a source, and every
# row can be reached from some date (within one cycle of the anchor).
sub check_tradition {
    my ( $name, $label ) = @_;
    my $data = eval { lore_data($name) };
    ok( $data, "$label: $name loads and validates" ) or diag $@;
    return unless $data;
    ok( @{ $data->{sources} } >= 1, "$label: $name has a source" );

    my $cycle = cycle_info( $data->{cycle} || 'weekday' );
    my %reached;
    my @start = Date::DayOfWeek::_gregorian_from_rd( $cycle->{anchor}{rd} );
    for my $k ( 0 .. $cycle->{length} - 1 ) {
        my @d = Date::DayOfWeek::_gregorian_from_rd( $cycle->{anchor}{rd} + $k );
        $reached{ scalar cycle_position( $cycle->{name}, @d ) } = 1;
    }
    # A split position's two halves are reached when the position is
    for my $split ( values %{ $data->{splits} || {} } ) {
        $reached{ $split->{$_} } = 1 for qw( before after );
    }
    my @unreached = grep { !$reached{$_} } sort keys %{ $data->{rows} };
    is_deeply( \@unreached, [], "$label: every row of $name is reachable from a date" );
}

# --- Every tradition shipped in lib/ ---
my $shipped = File::Spec->catdir( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore' );
my @shipped = -d $shipped
    ? sort map { /([a-z0-9_]+)\.json$/ ? $1 : () } glob( File::Spec->catfile( $shipped, '*.json' ) )
    : ();
check_tradition( $_, 'shipped' ) for @shipped;
pass( 'no traditions are shipped yet' ) unless @shipped;

# --- The same checks on the valid test files, so the checks themselves are tested ---
check_tradition( $_, 'test data' ) for qw( test_wedding test_shapes test_market );

# --- The list of traditions in the POD matches the shipped files ---
my $lore_pm = File::Spec->catfile( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore.pm' );
my $lore_pod = do { local ( @ARGV, $/ ) = $lore_pm; <> };
{
    my ($list) = $lore_pod =~ /^=head2 Traditions in this distribution\n(.*?)^=head/ms;
    ok( defined $list, 'Lore POD has a "Traditions in this distribution" list' );
    my @listed = sort( ( $list || '' ) =~ /^=item (?:C<)?([a-z0-9_]+)>?/mg );
    if (@shipped) {
        is_deeply( \@listed, \@shipped, 'the POD lists exactly the shipped traditions' );
    }
    else {
        like( $list || '', qr/None yet/, 'the POD says no traditions ship yet' );
    }
}

# --- The authoring guide ---
my $guide = File::Spec->catfile( $FindBin::Bin, '..', 'lib', 'Date', 'DayOfWeek', 'Lore', 'Authoring.pod' );
{
    ok( -f $guide, 'Date::DayOfWeek::Lore::Authoring exists' );
    my $text = -f $guide ? do { local ( @ARGV, $/ ) = $guide; <> } : '';
    for my $section ( 'NAME', 'DESCRIPTION', 'THE FILE', 'ROWS', 'CYCLES', 'SOURCES',
        'VERIFIED AND UNVERIFIED', 'TEXT, SCRIPTS AND TRANSLATIONS', 'TESTS',
        'HOW A TRADITION IS ADDED', 'VERSION NUMBERS', 'SEE ALSO', 'AUTHOR', 'LICENSE' ) {
        like( $text, qr/^=head1 \Q$section\E$/m, "guide has a $section section" );
    }
    like( $text, qr/^=head1 NAME\n\nDate::DayOfWeek::Lore::Authoring - \S/m, 'guide NAME line' );
    like( $text, qr/tests first/i, 'guide says the tests come first' );
    like( $text, qr/2\.000/, 'guide gives the 2.x version rule' );
    like( $text, qr/Copyright 2001-2026 Rich Bowen\./, 'guide has the copyright line' );
  SKIP: {
        skip 'no guide yet', 1 unless -f $guide;
        skip 'Pod::Checker is not installed', 1 unless eval { require Pod::Checker; 1 };
        my $checker = Pod::Checker->new( -warnings => 2 );
        open my $null, '>', File::Spec->devnull or die;
        $checker->parse_from_file( $guide, $null );
        is( $checker->num_errors, 0, 'podchecker: guide has no errors' );
    }
}

# --- The per-tradition test template ---
my $template = File::Spec->catfile( $FindBin::Bin, 'lore', 'TEMPLATE.t' );
{
    ok( -f $template, 't/lore/TEMPLATE.t exists' );
    my $text = -f $template ? do { local ( @ARGV, $/ ) = $template; <> } : '';
    like( $text, qr/^use strict;/m,  'template uses strict' );
    like( $text, qr/^use warnings;/m, 'template uses warnings' );
    like( $text, qr/^done_testing\(\);/m, 'template ends with done_testing' );
    like( $text, qr/CHANGE_ME/, 'template has a CHANGE_ME placeholder' );

    # Filled in for test_wedding, the template passes.
    my $dir = tempdir( CLEANUP => 1 );
    my $copy = File::Spec->catfile( $dir, 'test_wedding.t' );
    ( my $filled = $text ) =~ s/CHANGE_ME/test_wedding/g;
    $filled =~ s/^# KNOWN DATES.*?^# END KNOWN DATES\n/my %known = ( '2025-12-17' => 'Wednesday the best day of all', '2025-12-19' => 'Friday for losses', '2025-12-21' => undef );\n/ms;
    open my $fh, '>', $copy or die "$copy: $!";
    print {$fh} $filled;
    close $fh;
    my $inc = join ' ', map {"-I$_"} File::Spec->catdir( $FindBin::Bin, '..', 'lib' ),
        File::Spec->catdir( $FindBin::Bin, 'data', 'lib' );
    my $out = -f $template ? `"$^X" $inc "$copy" 2>&1` : '';
    my $status = -f $template ? $? >> 8 : 1;
    is( $status, 0, 'the template, filled in for test_wedding, passes' ) or diag $out;
    like( $out, qr/^ok \d+/m, 'and runs at least one test' );

    # Unfilled, it skips instead of failing.
    my $raw = -f $template ? `"$^X" $inc "$template" 2>&1` : '';
    like( $raw, qr/^1\.\.0 # SKIP/m, 'the unfilled template skips' );
}

done_testing();

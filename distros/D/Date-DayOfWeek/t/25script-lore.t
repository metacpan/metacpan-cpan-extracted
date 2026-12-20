use strict;
use warnings;
use Test::More;
use File::Temp qw( tempfile );

# Issue #59: bin/dayofweek --lore, --list, --info, --cycle, and the
# options --sex, --hour, --variant and --option. The script runs with the
# test-only traditions in t/data/lore54 and t/data/lore55 on @INC.
#
# 18 Dec 2026 Friday (wage on the test cycle), 23 Dec 2026 Wednesday (wage).

my $script = 'bin/dayofweek';

sub run {
    my @args = @_;
    my ( $efh, $efile ) = tempfile( UNLINK => 1 );
    close $efh;
    my $pid = open my $ph, '-|';
    die "fork: $!" unless defined $pid;
    if ( !$pid ) {
        open STDERR, '>', $efile or die $!;
        exec $^X, '-Ilib', '-It/data/lore54/lib', '-It/data/lore55/lib', $script, @args or die "exec: $!";
    }
    my $out = do { local $/; <$ph> };
    close $ph;
    my $status = $? >> 8;
    open my $in, '<', $efile or die $!;
    my $err = do { local $/; <$in> };
    return ( $out, $err, $status );
}

sub check {
    my ( $args, $out, $err, $status, $name ) = @_;
    my @got = run(@$args);
    ref $out ? like( $got[0], $out, "$name: standard output" ) : is( $got[0], $out, "$name: standard output" );
    ref $err ? like( $got[1], $err, "$name: standard error" )  : is( $got[1], $err, "$name: standard error" );
    is( $got[2], $status, "$name: exit status" );
}

{

    # The plain weekday still works
    check( ['2026-12-18'], "Friday\n", '', 0, 'a date, as before' );

    # --lore NAME
    check( [ '--lore', 'test_rhyme', '2026-12-18' ],     "Friday for losses\n", '', 0, '--lore NAME ISO-DATE' );
    check( [ '--lore', 'test_rhyme', 18, 12, 2026 ],     "Friday for losses\n", '', 0, '--lore NAME D M Y' );
    check( [ '-l', 'test_rhyme', '2026-12-18' ],         "Friday for losses\n", '', 0, '-l' );
    check( [ '--lore', 'test_rhyme', '2026-12-20' ], "Sunday's line one, and Sunday's line two.\n", '', 0, 'two lines' );
    check( [ '--lore', 'test_thirteenth', '2026-12-18' ], '', '', 0, 'a day it says nothing about: no output' );
    my ( $today ) = run( '--lore', 'test_rhyme' );
    like( $today, qr/\S/, '--lore NAME with no date is today' );

    # Options
    check( [ '--lore', 'test_akan', '--sex', 'f', '2026-12-18' ], "Afua\n",       '', 0, '--sex f' );
    check( [ '--lore', 'test_akan', '2026-12-18' ],               "Kofi / Afua\n", '', 0, 'no --sex: both' );
    check( [ '--lore', 'test_mahabote', '--hour', 20, '2026-12-23' ], "Tuskless elephant\n", '', 0, '--hour' );
    check( [ '--lore', 'test_variants', '--variant', 'baltimore', '2026-12-21' ],
        "Married on Monday, married for wealth\n", '', 0, '--variant' );
    check( [ '--lore', 'test_twins', '--option', 'twin=elder', '--sex', 'f', '2026-12-18' ],
        "Elder girl\n", '', 0, '--option NAME=VALUE' );

    # --lore all
    my ( $all, $all_err, $all_status ) = run( '--lore', 'all', '2026-12-18' );
    is( $all_status, 0, '--lore all: exit 0' );
    is( $all_err, '', '--lore all: no errors' );
    like( $all, qr/^test_rhyme: Friday for losses$/m, '--lore all: name: text' );
    like( $all, qr/^test_akan: Kofi \/ Afua$/m, '--lore all: every tradition' );
    unlike( $all, qr/^test_thirteenth:/m, '--lore all: only those with something to say' );
    my @names = $all =~ /^(\w+):/mg;
    is_deeply( \@names, [ sort @names ], '--lore all: sorted by name' );

    # --cycle
    check( [ '--cycle', 'test_five', '2026-12-18' ], "wage\n",   '', 0, '--cycle NAME DATE' );
    check( [ '--cycle', 'weekday', '2026-12-18' ],   "friday\n", '', 0, '--cycle weekday' );

    # --list
    my ( $list, undef, $list_status ) = run('--list');
    is( $list_status, 0, '--list: exit 0' );
    like( $list, qr/^test_rhyme\s+Wedding days, with a Sabbath line \(test\) \(England\)$/m, '--list: name, title, region' );
    like( $list, qr/^test_market\s+A tradition on the five-day test cycle \(Java\)$/m, '--list: another' );
    my ( $wk ) = run( '--list', '--cycle', 'test_five' );
    like( $wk, qr/^test_market\s/m, '--list --cycle: the match' );
    unlike( $wk, qr/^test_rhyme\s/m, '--list --cycle: not the others' );

    # --info
    my ( $info, undef, $info_status ) = run( '--info', 'test_akan' );
    is( $info_status, 0, '--info: exit 0' );
    like( $info, qr/^Title:\s+Day names, male and female \(test\)$/m, '--info: title' );
    like( $info, qr/^Region:\s+Ghana$/m,                    '--info: region' );
    like( $info, qr/^Cycle:\s+weekday$/m,                   '--info: cycle' );
    like( $info, qr/^Options:\s+sex \(m, f\)$/m,            '--info: options' );
    like( $info, qr/^Sources:\n  Test data only\.$/m,       '--info: sources' );
    my ($mi) = run( '--info', 'test_mahabote' );
    like( $mi, qr/^Splits:\s+wednesday at 18: wednesday_day, wednesday_night$/m, '--info: splits' );
    my ($vi) = run( '--info', 'test_variants' );
    like( $vi, qr/^Variants:\s+baltimore$/m, '--info: variants' );
    my ($ri) = run( '--info', 'test_rhyme' );
    like( $ri, qr/\n\nMonday for wealth,\nTuesday for health,/, '--info: the full text at the end' );
    like( $ri, qr{^  https://en\.wikipedia\.org/wiki/Monday%27s_Child \(grade B\)$}m, '--info: a url source and its grade' );

    # Errors: exit 1 with a message
    check( [ '--lore', 'test_rhym', '2026-12-18' ], '',
        qr/^dayofweek: No tradition named 'test_rhym'\. Did you mean 'test_rhyme'\?\n\z/, 1, 'unknown tradition' );
    check( [ '--info', 'test_rhym' ], '', qr/^dayofweek: No tradition named 'test_rhym'/, 1, '--info: unknown tradition' );
    check( [ '--cycle', 'nope', '2026-12-18' ], '', qr/^dayofweek: No cycle named 'nope'/, 1, 'unknown cycle' );
    check( [ '--lore', 'test_akan', '--sex', 'x', '2026-12-18' ], '',
        qr/^dayofweek: Option 'sex' of 'test_akan' must be one of m, f, not 'x'\n\z/, 1, 'a bad option value' );
    check( [ '--lore', 'test_rhyme', '--sex', 'f', '2026-12-18' ], '',
        qr/^dayofweek: Tradition 'test_rhyme' has no option 'sex'/, 1, 'an option the tradition lacks' );
    check( [ '--lore', 'test_rhyme', 30, 2, 2001 ], '', qr/^dayofweek: not a valid date/, 1, 'not a real date' );

    # Usage errors: exit 2
    check( [ '--lore', 'test_rhyme', '--list' ], '', qr/\S/, 2, '--lore and --list together' );
    check( [ '--info', 'test_rhyme', '--lore', 'test_rhyme' ], '', qr/\S/, 2, '--info and --lore together' );
    check( [ '--list', '2026-12-18' ], '', qr/\S/, 2, '--list with a date' );
    check( [ '--sex', 'f', '2026-12-18' ], '', qr/\S/, 2, '--sex without --lore' );
    check( [ '--lore', 'test_twins', '--option', 'twin', '2026-12-18' ], '', qr/NAME=VALUE/, 2, '--option without =' );
    check( [ '--number', '--lore', 'test_rhyme', '2026-12-18' ], '', qr/\S/, 2, '--number with --lore' );

    # The POD documents every new option
    open my $fh, '<', $script or die $!;
    my $pod = do { local $/; <$fh> };
    for my $opt (qw( lore list info cycle sex hour variant option )) {
        like( $pod, qr/^=item B<--\Q$opt\E>/m, "the POD documents --$opt" );
    }
}

done_testing();

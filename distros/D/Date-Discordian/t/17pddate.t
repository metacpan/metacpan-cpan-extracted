use strict;
use warnings;
use Test::More;
use File::Spec;

# Runs bin/pddate with this perl and the module under test.
my $script = File::Spec->catfile( 'bin', 'pddate' );
ok( -f $script, 'bin/pddate exists' );

sub run {
    my @args = @_;
    my $pid = open( my $fh, '-|' ) // die "fork: $!";
    if ( !$pid ) {
        open( STDERR, '>&', \*STDOUT ) or die;
        exec( $^X, '-Ilib', $script, @args ) or die "exec: $!";
    }
    my $out = do { local $/; <$fh> };
    close $fh;
    my $status = $? >> 8;
    $out =~ s/\n\z//;
    return ( $out, $status );
}

sub out_is {
    my ( $args, $want, $name ) = @_;
    my ( $out, $status ) = run(@$args);
    is( $out,    $want, $name );
    is( $status, 0,     "$name: exit 0" );
}

# --- A given date ---
out_is( [qw(5 1 2001)],  'Setting Orange, Chaos 5, 3167 YOLD',      'a holyday' );
out_is( [qw(29 2 2000)], "St. Tib's Day, 3166 YOLD",                 "St. Tib's Day" );
out_is( [qw(26 9 1995)], 'Prickle Prickle, Bureaucracy 50, 3161 YOLD', 'the ddate man page example' );
out_is( [qw(20 10 2001)], 'Pungenday, Aftermath 1, 3167 YOLD',      'Aftermath 1' );
out_is( [qw(05 01 2001)], 'Setting Orange, Chaos 5, 3167 YOLD',     'leading zeros' );

# --- Formats ---
out_is( [ '+%A', qw(5 1 2001) ], 'Setting Orange', 'a format' );
out_is( [ "+It's %{%A, the %e of %B%}, %Y. %N%nCelebrate %H", qw(26 9 1995) ],
    "It's Prickle Prickle, the 50th of Bureaucracy, 3161. \nCelebrate Bureflux",
    'the ddate man page format, on a holyday' );
out_is( [ "+Today's %{%A, the %e of %B%}, %Y. %N%nCelebrate %H", qw(29 2 1996) ],
    "Today's St. Tib's Day, 3162. ", "the ddate man page format, on St. Tib's Day" );

# --- Today ---
{
    require Date::Discordian;
    my ( $out, $status ) = run();
    like( $out, qr/^Today is .+ in the YOLD \d+/, 'no arguments prints today' );
    is( $status, 0, 'today: exit 0' );

    my ( $fmt ) = run('+%Y');
    my $want = Date::Discordian->new( local => 1 )->yold;
    is( $fmt, $want, 'a format with no date uses today' );
}

# --- Help and version ---
{
    my ( $out, $status ) = run('--version');
    like( $out, qr/^pddate \(Date::Discordian [\d.]+\)$/, '--version' );
    is( $status, 0, '--version: exit 0' );
    ( $out, $status ) = run('--help');
    like( $out, qr/^usage: pddate/, '--help' );
    is( $status, 0, '--help: exit 0' );
}

# --- Errors ---
for my $case (
    [ [qw(32 1 2001)],        qr/Invalid date/,  'day 32' ],
    [ [qw(29 2 2001)],        qr/Invalid date/,  'Feb 29 in a normal year' ],
    [ [qw(1 13 2001)],        qr/Invalid date/,  'month 13' ],
    [ ['1'],                  qr/^usage:/,       'one argument' ],
    [ [qw(a b c)],            qr/^usage:/,       'words for a date' ],
    [ [ '+%q', qw(5 1 2001) ], qr/Unknown format code %q/, 'bad format code' ],
  )
{
    my ( $args, $want, $name ) = @$case;
    my ( $out, $status ) = run(@$args);
    like( $out, $want, "refused: $name" );
    is( $status, 1, "refused: $name: exit 1" );
}

# --- Agreement with ddate(1), when it is installed ---
my ($ddate) = grep { -x $_ } map { "$_/ddate" } split /:/, $ENV{PATH} || '';

SKIP: {
    skip 'ddate is not installed', 1 unless $ddate;
    my @bad;
    for my $md ( [ 1, 1 ], [ 5, 1 ], [ 28, 2 ], [ 29, 2 ], [ 1, 3 ], [ 14, 3 ],
        [ 15, 3 ], [ 12, 8 ], [ 19, 10 ], [ 20, 10 ], [ 8, 12 ], [ 31, 12 ] )
    {
        for my $year ( 1900, 2000, 2001, 2024 ) {
            my ( $d, $m ) = @$md;
            next if $d == 29 && $m == 2 && ( $year == 1900 || $year == 2001 );
            open( my $fh, '-|', $ddate, $d, $m, $year ) or die "ddate: $!";
            my $theirs = do { local $/; <$fh> };
            close $fh;
            $theirs =~ s/\n\z//;
            $theirs =~ s/Prickle-Prickle/Prickle Prickle/;
            $theirs =~ s/The Aftermath/Aftermath/;
            my ($mine) = run( $d, $m, $year );
            push @bad, "$d/$m/$year: mine '$mine', ddate '$theirs'" if $mine ne $theirs;
        }
    }
    is_deeply( \@bad, [], 'pddate agrees with ddate(1) on edge dates' );
}

done_testing();

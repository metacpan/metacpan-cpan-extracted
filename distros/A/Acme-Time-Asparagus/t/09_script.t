use strict;
use warnings;
use Test::More;
use File::Spec;

# Run bin/veggietime in a child perl and look at what it prints.
my $script = File::Spec->catfile( 'bin', 'veggietime' );

sub run {
    my @args = @_;
    my $out  = File::Spec->catfile( File::Spec->tmpdir, "veggie-$$.out" );
    my $err  = File::Spec->catfile( File::Spec->tmpdir, "veggie-$$.err" );
    my $pid  = fork();
    die "fork: $!" unless defined $pid;
    if ( !$pid ) {
        open STDOUT, '>', $out or die $!;
        open STDERR, '>', $err or die $!;
        exec $^X, '-Ilib', $script, @args;
        die "exec: $!";
    }
    waitpid $pid, 0;
    my $status = $? >> 8;
    my %r = ( status => $status );
    for ( [ stdout => $out ], [ stderr => $err ] ) {
        open( my $fh, '<', $_->[1] ) or die $!;
        local $/;
        $r{ $_->[0] } = <$fh>;
        close $fh;
        unlink $_->[1];
    }
    return \%r;
}

my $r = run( '7:45', '14:29' );
is( $r->{stdout}, "Corn before Onion\nPumpkin past Eggplant\n", 'two times' );
is( $r->{status}, 0, 'status 0' );

$r = run();
like( $r->{stdout}, qr/^[A-Z][A-Za-z ]+\n$/, 'no argument prints the time now' );

$r = run( '-c', 'donut', '8:13' );
is( $r->{stdout}, "Cinnamon Roll past Blueberry Muffin\n", '--clock donut' );

$r = run( '--clock', 'dimsum', '12:00' );
is( $r->{stdout}, "Pork Bun\n", '--clock dimsum' );

$r = run( '-c', 'aubergine', '7:45' );
is( $r->{stdout}, "Sweetcorn before Onion\n", '--clock aubergine' );

$r = run( '-r', 'Carrot past Onion' );
is( $r->{stdout}, "8:15\n", '--reverse' );

$r = run( '5:07', 'abc', '5:07' );
is( $r->{stdout}, "Tomato past Green Onion\nTomato past Green Onion\n", 'good times still print' );
like( $r->{stderr}, qr/^veggietime: Cannot understand time 'abc'/, 'bad time reported' );
is( $r->{status}, 1, 'status 1 after a bad time' );

$r = run( '-c', 'turnip', '1:00' );
is( $r->{status}, 2, 'unknown clock exits 2' );
like( $r->{stderr}, qr/Unknown clock 'turnip'/, 'and says so' );

$r = run( '-r', 'Carrot', 'past', 'Onion' );
is( $r->{stdout}, "8:15\n", '--reverse with the phrase unquoted' );
is( $r->{status}, 0, '--reverse unquoted: exit 0' );

$r = run( '-r', 'Carrot past Onion', 'Cabbage' );
is( $r->{stdout}, "8:15\n12:00\n", '--reverse with two quoted phrases' );

$r = run( '-r', 'Carrot', 'Cabbage' );
like( $r->{stderr}, qr/veggietime:/, '--reverse unquoted words that are not one phrase is an error' );

{

    $r = run( '-c', 'sushi', '5:38' );
    is( $r->{stdout}, "Tekka before Tamago\n", '--clock sushi, a clock with no module' );

    $r = run( '-c', 'sushi', '-r', 'Tekka before Tamago' );
    is( $r->{stdout}, "5:40\n", '--clock sushi --reverse' );

    $r = run( '-c', 'SUSHI', '12:00' );
    is( $r->{stdout}, "California Roll\n", 'clock names ignore case' );

    $r = run('-l');
    is( $r->{stdout}, join( '', map {"$_\n"}
            "asparagus  The Vegetable Clock",
            "aubergine  The Vegetable Clock, in British English",
            "dimsum     The Dim Sum Clock",
            "donut      The Donut Clock",
            "sushi      The Original Sushi Clock" ),
        '--list names each clock and its title' );
    is( $r->{status}, 0, '--list: exit 0' );

    $r = run( '-c', 'turnip', '1:00' );
    like( $r->{stderr}, qr/Choose one of: asparagus, aubergine, dimsum, donut, sushi/,
        'an unknown clock lists the clocks from the data files' );
}

$r = run('-h');
like( $r->{stdout} . $r->{stderr}, qr/veggietime/, '--help prints usage' );

done_testing();

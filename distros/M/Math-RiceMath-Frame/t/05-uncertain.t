package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/../lib";
use Math::RiceMath::Frame ();

# Given tests/data/uncertain_reference.tsv, when the uncertain calls run, then the gradient agrees
# with it, also for an input with std_dev 0; the plain call keeps its result.
my $tsv = File::Spec->catfile( $Bin, qw(.. .. tests data uncertain_reference.tsv) );
skip_all('the reference table is outside this distribution') if !-f $tsv;
open my $fh, '<', $tsv or croak "cannot open $tsv: $!";
my ( %rows, @order );
while ( my $line = <$fh> ) {
    chomp $line;
    next if $line =~ /\A\#/msx || $line eq q{};
    my ( $name, $inputs, $o, $i, $want ) = split /\t/msx, $line;
    push @order,                       "$name\t$inputs" if !$rows{"$name\t$inputs"};
    push @{ $rows{"$name\t$inputs"} }, [ $o, $i, $want ];
}
close $fh;

for my $key (@order) {
    my ( $name, $inputs ) = split /\t/msx, $key;
    my @x = split /,/msx, $inputs;
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Call by name.
    my $f     = \&{"Math::RiceMath::Frame::$name"};
    my $plain = $f->(@x);
    for my $std ( 0, 1e-6 ) {
        my $r = $f->( map { { value => $_ + 0, std_dev => abs($_) * $std } } @x );
        is( $r->{value}, $plain, "$name value has the plain bits (std_dev factor $std)" );
        for my $row ( @{ $rows{$key} } ) {
            my ( $o, $i, $want ) = @{$row};
            my $got = $r->{gradient}[$o][$i];
            my $ok  = $want == 0 ? abs($got) <= 1e-12 : abs( ( $got - $want ) / $want ) <= 1e-9;
            ok( $ok, "$name out $o in $i" ) or diag("$got vs $want");
        }
        my %var;
        for my $row ( @{ $rows{$key} } ) {
            my ( $o, $i, $want ) = @{$row};
            $var{$o} += ( $want * abs( $x[$i] ) * $std )**2;
        }
        for my $o ( keys %var ) {
            my $want = sqrt $var{$o};
            my $got  = $r->{std_dev}[$o];
            my $ok   = $want == 0 ? $got == 0 : abs( ( $got - $want ) / $want ) <= 1e-9;
            ok( $ok, "$name out $o std_dev (factor $std)" ) or diag("$got vs $want");
        }
    }
}

my $exact = Math::RiceMath::Frame::fef_uniform( { value => -10, std_dev => 0 }, 4 );
is( $exact->{std_dev}, [ (0) x 6 ], 'all inputs exact gives std_dev 0' );

my $e = dies { Math::RiceMath::Frame::fef_uniform( { value => -10, std_dev => -1 }, 4 ) };
like( "$e", qr/std_dev/msx, 'a negative std_dev gives an error that names std_dev' );

my $unc = bless { value => 1, std_dev => 0.1 }, 'Uncertain';
$e = dies { Math::RiceMath::Frame::fef_uniform( $unc, 4 ) };
like(
    $e,
    qr/Uncertain object would lose its correlations/ms,
    'an Uncertain object gives a clear error'
);

my @warn;
{
    local $SIG{__WARN__} = sub { push @warn, @_ };
    my $r = Math::RiceMath::Frame::fef_point( 10, { value => 4.9, std_dev => 0.1 }, 5 );
    is( scalar @{ $r->{warnings} }, 1, 'near the end of the range: a near_limit warning' );
    like( $r->{warnings}[0], qr/\Anear_limit:[ ]input[ ]a/msx, 'the warning names the input' );
}
like( $warn[0], qr/near_limit/msx, 'carp is called' );

done_testing;

1;

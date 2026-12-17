package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Replay;

my $checkout = -e File::Spec->catfile( $FindBin::Bin, ( File::Spec->updir ) x 2, '.git' );
plan skip_all => 'repository checkout required without native replay results'
    if !$checkout && !$ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS};

# Given no results variable, when the replay starts, then it fails and names the variable.
my $path = Replay::results_path();
{
    local $ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS} = undef;
    like(
        dies { Replay::results_path() },
        qr/RICEMATH_MATERIALS_OPTICAL_RESULTS/smx,
        'unset results variable fails explicitly'
    );
}

# Given native rows, when each public sub runs, then status, bits and detail field agree.
my ( $rows, $end ) = Replay::read_rows($path);
my ( %seen, %cases, %precision );
my $differences = 0;
for my $row ( @{$rows} ) {
    my ( undef, $type, $function, $id ) = @{$row};
    die "duplicate case $id\n" if $cases{$id}++;
    $seen{$function}++;
    $precision{$type}++;
    my $difference = Replay::compare($row);
    next              if !defined $difference;
    note($difference) if $differences < 10;
    $differences++;
}
note(     'Perl replay: '
        . scalar( @{$rows} )
        . " rows, $differences differences; "
        . join( ', ', map {"$_: $precision{$_}"} sort keys %precision ) );
is( $differences, 0, 'all rows preserve status, result bits and detail field' );

# Given the file, when counted, then R count equals END and every function has a line.
ok( @{$rows} > 0, 'results contain rows' );
is( scalar @{$rows},                   $end,                     'R count equals END' );
is( [ sort { $a <=> $b } keys %seen ], [ 0 .. $#Replay::NAMES ], 'every function has a line' );
is( [ sort @Math::RiceMath::MaterialsOptical::EXPORT_OK ],
    [ sort map { ( $_, $_ . '_f32' ) } @Replay::NAMES ],
    'table covers every public sub'
);
done_testing;
1;

package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay ();

# Replays every trace line of the Rust core that has a public Perl sub.
BEGIN {
    my $up = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
    plan( skip_all => 'repository checkout or RICEMATH_INTERP_RESULTS required' )
        if !$ENV{RICEMATH_INTERP_RESULTS} && !-e File::Spec->catfile( $up, '.git' );
}
my $path = $ENV{RICEMATH_INTERP_RESULTS}
    or die "RICEMATH_INTERP_RESULTS is not set: run through tools/gate.sh\n";
my ( $lines, $end ) = Replay::read_results($path);
ok( defined $end, 'file has an END line' );
is( scalar @{$lines}, $end, 'call line count equals END' );

my %known = map { $_ => 1 } Replay::functions();
my ( %per_function, %per_precision, @diffs, $replayed );

sub key_of {
    my ( $precision, $values ) = @_;
    return join q{,},
        map { $precision eq 'f32' ? Replay::float_bits($_) : Replay::double_to_bits($_) }
        @{$values};
}

for my $row ( @{$lines} ) {
    $per_function{ $row->{name} }++;
    next if !$known{ $row->{name} } || $row->{status} == 100;
    my ( $status, $got, $field ) = Replay::run_line($row);
    my $want = Replay::decode( $row->{result} );
    my @cmp  = (
        [ $status,                                          $row->{status} ],
        [ key_of( $row->{precision}, $status ? [] : $got ), key_of( $row->{precision}, $want ) ],
    );
    push @cmp, [ $field, $row->{field} ] if $status;
    my $same = !grep { $_->[0] ne $_->[1] } @cmp;
    $replayed++;
    $per_precision{ $row->{precision} }++;
    push @diffs, "$row->{file} $row->{case} $row->{name}: status $status/$row->{status}" if !$same;
}
is( scalar @diffs, 0, 'same status, bits and detail field as the Rust core' );
note($_) for @diffs[ 0 .. ( $#diffs < 9 ? $#diffs : 9 ) ];
note(     "replayed $replayed lines; f32 "
        . ( $per_precision{f32} // 0 ) . ' f64 '
        . ( $per_precision{f64} // 0 ) );
note( 'differences: ' . scalar @diffs );
note( 'unmapped trace functions: ' . join q{, }, sort grep { !$known{$_} } keys %per_function );
my $mappable = grep { $known{ $_->{name} } && $_->{status} != 100 } @{$lines};
is( $replayed, $mappable, 'every call line with a public sub replayed through it' );
ok( $per_function{$_}, "function $_ has a line" ) for sort keys %known;
done_testing;
1;

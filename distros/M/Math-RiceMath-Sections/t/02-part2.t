package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use Cwd     qw(abs_path);
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Sections ();
my @EXPORT_OK = @Math::RiceMath::Sections::EXPORT_OK;
my $S         = 'Math::RiceMath::Sections';

# Replay two cases per function from the Rust fixture_results example run by the gate.
# Transform cases use exact integer results; no expected fixture bits are hand-written.
my $results = $ENV{RICEMATH_SECTIONS_RESULTS};
skip_all('RICEMATH_SECTIONS_RESULTS is not set') if !$results || !-f $results;
sub bits_to_num { my ($bits) = @_; return unpack 'd>',  pack 'H16', $bits }
sub num_to_bits { my ($num)  = @_; return unpack 'H16', pack 'd>',  $num }

sub pairs {
    my @flat = @_;
    my @out;
    push @out, [ splice @flat, 0, 2 ] while @flat;
    return \@out;
}
my %ARGS = (
    torsion_thin_wall_closed      => sub { return ( $_[0], pairs( @_[ 1 .. $#_ ] ) ) },
    torsion_thin_wall_open_approx => sub { return pairs(@_) },
    polygon_plastic               => sub { return pairs(@_) },
    polygon                       => sub { return pairs(@_) },
);
my %SHAPE = ( polygon_plastic => 'plastic', polygon => 'section' );

open my $in, '<', $results;
my ( %seen, @case );
while ( my $line = <$in> ) {
    chomp $line;
    my ( $tag, $kind, $item, $name, $args, $status, $out ) = split /\t/xms, $line;
    next if ( $tag // q{} ) ne 'R'                      || $status != 0;
    next if $item !~ / \A (?: torsion_ | polygon ) /xms || ( $seen{"$kind $item"}++ ) >= 2;
    push @case, [ $kind, $item, $name, $args, $out ];
}
close $in;

for my $case (@case) {
    my ( $kind, $item, $name, $args, $out ) = @{$case};
    my $sub    = $S->can( $item . ( $kind eq 'f32' ? '_f32' : q{} ) );
    my @in     = map { bits_to_num($_) } split /,/xms, $args;
    my $got    = $sub->( $ARGS{$item} ? $ARGS{$item}->(@in) : @in );
    my @fields = ref $got ? @{ ( Math::RiceMath::Sections::FFI::layout( $SHAPE{$item} ) )[1] } : ();
    my @have   = ref $got ? map { num_to_bits( $got->{$_} ) } @fields : num_to_bits($got);
    is( \@have, [ split /,/xms, $out ], "$kind $item $name gives the bits of the Rust core" );
}
is( scalar @case, 36, 'two Rust cases per fixture function and float width' );

# transform: exact values, both widths. These functions check no input, so no error case.
my %M    = ( a => { ixx => 1, iyy => 2, ixy => 0 }, b => { ixx => 3, iyy => 1, ixy => 0 } );
my $c    = { ixx => 5, iyy => 3, ixy => 1 };
my @CASE = (
    [ shift  => [ $M{a}, 3, 1, 2 ],                            { ixx => 13, iyy => 5, ixy => 6 } ],
    [ shift  => [ { ixx => 2, iyy => 2, ixy => 1 }, 2, 0, 1 ], { ixx => 4, iyy => 2, ixy => 1 } ],
    [ rotate => [ $M{b}, 0 ],                                  $M{b} ],
    [ rotate => [ $c, 0 ],                                     $c ],
    [ principal => [ $M{b} ],                                  { i1 => 3, i2 => 1, theta => 0 } ],
    [ principal => [ { ixx => 7, iyy => 5, ixy => 0 } ],       { i1 => 7, i2 => 5, theta => 0 } ],
);
for my $f ( q{}, '_f32' ) {
    is( $S->can( $_->[0] . $f )->( @{ $_->[1] } ), $_->[2], "$_->[0]$f exact" ) for @CASE;
}

# Errors: the fields of the C detail.
my $err = dies { $S->can('torsion_circle')->(0) };
isa_ok( $err, "${S}::Error::InvalidInput" );
is( [ $err->kind, $err->field, $err->position, $err->status ],
    [ 1,          'diameter',  0,              257 ],
    'torsion C detail kind, field, position and status'
);
like( $err->kind_name, qr/invalid/xms,  'kind name from the C library' );
like( "$err",          qr/diameter/xms, 'stringifies to the message' );

for my $suffix ( q{}, '_f32' ) {
    my $few = dies { $S->can( 'polygon' . $suffix )->( [ [ 0, 0 ], [ 1, 0 ] ] ) };
    isa_ok( $few, "${S}::Error::TooFewVertices" );
    is( [ $few->status, $few->kind, $few->position, $few->field ],
        [ 2,            2,          undef,          q{} ],
        "polygon$suffix error metadata"
    );
    is( [ $few->expected, $few->found, $few->index, $few->expected_value, $few->found_value ],
        [ undef,          2,           undef,       undef,                undef ],
        "polygon$suffix exposes only marked numbers"
    );
    my $zero
        = dies { $S->can( 'polygon_plastic' . $suffix )->( [ [ 0, 0 ], [ 1, 0 ], [ 2, 0 ] ] ) };
    isa_ok( $zero, "${S}::Error::ZeroArea" );
    is( [ $zero->status, $zero->kind, $zero->position ],
        [ 3,             3,           undef ],
        "polygon_plastic$suffix error metadata"
    );
}

# POD for every exported name (a _f32 twin is named with its base).
open my $pod, '<', abs_path("$Bin/../lib/Math/RiceMath/Sections.pm");
my $text = do { local $/ = undef; <$pod> };
close $pod;
is( scalar @EXPORT_OK, 64, '32 functions and their f32 twins are exported' );
for my $name (@EXPORT_OK) {
    ( my $base = $name ) =~ s/ _f32 \z //xms;
    like( $text, qr/^=head2 [^\n]*\b\Q$base\E\b/xms, "POD for $name" );
}

done_testing;
1;

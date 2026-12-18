package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);

require Test2::V0;
Test2::V0->import;
use FindBin qw($Bin);

# The expected bits are the results of the Rust functions. The gate writes them with one run of
# the Rust example fixture_results (RICEMATH_TEOS10_RESULTS); no value is typed in this file.
my $results = $ENV{RICEMATH_TEOS10_RESULTS};
skip_all('RICEMATH_TEOS10_RESULTS is not set') if !defined $results || !-f $results;

require Math::RiceMath::Teos10;
my @names = grep { !/_f32\z/xms } @Math::RiceMath::Teos10::EXPORT_OK;
my %want  = map  { $_ => 1 } @names;

sub from_bits {
    my ($hex) = @_;
    return unpack 'd>', pack 'H16', $hex;
}

my ( %valid, %failing, %has_rows );
open my $in, '<', $results or croak "Cannot open $results: $!";
my @result_lines = <$in>;
close $in or croak "Cannot close $results: $!";
for my $line (@result_lines) {
    chomp $line;
    my ( $tag, $precision, $name, undef, $args, $code, undef, $detail ) = split /\t/xms, $line;
    next if $tag ne 'R' || !$want{$name};
    $has_rows{$name} = 1;
    my $row   = [ [ map { from_bits($_) } split /,/xms, $args ], $line, $code, $detail ];
    my $store = $code == 0 ? \%valid : \%failing;
    push @{ $store->{"$name|$precision"} }, $row if @{ $store->{"$name|$precision"} // [] } < 2;
}

my %code_of = map { $_->[0] => "Math::RiceMath::Teos10::Error::$_->[1]" } [ 1, 'InvalidInput' ],
    [ 2, 'NoValue' ];

# A function with no row in the results has no fixture to compare with; the others must have two.
for my $name ( grep { $has_rows{$_} } @names ) {
    for my $precision (qw(f64 f32)) {
        my $rows = $valid{"$name|$precision"} // [];
        is( scalar @{$rows}, 2, "$name $precision: two valid rows" );
        my $sub = Math::RiceMath::Teos10->can( $precision eq 'f32' ? "${name}_f32" : $name );
        for my $row ( @{$rows} ) {
            my $got  = $sub->( @{ $row->[0] } );
            my $bits = ( split /\t/xms, $row->[1] )[6];
            my $pack = $precision eq 'f32' ? 'f>' : 'd>';
            is( pack( $pack, $got ), pack( $pack, from_bits($bits) ), "$name $precision bits" );
        }
    }
}

my %module_case = (
    gibbs    => 'gibbs',
    chemical => 'chem_potential_water_t',
    density  => 'rho_t',
    energy   => 'entropy_t',
    ice      => 'rho_ice',
);
for my $module ( sort keys %module_case ) {
    my $name = $module_case{$module};
    my $row  = ( $failing{"$name|f64"} // [] )->[0];
    ok( $row, "$module: an error row exists" ) or next;
    my $kind  = $row->[2] & 255;
    my $class = $code_of{$kind};
    my $sub   = Math::RiceMath::Teos10->can($name);
    my $error = dies( sub { $sub->( @{ $row->[0] } ) } );
    isa_ok( $error, [ $class, 'Math::RiceMath::Teos10::Error' ], "$module: error class" );
    is( $error->kind,     $kind,                           "$module: kind" );
    is( $error->field,    $row->[3] =~ s/\A-\z//xmsr,      "$module: field" );
    is( $error->position, int( $error->status / 256 ) - 1, "$module: position" );
}

my $lost
    = dies( sub { Math::RiceMath::Teos10::Error::LibraryNotFound->throw( reason => 'none' ) } );
isa_ok( $lost, ['Math::RiceMath::Teos10::Error'], 'LibraryNotFound is an error class' );

my $source = do {
    local $/ = undef;
    open my $fh, '<', "$Bin/../lib/Math/RiceMath/Teos10.pm" or croak "Cannot open module: $!";
    my $text = <$fh>;
    close $fh or croak "Cannot close module: $!";
    $text;
};
for my $name (@Math::RiceMath::Teos10::EXPORT_OK) {
    my $base = $name =~ s/_f32\z//xmsr;
    like( $source, qr/^(?:=item\ )?.*\bC<\Q$base\E\(/xms, "POD of $name" );
}

done_testing();

1;

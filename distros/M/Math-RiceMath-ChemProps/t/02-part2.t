package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::ChemProps ();

# Expected bits are not typed: the gate writes the Rust core results (one run of the
# Rust example fixture_results) to RICEMATH_CHEM_PROPS_RESULTS; this test replays them.
my $results = $ENV{RICEMATH_CHEM_PROPS_RESULTS};
skip_all('RICEMATH_CHEM_PROPS_RESULTS is not set') if !$results;

# Rust function number => [ name, module ]; shapes: s number, aN array of N, g group_sum.
my @GROUPS = (
    [ compound          => 'is_inchikey' ],
    [ constantinou_gani => 'cg_tc cg_pc cg_vc cg_tb cg_tm cg_omega' ],
    [ density           => 'rackett_volume rackett_volume_ref costald_volume' ],
    [ dippr  => 'dippr_100 dippr_101 dippr_102 dippr_104 dippr_105 dippr_106 dippr_107' ],
    [ groups => 'group_sum' ],
    [   joback => 'joback_tb joback_tm joback_tc joback_pc joback_vc joback_hf joback_gf '
            . 'joback_hvap joback_hfus joback_cp joback_viscosity'
    ],
);

sub module_rows {
    my ($group) = @_;
    my ( $module, $names ) = @{$group};
    return map { [ $_, $module ] } split q{ }, $names;
}

my @FUNCTIONS = map { module_rows($_) } @GROUPS;

sub shape_of {
    my ($name) = @_;
    return 'g' if $name eq 'group_sum';
    return join q{ },
        map { /:(\d+)\z/msx ? "a$1" : 's' } @{ $Math::RiceMath::ChemProps::SPEC{$name} };
}

sub convert {
    my ( $from, $to, $value ) = @_;
    return unpack $to, pack $from, $value;
}

sub build_args {
    my ( $shape, @flat ) = @_;
    my @args;
    for my $token ( split q{ }, $shape ) {
        if ( $token eq 'g' ) {
            my $count  = shift @flat;
            my @counts = splice @flat, 0, $count;
            push @args, \@counts, [@flat];
        }
        elsif ( $token =~ /\Aa(\d+)\z/msx ) { push @args, [ splice @flat, 0, $1 ] }
        else                                { push @args, shift @flat }
    }
    return @args;
}

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close: $!";
    return $text;
}

my @rows;
for my $line ( split /\n/msx, slurp($results) ) {
    my ( $tag, $type, $number, $case, $args, $out, $status, $field ) = split /\t/msx, $line;
    next if $tag ne 'R' || $number >= @FUNCTIONS;
    push @rows,
        {
        type   => $type,
        number => $number,
        args   => [ map { convert( 'H16', 'd>', $_ ) } split /,/msx, $args ],
        out    => $out,
        status => $status,
        field  => $field eq q{-} ? q{} : $field,
        };
}

my %module_checked;
my %bits_checked;
for my $row (@rows) {
    my ( $name, $module ) = @{ $FUNCTIONS[ $row->{number} ] };
    my $shape     = shape_of($name);
    my $perl_name = $row->{type} eq 'f32' ? "${name}_f32" : $name;
    my $code      = Math::RiceMath::ChemProps->can($perl_name);
    my @args      = build_args( $shape, @{ $row->{args} } );
    my $label     = "$perl_name case $row->{number}";
    if ( $row->{status} == 0 ) {
        next if ++$bits_checked{$perl_name} > 2;
        is( convert( 'd>', 'H16', $code->(@args) ),
            $row->{out}, "$label has the bits of the Rust core" );
    }
    else {
        next if $module_checked{ $row->{type} . $module }++;
        my $error = dies { $code->(@args) };
        my $kind  = $row->{status} & 255;
        my $class = $kind == 2 ? 'NoValue' : 'InvalidInput';
        isa_ok( $error, ["Math::RiceMath::ChemProps::Error::$class"], "$label error class" );
        is( $error,
            object {
                call status   => $row->{status};
                call kind     => $kind;
                call field    => $row->{field};
                call position => int( $row->{status} / 256 ) - 1;
            },
            "$label error fields"
        );
    }
}

my $missing = dies {
    Math::RiceMath::ChemProps::Error::LibraryNotFound->throw( reason => 'a path' );
};
isa_ok( $missing, ['Math::RiceMath::ChemProps::Error'], 'LibraryNotFound is an Error' );
like( "$missing", qr/a[ ]path/msx, 'an error stringifies to its message' );

my $pm = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, 'lib', 'Math', 'RiceMath',
    'ChemProps.pm' );
my $pod    = slurp($pm);
my @no_pod = grep { ( my $n = $_ ) =~ s/_f32\z//msx; index( $pod, "$n(" ) < 0 }
    @Math::RiceMath::ChemProps::EXPORT_OK;
is( \@no_pod, [], 'every name of @EXPORT_OK has POD' );

done_testing;

1;

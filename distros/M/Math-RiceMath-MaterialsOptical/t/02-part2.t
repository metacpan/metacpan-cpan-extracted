package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::MaterialsOptical;

# Expected bits come from one Rust core run on generated oracle rows, emitted by the gate.
my $results = $ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS}
    || File::Spec->catfile( $FindBin::Bin, ( File::Spec->updir ) x 2,
    'target', 'perl', 'fixture_results.tsv' );
plan skip_all => "no results file: $results" if !-e $results;
my @NAMES = qw(brendel_bormann cauchy conrady herzberger cauchy_derivatives
    conrady_derivatives herzberger_derivatives group_index group_velocity_dispersion
    dispersion_parameter abbe_number gas retro exotic gas_derivatives retro_derivatives
    exotic_derivatives parse_formula parse_tabulated);
my %HEAD = ( map { $_ => 1 } qw(herzberger retro exotic) );
@HEAD{qw(brendel_bormann cauchy gas)} = ( 4, 2, 2 );
my $CLASS = 'Math::RiceMath::MaterialsOptical::Error';

sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    return @lines;
}

# Import must work before the gate builds the C library; calls still validate its path.
{
    local $ENV{RICEMATH_MATERIALS_OPTICAL_LIB} = '/nonexistent/lib.so';
    my $status = system {$^X} $^X, '-I',
        File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' ),
        '-MMath::RiceMath::MaterialsOptical', '-e', 'exit 0;';
    is( $status, 0, 'import does not load the C library' );
}
my %rows;
for my $line ( _read($results) ) {
    chomp $line;
    my ( $tag, $bits, $fn, undef, @data ) = split /\t/smx, $line;
    push @{ $rows{$fn}{$bits} }, \@data if $tag eq 'R' && $fn <= 18;
}

sub _doubles {
    my ($hex) = @_;
    $hex =~ s/,//smxg;
    return $hex eq q{-} ? () : unpack 'd>*', pack 'H*', $hex;
}

sub _bits { my (@v) = @_; return join q{,}, unpack '(H16)*', pack 'd>*', @v; }

sub _args {
    my ( $name, @a ) = @_;
    return ( pack 'C*',                    @a )    if $name eq 'parse_formula';
    return ( pack( 'C*', @a[ 1 .. $#a ] ), $a[0] ) if $name eq 'parse_tabulated';
    $name =~ s/_derivatives\z//smx;
    return @a if !exists $HEAD{$name};
    my @head = splice @a, 0, $HEAD{$name};
    return ( @head, [@a] );
}

sub _flat {
    my ( $name, $r ) = @_;
    return @{$r}                  if ref $r eq 'ARRAY' && $name ne 'parse_tabulated';
    return ( $r->{re}, $r->{im} ) if ref $r eq 'HASH'  && exists $r->{re};
    return ( $r->{formula}, ( map { @{ $r->{$_} } } qw(range_um coefficients) ),
        $r->{count}, unpack 'C*', $r->{references} )
        if ref $r eq 'HASH';
    return ( scalar @{$r}, map { @{$_} } @{$r} ) if ref $r eq 'ARRAY';
    return ($r);
}
for my $fn ( 0 .. $#NAMES ) {
    my $name = $NAMES[$fn];
    for my $width ( 64, 32 ) {
        my $sub    = $width == 32 ? "${name}_f32" : $name;
        my $source = $fn >= 17    ? 'f64'         : "f$width";
        my @good   = grep { $_->[2] == 0 } @{ $rows{$fn}{$source} || [] };
        ok( @good >= 2, "$sub: two valid inputs" );
        my $call = Math::RiceMath::MaterialsOptical->can($sub);
        for my $row ( @good[ 0 .. 1 ] ) {
            my $expected = $row->[1];

            # Loader rows are f64; pack f rounds numeric fields for the f32 twin.
            $expected = _bits( map { unpack 'f', pack 'f', $_ } _doubles($expected) )
                if $width == 32 && $fn >= 17;
            is( _bits( _flat( $name, $call->( _args( $name, _doubles( $row->[0] ) ) ) ) ),
                $expected, "$sub: Rust bits" );
        }
    }
    next if !grep { $_ == $fn } ( 0, 1, 7, 11, 17 );
    my ($row) = grep { ( $_->[2] & 255 ) == 1 } @{ $rows{$fn}{f64} };
    my $call  = Math::RiceMath::MaterialsOptical->can($name);
    my $err   = dies { $call->( _args( $name, _doubles( $row->[0] ) ) ) };
    isa_ok( $err, ["${CLASS}::InvalidInput"], "$name: error class" );
    is( [ map { $err->$_ } qw(status kind field position) ],
        [ $row->[2], 1, $row->[3], ( $row->[2] >> 8 ) - 1 ],
        "$name: C detail"
    );
    like( "$err", qr/\Q@{[$err->reason]}\E/smx, "$name: message contains reason" );
}
my $missing = dies {
    local $ENV{RICEMATH_MATERIALS_OPTICAL_LIB} = '/nonexistent/lib.so';
    Math::RiceMath::MaterialsOptical::FFI::library_path();
};
isa_ok( $missing, ["${CLASS}::LibraryNotFound"], 'missing library class' );
like( "$missing", qr/RICEMATH_MATERIALS_OPTICAL_LIB.*target/smx, 'both search places' );
my $pm     = File::Spec->catfile( $FindBin::Bin, '../lib/Math/RiceMath/MaterialsOptical.pm' );
my $source = join q{}, _read($pm);
like( $source, qr/C<\Q$_\E>/smx, "POD for $_" ) for @Math::RiceMath::MaterialsOptical::EXPORT_OK;
done_testing;
1;

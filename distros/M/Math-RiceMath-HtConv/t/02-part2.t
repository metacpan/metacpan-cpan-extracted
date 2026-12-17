package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp                  qw(tempdir);
use Cwd                         qw(abs_path);
use FindBin                     qw($Bin);
use Math::RiceMath::HtConv      ();
use Math::RiceMath::HtConv::FFI ();
require Test2::V0;
Test2::V0->import();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

is( scalar @Math::RiceMath::HtConv::EXPORT_OK, 108, 'all function pairs of parts 2 and 3' );
my $pm = File::Spec->catfile( $Bin, '..', 'lib', 'Math', 'RiceMath', 'HtConv.pm' );
open my $pm_fh, '<', $pm or croak "Cannot open $pm: $!";
my $text = do { local $/ = undef; <$pm_fh> };
close $pm_fh or croak "Cannot close $pm: $!";
my %inputs = (
    ra              => [ 1e5,  1e6 ],
    pr              => [ 0.7,  7 ],
    re              => [ 1e4,  2e4 ],
    diameter_ratio  => [ 2,    3 ],
    pr_wall         => [ 0.7,  7 ],
    viscosity_ratio => [ 1,    2 ],
    h_over_l        => [ 10,   20 ],
    re_c            => [ 1e3,  1e3 ],
    xi_over_x       => [ 0,    0.5 ],
    pe              => [ 0,    1e3 ],
    fd              => [ 0.03, 0.02 ]
);
my @cases;

while ( $text =~ /^ [ ] (\w+), [ ] \w+ [ ] \(([^)]+)\)/xmsg ) {
    my ( $name, @args ) = ( $1, split /, [ ]/xms, $2 );
    for my $single ( 0, 1 ) {
        for my $i ( 0, 1 ) {
            push @cases, [ $name, $single, [ map { $inputs{$_}[$i] } @args ], $args[0] ];
        }
    }
}

# A fresh Rust core run supplies independent bits; f32 comparisons use pack 'f'.
sub core_bits {
    my ($cases) = @_;
    my $dir     = tempdir( CLEANUP => 1 );
    my $source  = File::Spec->catfile( $dir, 'core.rs' );
    my $program
        = "use ricemath_ht_conv::{annulus::*, cylinder_sphere::*, enclosure::*, flat_plate::*, horizontal_plate::*, internal_classic::*}; fn main() {\n";
    for my $case ( @{$cases} ) {
        my ( $name, $single, $args ) = @{$case};
        my $type   = $single ? 'f32' : 'f64';
        my $inputs = join q{,}, map {"${_}_${type}"} @{$args};
        my $value  = $name =~ /unheated/xms ? q{} : '.value';
        $program .= qq{println!("{:016x}", ${name}::<$type>($inputs).unwrap()$value.to_bits());\n};
    }
    $program .= "}\n";
    open my $fh, '>', $source or croak "Cannot open $source: $!";
    print {$fh} $program;
    close $fh or croak "Cannot close $source: $!";
    my $manifest = File::Spec->catfile( $dir, 'Cargo.toml' );
    my $root     = abs_path( File::Spec->catdir( $Bin, '..', '..' ) );
    open my $toml, '>', $manifest or croak "Cannot open $manifest: $!";
    print {$toml}
        qq{[workspace]\n[package]\nname = "perl-core-proof"\nversion = "0.0.0"\nedition = "2024"\n[[bin]]\nname = "core"\npath = "core.rs"\n[dependencies]\nricemath-ht-conv = { path = "$root" }\n};
    close $toml or croak "Cannot close $manifest: $!";
    open my $out, '-|', 'nice', '-n', '10', 'cargo', 'run', '--offline', '--quiet', '-j', '2',
        '--manifest-path', $manifest
        or croak 'Cannot run Rust reference';
    my @bits = <$out>;
    close $out or croak 'Rust reference execution failed';
    chomp @bits;
    return \@bits;
}
my $bits = core_bits( \@cases );
for my $case (@cases) {
    my ( $name, $single, $input ) = @{$case};
    my $public   = $name . ( $single ? '_f32' : q{} );
    my $result   = Math::RiceMath::HtConv->can($public)->( @{$input} );
    my $expected = reverse pack 'H*', substr shift( @{$bits} ), $single ? -8 : -16;
    is( pack( $single ? 'f<' : 'd<', $result->{value} ), $expected, "$public Rust bits" );
    my @args = @{$input};
    $args[0] = -1;
    my $err = eval { Math::RiceMath::HtConv->can($public)->(@args); 1 } ? undef : $@;
    isa_ok( $err, ['Math::RiceMath::HtConv::Error::InvalidInput'], $public );
    my %expected = (
        status    => 257,
        kind      => 1,
        kind_name => 'invalid_input',
        position  => 0,
        field     => $case->[3],
        reason => 'must be finite and ' . ( $case->[3] eq 're' ? 'greater than 0' : 'at least 0' ),
        map { $_ => undef } qw(expected found index expected_value found_value)
    );
    is( { map { $_ => $err->$_ } keys %expected }, \%expected, "$public detail" );
    Math::RiceMath::HtConv->can($public)->( @{$input} );
    is( $err->status, 257, "$public success preserves exception" );
}
my $err_wrong = eval { Math::RiceMath::HtConv::colburn_nusselt(1); 1 } ? undef : $@;
like( $err_wrong, qr/needs\s2\sarguments/xms, 'wrong argument count croaks' );
{
    local $ENV{RICEMATH_HTCONV_LIB}  = q{};
    local $ENV{RICEMATH_HT_CONV_LIB} = File::Spec->catfile( $Bin, 'no-such-library.so' );
    my $err = eval { Math::RiceMath::HtConv::FFI::library_path(); 1 } ? undef : $@;
    isa_ok( $err, ['Math::RiceMath::HtConv::Error::LibraryNotFound'], 'missing library' );
    like( "$err", qr/RICEMATH_HT_CONV_LIB.*libricemath_ht_conv_capi/xms, 'both paths' );
}

like( $text, qr/^ [ ] .* \b \Q$_\E (?: [,\s] | $ )/xms, "POD for $_" )
    for @Math::RiceMath::HtConv::EXPORT_OK;
done_testing();
1;

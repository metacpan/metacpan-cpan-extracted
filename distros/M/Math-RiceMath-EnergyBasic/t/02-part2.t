package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin  qw($Bin);
use JSON::PP qw(decode_json);
use lib "$Bin/lib";
use Native;
BEGIN { Native::skip_all_without_library() }
use Math::RiceMath::EnergyBasic ();

# Expected bits below come from one direct Rust core run, separately for f64 and f32.
my %seen;
my $data = do { local $/ = undef; <DATA> };
for my $row ( @{ decode_json($data) } ) {
    my ( $name, $args, @expected ) = @{$row};
    for my $single ( 0, 1 ) {
        my $public = $name . ( $single ? '_f32' : q{} );
        my $result = Math::RiceMath::EnergyBasic->can($public)->( @{$args} );
        my @fields
            = $name eq 'power_law_fit'     ? qw(c n r_squared)
            : $name eq 'variable_base_fit' ? qw(base intercept slope r_squared)
            :                                qw(intercept slope r_squared);
        my @values = ref $result ? @{$result}{@fields} : ($result);
        my @bits   = map { unpack 'H*', pack( $single ? 'f>' : 'd>', $_ ) } @values;
        my @want   = map { sprintf '%0*s', $single ? 8 : 16, $_ } split /,/xms, $expected[$single];
        is( \@bits, \@want, "$public Rust bits" );
        $seen{$public}++;
    }
}
is( scalar keys %seen, 50, 'all exports tested twice in both precisions' );
for my $name ( sort keys %seen ) {
    is( $seen{$name}, 2, "$name has two cases" );
}
for my $case (
    [ 'balance_point',        [ 20, 0, 0 ],      'ua',     2 ],
    [ 'hdd_mean',             [ 10, 5, 18 ],     't_max',  1 ],
    [ 'power_law_fit',        [ [], [] ],        'dp',     0 ],
    [ 'air_changes_per_hour', [ 1, 0 ],          'volume', 1 ],
    [ 'hdd_monthly_erbs',     [ 10, 0, 18, 30 ], 'sigma',  1 ]
    )
{
    my ( $name, $args, $field, $position ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::EnergyBasic->can( $name . $suffix )->( @{$args} ); };
        isa_ok( $error, ['Math::RiceMath::EnergyBasic::Error::InvalidInput'] );
        is( [ $error->status, $error->kind,   $error->kind_name, $error->field, $error->position ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input',   $field,        $position ],
            "$name detail"
        );
        ok( length( $error->reason ) > 0, 'reason retained' );
        ok( !defined $error->expected,    'unmarked number absent' );
        like( "$error", qr/invalid_input/xms, 'error stringifies' );
    }
}
my $no_value = dies { Math::RiceMath::EnergyBasic::power_law_fit( [ 1, 1 ], [ 2, 3 ] ); };
isa_ok( $no_value, ['Math::RiceMath::EnergyBasic::Error::NoValue'] );
my $detail = Math::RiceMath::EnergyBasic::FFI::Detail->new(
    code           => 2,
    set            => 31,
    expected       => 4,
    found          => 3,
    index          => 2,
    expected_value => 1.5,
    found_value    => 2.5,
    field          => 'x',
    reason         => 'detail'
);
my $marked = dies { Math::RiceMath::EnergyBasic::Error->throw($detail); };
is( [   $marked->expected,       $marked->found,       $marked->index,
        $marked->expected_value, $marked->found_value, $marked->position
    ],
    [ 4, 3, 2, 1.5, 2.5, undef ],
    'valid numeric fields'
);
for my $case (
    [ 3,   'NullPointer',  'null_pointer' ],
    [ 4,   'Panic',        'panic' ],
    [ 5,   'UnknownError', 'unknown_error' ],
    [ 255, 'UnknownError', 'unknown' ]
    )
{
    my ( $code, $type, $kind_name ) = @{$case};
    $detail->code($code);
    $detail->set(0);
    my $error = dies { Math::RiceMath::EnergyBasic::Error->throw($detail); };
    isa_ok( $error, ["Math::RiceMath::EnergyBasic::Error::$type"] );
    is( $error->kind_name, $kind_name, 'C kind name retained' );
    ok( !defined $error->found, 'unmarked numeric detail omitted' );
}
my $bad_shape
    = dies { Math::RiceMath::EnergyBasic::degree_days_hitchin_months( [ [18] ], 18, 0.5, 0 ); };
like( $bad_shape, qr/pair/xms, 'malformed pairs rejected before FFI' );
my $bad_length = dies { Math::RiceMath::EnergyBasic::power_law_fit( [ 1, 2 ], [1] ); };
is( $bad_length->field, 'q', 'independent slice lengths preserved' );
{
    local $ENV{RICEMATH_ENERGYBASIC_LIB} = '/missing/ricemath-energy-basic-library';
    local $ENV{PERL5LIB}                 = join ':', @INC;
    my $program
        = 'eval { Math::RiceMath::EnergyBasic::balance_point(20, 0, 1) }; print ref($@), q{:}, $@;';
    open my $child, '-|', $^X, '-MMath::RiceMath::EnergyBasic', '-e', $program
        or croak 'Cannot start Perl';
    my $message = do { local $/ = undef; <$child> };
    close $child;
    like(
        $message,
        qr/LibraryNotFound.*RICEMATH_ENERGYBASIC_LIB.*releases/xms,
        'missing library names the variable and the release page'
    );
}
SKIP: {
    skip 'repository checkout required', 1 if !-e "$Bin/../../.git";
    local $ENV{RICEMATH_ENERGY_BASIC_LIB} = undef;
    local $ENV{RICEMATH_ENERGYBASIC_LIB}  = undef;
    delete $ENV{RICEMATH_ENERGY_BASIC_LIB};
    delete $ENV{RICEMATH_ENERGYBASIC_LIB};
    local $ENV{PERL5LIB} = join ':', @INC;
    my $program = 'chdir File::Spec->tmpdir or die $!; '
        . 'print Math::RiceMath::EnergyBasic::balance_point(20, 200, 100);';
    my $include = -d 'perl/lib' ? 'perl/lib' : 'lib';
    open my $child, '-|', $^X, "-I$include", '-MMath::RiceMath::EnergyBasic', '-e', $program
        or croak 'Cannot start Perl';
    my $value = do { local $/ = undef; <$child> };
    close $child;
    is( $value, '18', 'repository fallback survives a working directory change before first call' );
}
my $source = 'perl/lib/Math/RiceMath/EnergyBasic.pm';
$source = 'lib/Math/RiceMath/EnergyBasic.pm' if !-f $source;
open my $fh, '<', $source or croak "Cannot read $source: $!";
my $pod = do { local $/ = undef; <$fh> };
close $fh;
$pod =~ s{\A.*?^__END__\s*}{}xms;

for my $name (@Math::RiceMath::EnergyBasic::EXPORT_OK) {
    like( $pod, qr/\b\Q$name\E\b/xms, "$name documented" );
}
done_testing;
1;
__DATA__
[["balance_point",[20.0,200.0,100.0],"4032000000000000","41900000"],["balance_point",[22.0,150.0,75.0],"4034000000000000","41a00000"],["degree_day_energy",[100.0,2000.0,0.8],"4156e36000000000","4ab71b00"],["degree_day_energy",[75.0,1000.0,1.0],"413b774000000000","49dbba00"],["ua_from_energy",[6000000.0,2000.0,0.8],"4059000000000000","42c80000"],["ua_from_energy",[1800000.0,1000.0,1.0],"4052c00000000000","42960000"],["hdd_single_triangle",[0.0,20.0,10.0],"4004000000000000","40200000"],["hdd_single_triangle",[5.0,25.0,18.0],"4010e66666666666","40873333"],["hdd_double_triangle",[0.0,20.0,5.0,10.0],"3ffaaaaaaaaaaaab","3fd55555"],["hdd_double_triangle",[5.0,25.0,7.0,18.0],"400e582d82d82d82","4072c16c"],["hdd_mean",[0.0,20.0,10.0],"0000000000000000","00000000"],["hdd_mean",[5.0,25.0,18.0],"4008000000000000","40400000"],["hdd_met_office",[0.0,20.0,10.0],"4004000000000000","40200000"],["hdd_met_office",[5.0,25.0,18.0],"4013000000000000","40980000"],["cdd_single_triangle",[0.0,20.0,10.0],"4004000000000000","40200000"],["cdd_single_triangle",[5.0,25.0,18.0],"3ff399999999999a","3f9ccccd"],["cdd_double_triangle",[0.0,20.0,5.0,10.0],"4007555555555556","403aaaaa"],["cdd_double_triangle",[5.0,25.0,7.0,18.0],"3ff4b05b05b05b06","3fa582d8"],["cdd_mean",[0.0,20.0,10.0],"0000000000000000","00000000"],["cdd_mean",[5.0,25.0,18.0],"0000000000000000","00000000"],["cdd_met_office",[0.0,20.0,10.0],"4004000000000000","40200000"],["cdd_met_office",[5.0,25.0,18.0],"3ffc000000000000","3fe00000"],["power_law_fit",[[4.0,16.0,64.0],[4.0,8.0,16.0]],"3ffffffffffffffd,3fe0000000000001,3ff0000000000000","40000000,3f000000,3f800000"],["power_law_fit",[[1.0,4.0,9.0],[3.0,6.0,9.0]],"4007ffffffffffff,3fe0000000000001,3ff0000000000000","40400000,3f000000,3f800000"],["degree_day_regression",[[0.0,5.0,10.0],[45.0,35.0,25.0],20.0,0],"4014000000000000,4000000000000000,3ff0000000000000","40a00000,40000000,3f800000"],["degree_day_regression",[[20.0,25.0,30.0],[15.0,25.0,35.0],15.0,1],"4014000000000000,4000000000000000,3ff0000000000000","40a00000,40000000,3f800000"],["variable_base_fit",[[0.0,5.0,10.0,15.0],[45.0,35.0,25.0,15.0],0,10.0,20.0,10],"402fffffffffff5d,402a000000000146,4000000000000000,3ff0000000000000","41800000,41500000,40000000,3f800000"],["variable_base_fit",[[10.0,15.0,20.0,25.0],[5.0,5.0,15.0,25.0],1,10.0,20.0,10],"402e000002bcfc82,4014000000fee774,400000000263c51a,3ff0000000000000","41700902,40a00347,400007dd,3f800000"],["sherman_grimsrud_flow",[0.01,10.0,3.0,0.2,0.1],"3f917026c60ce796","3c8b8136"],["sherman_grimsrud_flow",[0.02,5.0,2.0,0.3,0.2],"3f9f0f38a0ab6372","3cf879c5"],["enhanced_flow",[0.1,0.65,10.0,3.0,0.2,0.1,0.8],"3fb839bcd741ff1c","3dc1cde6"],["enhanced_flow",[0.2,0.5,5.0,2.0,0.3,0.2,1.0],"3fc3fe867550ee58","3e1ff434"],["air_changes_per_hour",[0.1,100.0],"400ccccccccccccd","40666666"],["air_changes_per_hour",[0.2,200.0],"400ccccccccccccd","40666666"],["ach_from_decay",[1000.0,500.0,0.0,2.0],"3fd62e42fefa39ef","3eb17218"],["ach_from_decay",[900.0,500.0,100.0,1.0],"3fe62e42fefa39ef","3f317218"],["ach_from_decay_series",[[0.0,1.0,2.0],[8.0,4.0,2.0],0.0],"3fe62e42fefa39ee","3f317218"],["ach_from_decay_series",[[0.0,2.0,4.0],[9.0,5.0,3.0],1.0],"3fd62e42fefa39ee","3eb17218"],["ach_from_constant_injection",[2.0,5.0,1.0,100.0],"3f747ae147ae147b","3ba3d70a"],["ach_from_constant_injection",[3.0,8.0,2.0,150.0],"3f6b4e81b4e81b4f","3b5a740e"],["hdd_monthly_erbs",[10.0,3.0,18.0,30.0],"407096bc7cd41eb2","4384b5e4"],["hdd_monthly_erbs",[20.0,2.0,18.0,31.0],"40460e88056173d4","42307441"],["hdd_monthly_hitchin",[18.0,18.0,0.5,30.0],"404e000000000000","42700000"],["hdd_monthly_hitchin",[10.0,18.0,0.7,31.0],"406f1d7485ddf9c3","4378eba4"],["cdd_monthly_erbs",[10.0,3.0,18.0,30.0],"40396bc7cd41eb1d","41cb5e41"],["cdd_monthly_erbs",[20.0,2.0,18.0,31.0],"405a874402b0b9ea","42d43a20"],["cdd_monthly_hitchin",[18.0,18.0,0.5,30.0],"404e000000000000","42700000"],["cdd_monthly_hitchin",[10.0,18.0,0.7,31.0],"3fed7485ddf9c255","3f6ba430"],["degree_days_hitchin_months",[[[18.0,30.0],[10.0,31.0]],18.0,0.5,0],"40738a084bc12d70","439c5042"],["degree_days_hitchin_months",[[[20.0,30.0],[25.0,31.0]],18.0,0.5,1],"4073eacebe51aaaa","439f5676"]]

package main;
use strict;
use Carp qw(croak);
use warnings;
use FindBin qw($Bin);
use Test2::V0;
use Digest::SHA qw(sha256_hex);
use POSIX       qw(nan);
use lib "$Bin/../lib";

BEGIN {
    my $native = eval {
        require Math::RiceMath::Unitary::FFI;
        Math::RiceMath::Unitary::FFI::find_library();
        1;
    };
    if ( !$native ) {
        my ($why) = split /\n/x, "$@";
        plan( skip_all => "needs FFI::Platypus and the native library: $why" );
    }
}
use Math::RiceMath::Unitary ();

# Digests generated from one direct Rust-core run (f64 then f32; t=0.125,0.5).
# Each digest covers all returned bits for both inputs at both precisions.
my %expected = (
    weyl_chamber       => '3c32be7c202723a18c86a0f6b8f4917d69edc584bc552620855ad0fc66fa8584',
    zxz_angles         => '21614794fdf569513c89ae530b5410f082e93931ac503d2954e7b2099f7139f7',
    xyx_angles         => '055fdecb8908c62916ea132ca136c43ea64b3fd3dd8a55cf383f6eebfc90262c',
    xzx_angles         => '055fdecb8908c62916ea132ca136c43ea64b3fd3dd8a55cf383f6eebfc90262c',
    yzy_angles         => '4bba71931a695766aad0c6744f548c14dd9d83b062776c55df67e8705094df1f',
    zyz_angles         => '3e460b58d400c383a6b1c2923f3a0eb74064eb27dd2b4547fca288bddd111035',
    u3_angles          => '3e460b58d400c383a6b1c2923f3a0eb74064eb27dd2b4547fca288bddd111035',
    zsx_angles         => '09bd639df04c5ad471b2dbfb649d95a95ccc6d50acd924b20683df1e90f06fbf',
    psx_angles         => '9fd2b9ca44701850f9ae9496ddae64bf6ca3f982a900be20a6af5c12c98f7695',
    rx                 => '9eb5c68432d05beeffba6cab74552274e2f4df550d2a75ba8c20b42f34f34405',
    ry                 => '43b3999b5489990c319d249e218d61cbb51df9256d4b08ec8c3e10dce2ae4d74',
    rz                 => '28a0d24ea67056d77c726ecb53585560d6b8c2b3e5d245d3036ed8ed69bb8dd4',
    u3                 => '2d7bae652e836082b0b7c2b9ee2955070df7eddd9e22ff44af6ceb9741fbcd98',
    canonical_gate     => 'fb3520f8203ebd4fe386b2dc2a8c8dc62a966ece1122568a8aee1f2364c803dd',
    kron               => 'cc5ca8e6ab836b197b8324ba9f61578aa5ff41f19c428b9fcd8f8c6005be029b',
    rxx                => '3c559e289699d43e3346e241d4e4735931486cbd538b17a9d52e84ad13605691',
    ryy                => 'e5f3899cbbaba8a6797221a9f632c00d0ab73e4a985438cb0d47d10732fb83c7',
    rzz                => '25ab2b0828df07b0efffed2447a3ec5dae1d866a7f0c44199e618958df169ebd',
    cphase             => 'dd1fd9637f8f0e81ecbdd4681b1d88ae80d04b30475e1f1bd8926ec0d2334c8b',
    fsim               => '8a189066f9d3a15e93bc5dd0b03601bf209d9430b379df37041e4c670027f8ba',
    controlled         => '29da44b30402649903b274783d693c0546ed51ad7dba2a7b8202f1e2c8b1a027',
    makhlin_invariants => '1c232cadffadc5c90efd2229ace09c43da55b3139d309992b1f814a8e81d51db',
    makhlin_from_weyl  => '62cf8db248466a81bcc62fb995754b91dfe84d3afe49fa68958a062d26c2d21d',
    entangling_power_from_weyl =>
        '3b6876fb2e9621192d4994a830e0173d9e025c83066329ab8b8e7a22008f22b2',
    entangling_power   => '0effde903e8c72c3aca8538a3241eec179652790439b02acef0616f795ccc826',
    locally_equivalent => '01ec337bec826e2525ef06710801e3b0323e2fac5f8bebeac174fdde89000d03',
    kron_factor        => '8d45e1d9a266daa552d7a3b872d8d1abfaf1e09dcc8f1d0e02dbc499c7ddb205',
    operator_schmidt_from_weyl =>
        '8fae32981c913843ab7c7a1befcf48938615e8b146e3ed3d621efcaa5196c523',
    operator_entanglement_from_weyl =>
        '87655b9db77553cfb589420ca57343529fdeed386673a51163d4d180a9ccc313',
    operator_entanglement => '747502fd4df7e058d003603402d86d7777f864115dfaf07c160f3c7106e0a8ac',
);

sub invoke {
    my ( $name, @args ) = @_;
    return Math::RiceMath::Unitary->can($name)->(@args);
}

sub arguments {
    my ( $name, $suffix, $t ) = @_;
    my $u = invoke( 'rx' . $suffix, $t );
    return ( [ $t, -$t, $t, -$t ] )               if $name eq 'weyl_chamber';
    return ( [ $t, $t, $t ] )                     if $name =~ m{_from_weyl\z}x;
    return ( $u, $u )                             if $name eq 'kron';
    return ( invoke( 'kron' . $suffix, $u, $u ) ) if $name eq 'kron_factor';
    return ($u) if $name =~ m{_angles\z}x || $name eq 'controlled';
    my $v = invoke( 'canonical_gate' . $suffix, $t, $t, $t );
    return ( $v, $v, $t ) if $name eq 'locally_equivalent';
    return ($v)
        if $name eq 'makhlin_invariants'
        || $name eq 'entangling_power'
        || $name eq 'operator_entanglement';
    return ( $t, $t, $t ) if $name eq 'u3' || $name eq 'canonical_gate';
    return ( $t, $t ) if $name eq 'fsim';
    return ($t);
}

sub flatten {
    my ($value) = @_;
    return map { flatten($_) } @{$value} if ref($value) eq 'ARRAY';
    if ( ref($value) eq 'HASH' ) {
        my @keys
            = exists $value->{m}     ? ('m')
            : exists $value->{moves} ? qw(theta raw c moves count)
            : exists $value->{a}     ? qw(phase a b)
            :                          qw(theta phi lambda phase);
        return map { flatten( $value->{$_} ) } @keys;
    }
    return $value;
}
for my $name ( sort keys %expected ) {
    my $bytes = q{};
    for my $suffix ( q{}, '_f32' ) {
        for my $t ( 0.125, 0.5 ) {
            my $result = invoke( $name . $suffix, arguments( $name, $suffix, $t ) );
            $bytes .= pack( $suffix ? 'f<*' : 'd<*', flatten($result) );
        }
    }
    is( sha256_hex($bytes), $expected{$name}, "$name Rust bits, two inputs, both precisions" );
}
my $nan = nan(0);
for my $suffix ( q{}, '_f32' ) {
    for my $case (
        [ 'rx',                 [$nan],                    'theta' ],
        [ 'weyl_chamber',       [ [ $nan, 0, 0, 0 ] ],     'phases' ],
        [ 'zxz_angles',         [ { m => [ (0) x 8 ] } ],  'u' ],
        [ 'zyz_angles',         [ { m => [ (0) x 8 ] } ],  'u' ],
        [ 'makhlin_invariants', [ { m => [ (0) x 32 ] } ], 'u' ]
        )
    {
        my ( $name, $args, $field ) = @{$case};
        my $error = dies { invoke( $name . $suffix, @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Unitary::Error::InvalidInput'] );
        is( [ $error->status, $error->kind, $error->kind_name, $error->position, $error->field ],
            [ 257,            1,            'invalid_input',   0,                $field ],
            "$name detail"
        );
        ok( length( $error->reason ), 'C reason preserved' );
        is( $error->expected, undef, 'unset numeric detail absent' );
    }
    my $error = dies {
        invoke( 'kron_factor' . $suffix, invoke( 'canonical_gate' . $suffix, 0.1, 0.2, 0.3 ) )
    };
    isa_ok( $error, ['Math::RiceMath::Unitary::Error::NoValue'] );
    is( [ $error->status, $error->kind_name, $error->position, $error->field, $error->reason ],
        [ 2,              'no_value',        undef, q{}, 'not a product of one-qubit operators' ],
        'local detail'
    );
    like( "$error", qr/not\s a\s product/x, 'error stringification' );
    ok( dies { invoke( 'rx' . $suffix ) }, 'arity rejected' );
    ok( dies { invoke( 'zxz_angles' . $suffix,   { m => [1] } ) }, 'short matrix rejected' );
    ok( dies { invoke( 'weyl_chamber' . $suffix, [1] ) },          'short array rejected' );
}
my $detail = Math::RiceMath::Unitary::FFI::Detail->new(
    set            => 31,
    expected       => 3,
    found          => 4,
    index          => 5,
    expected_value => 6,
    found_value    => 7
);
my $error = Math::RiceMath::Unitary::Error->from_detail( 3, $detail );
is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
    [ 3, 4, 5, 6, 7 ],
    'numeric presence bits'
);
for my $kind ( 1 .. 5 ) {
    is( Math::RiceMath::Unitary::Error->from_detail( $kind, $detail )->kind,
        $kind, 'C kind mapping' );
}
open my $pod, '<', "$Bin/../lib/Math/RiceMath/Unitary.pm" or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "POD close: $!";
is( scalar @Math::RiceMath::Unitary::EXPORT_OK, 112, '112 exports' );
for my $name (@Math::RiceMath::Unitary::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/x, "$name documented" );
}
{
    local $ENV{RICEMATH_UNITARY_LIB} = '/missing/unitary-library';
    open my $child, '-|', $^X, '-I', "$Bin/../lib", '-e',
        'require Math::RiceMath::Unitary; eval { Math::RiceMath::Unitary::rx(0) }; print ref($@), qq{ $@}'
        or croak "child: $!";
    my $message = do { local $/ = undef; <$child> };
    close $child or croak "child close: $!";
    like(
        $message,
        qr/LibraryNotFound.*missing.*RICEMATH_UNITARY_LIB.*releases/x,
        'missing library names the variable and releases'
    );
}
done_testing;
1;

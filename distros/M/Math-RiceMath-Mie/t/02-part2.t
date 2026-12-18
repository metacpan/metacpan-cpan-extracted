package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use FindBin;
use Math::RiceMath::Mie ();

my $native = eval { Math::RiceMath::Mie::FFI::library_path() };
plan( skip_all => 'No native library: set RICEMATH_MIE_LIB to its path' )
    if !defined $native && !( $ENV{RICEMATH_MIE_LIB} // q{} );

sub flatten {
    my ($value) = @_;
    return ($value)             if !ref $value;
    return @{$value}{qw(re im)} if exists $value->{re};
    my ( $a, $b ) = exists $value->{a} ? @{$value}{qw(a b)} : @{$value}{qw(c d)};
    return ( $value->{count}, map { ( $_->{re}, $_->{im} ) } @{$a}, @{$b} );
}

# Given two inputs per export, compare little-endian bits from one direct Rust core run.
# The run uses x=0.5 and 2, m=(1.5,0.125), mu=0.25; means use xs=[x,2*x], weights=[0.25,0.75].
my %covered;
while ( my $row = <DATA> ) {
    my ( $name, $x, $hex ) = split /\s+/xms, $row;
    my @args = ($x);
    if ( $name =~ /^mean_/xms ) {
        @args = ( [ $x, 2 * $x ], [ 0.25, 0.75 ], [ 1.5, 0.125 ] );
    }
    elsif ( $name !~ /^(?:terms|work_len)(?:_f32)?$/xms ) {
        push @args, [ 1.5, 0.125 ];
        push @args, 0.25 if $name =~ /^amplitude_s[12]/xms;
    }
    my @values = flatten( Math::RiceMath::Mie->can($name)->(@args) );
    my $pack   = $name =~ /_f32$/xms ? 'f<*' : 'd<*';
    is( unpack( 'H*', pack( $pack, @values ) ), $hex, "$name($x) matches Rust bits" );
    $covered{$name}++;
}
is( [ sort keys %covered ],
    [ sort @Math::RiceMath::Mie::EXPORT_OK[ 0 .. 43 ] ],
    'Every export has bit checks'
);
is( [ sort values %covered ], [ (2) x 44 ], 'Two valid inputs per export' );

# Given invalid inputs in every module, preserve the C detail and typed exceptions.
for my $name (qw(terms amplitude_s1 asymmetry q_back q_ext)) {
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { Math::RiceMath::Mie->can( $name . $suffix )->( 0, [ 1.5, 0.125 ], 0 ) };
        isa_ok( $error, ['Math::RiceMath::Mie::Error::InvalidInput'] );
        is( [ map { $error->$_ } qw(status kind kind_name field position) ],
            [ 257, 1, 'invalid_input', 'x', 0 ],
            'C status and argument details'
        );
        is( $error->reason, 'must be finite and between 2^-20 and 1e4', 'C reason is retained' );
    }
}
my $angle = dies { Math::RiceMath::Mie::amplitude_s1( 2, [ 1.5, 0.125 ], 2 ) };
is( [ $angle->field, $angle->position ], [ 'mu', 2 ], 'Angle validation reaches its own detail' );
my $short = dies { Math::RiceMath::Mie::q_ext( 2, [ 1.5, 0.125 ], 0 ) };
is( [ map { $short->$_ } qw(field position expected found) ],
    [ 'work', 2, undef, undef ],
    'Short buffer detail has no numeric validity bits'
);
ok( !defined $short->index, 'Unset numeric detail is absent' );
my $marked = dies {
    Math::RiceMath::Mie::Error->throw_status(
        257,
        {   set            => 31,
            field          => 'x',
            reason         => 'test',
            expected       => 9,
            found          => 3,
            index          => 2,
            expected_value => 1.5,
            found_value    => 0.5
        }
    )
};
is( [ map { $marked->$_ } qw(expected found index expected_value found_value) ],
    [ 9, 3, 2, 1.5, 0.5 ],
    'All marked numeric fields survive'
);
my $zero = dies { Math::RiceMath::Mie::mean_q_ext( [2], [0], [ 1.5, 0.125 ] ) };
isa_ok( $zero, ['Math::RiceMath::Mie::Error::NoValue'] );
is( $zero->reason, 'all weights are zero', 'NoValue reason' );
my $empty = dies { Math::RiceMath::Mie::mean_q_ext( [], [], [ 1.5, 0.125 ] ) };
is( $empty->field, 'xs', 'Empty distribution reaches C validation' );

open my $pod, '<', "$FindBin::Bin/../lib/Math/RiceMath/Mie.pm" or croak "Cannot open POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "Cannot close POD: $!";
for my $name (@Math::RiceMath::Mie::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\(/xms, "$name has POD" );
}
{
    my $root = "$FindBin::Bin/missing-root";
    my $cwd  = mock 'Cwd' => ( override => [ abs_path => sub { return $root } ] );
    local $ENV{RICEMATH_MIE_LIB} = "$root/explicit-missing.so";
    my $missing = dies { Math::RiceMath::Mie::FFI::library_path() };
    isa_ok( $missing, ['Math::RiceMath::Mie::Error::LibraryNotFound'] );
    like( "$missing", qr/explicit-missing\.so/xms, 'Missing library names the environment path' );
    like(
        "$missing",
        qr{github[.]com/ricemath/ricemath-mie/releases}xms,
        'Missing library names the release page'
    );
}
done_testing();

1;

__DATA__
terms 0.5 0000000000002240
work_len 0.5 0000000000003240
coefficients 0.5 0000000000002240e32a8ac7ebee783f8a7b04c9321e99bf581ce802f208123f46fe2b8d267e36bf2978e2b0caab9d3e49dc8aa37e27c3becafe059ae58e1c3e84ea6bffc5bb42be5a667b31fbda913d3b256c0ed6a6b7bd07e2fa68cf3eff3cbf54c171ecd324bd4b0292196e2c643ce9ffc95efa048bbc1f2a23230600c43b4971f60c62e1eabbb8ab947b5d641f3b5c44a734292745bb0294b727849b313fd7fad9888fe34bbfaddf6c8dd039bf3e4c7467bcc64cd9be06cb170404803f3e111982fc0cb159beee20836cec51b43da791f707d99fd0bdba8daa1ea52d223d2e496a339ecb3dbda6ff91f6a4dd873c93c8191e5094a3bc8e7a377154f7e73bff9bf1eadfac03bc2d7e6a947d00433b3deeb833f9365fbb6d0b5a17a464983affa671dfde0ab4ba
internal_coefficients 0.5 000000000000224020866117be64e63fe04ed50b1e86a7bf5c03e54d9ccadc3f109a9b22fe31b2bf00245c8567a0d23fad13074c5b71b2bf3a14d6dbce05c83f88f2826c2b50b0bfb8aeddff8fccbe3f1d6798f482e0aabfc24358449799b33fbc6368d1412ca5bffd3e0433d6bca83fd4d95801bb2aa0bff5b5b325f2ec9e3fcde085e2771e98bf0578fc79e31e933f6c703a0ad0a991bfcf5fed4b2e73e83f81217d1ee987a0bfa0291f66ace5dc3f845fce0b6942b4bfa4ba898f8e23d23f4b57a92833abb3bf5887e3a9e802c73ff128316394e4b0bffd00b8cf542bbd3fc170c4efa346abbfbb93acf4dc65b23fc9331a8e372ca5bf687d891cf20aa73f8d84a2d641f89fbfabb834d4399a9c3fe89238a809a297bf4a4bd94f8a8f913ff77da67cd32d91bf
forward_amplitude 0.5 7b0d116fece3833f4ccb1b817cf1a3bf
back_amplitude 0.5 d5d529b1f588813f308e0704dcc1a1bf
q_ext_optical_theorem 0.5 7b0d116fece3c33f
amplitude_s1 0.5 aad65e1746fc823f10d2134eae1aa3bf
amplitude_s2 0.5 78945d2822c5643fa2aca643b3e983bf
asymmetry 0.5 50d651fcc418a93f
q_pr 0.5 15663e3243cbc33f
q_back 0.5 b04ac2479ae8943f
lidar_ratio 0.5 55596d55a3e85740
q_ext 0.5 7a0d116fece3c33f
q_sca 0.5 2a877a21ca718f3f
q_abs 0.5 0765f9cccfecc13f
single_scattering_albedo 0.5 84d96e20574bb93f
mean_q_ext 0.5 75c59e88ef89e03f
mean_q_sca 0.5 9efa472787f0c83f
mean_q_abs 0.5 9b8d997d9b9bd43f
anomalous_diffraction_q_ext 0.5 a411bbe7eb52d13f
anomalous_diffraction_q_abs 0.5 d146d12bc375c33f
terms 2 0000000000002e40
work_len 2 0000000000003e40
coefficients 2 0000000000002e408b7ddf130de6dc3fc1cd7a81af4ad7bfe644d583a777c03f07603c9c8030ccbf6e262f539b287d3fa00c87865d639cbf3041912abe4a373f6ef7a2461a375cbfcf8c2328c6c1ec3e9f51efeafd4d12bfcaf57ffab77b993e400af720fa8fc0be88e2a692cdb6403e080588260efe65be27cdb399ced1e03d602f1236634f06beb864cba34bc17a3d4bc4efa090d8a1bd58b709b85a3b113d667ec5c9df1537bd834e3222f155a23c0623719613a5c8bcb17b5709b962303ca624106fc21456bc901a05fafaf0b83b053e402d43d7e0bb257f05c31e5c403b82430f8fb42166bb0b32f43527b0c23a9d690c678e51e9baa832854f0f8ce13f792b77a98e7acbbf9d163af887dfa83f8329bb76eee6b4bfa3a991aa04f15f3f37db042ef51a75bf21edf08fcf81123feb3e9f82941f2bbff143024c0419c03e6ab16a83618dd8bed9d204f16afd643e4b0cc3e4055b80be582948c23118053ec76e4c7f53a820bee0fc88cbfcc9a03d28a6573d85c0babdbe8ad527f6a8353dbc6247e4735d51bd96a9e72f8e17c73c66a7c6e81999e2bc445a0278aaad543ca3dca66b3ab670bcb87cc74b348adf3b39422ca0e78ef9bbb9fb71fd9bba643bd496d01b51d580bb5615b20c39b9e73a21c2ed13484c03bbc07f66c00ada673a2f99aeb9e96d83ba
internal_coefficients 2 0000000000002e40d715e6de7c07e53faf1c62a726e1ec3f058433b94077ea3f883b9705a1c4c13f24bf8bbd0128dc3f245050f537efa8bf166233ab5b55d03f3210cda8cfc1afbfd687d36a5bc7c33fd2b969cef32cacbf84022472e247b83f0789a89051bea6bfe15c8f8819e4ad3f698839563a83a1bfe573a7699b59a23f88703dfd442e9abf96d94c4bd263963fba50404c032993bfe9f7690e5b118b3f86be4a016f978bbf577fd1953429803fbfa403eeea9a83bffa373a46b3fd723f71f983a2d88c7bbf9079db0b45da653f982aaaef302b73bfdcdfb1371c71583f34f536bfd9706abf294039c5ae414a3f403811e3ed1662bf09c0eac3d71ae53f9018ba236919e43f72f7bff4d87be83fc9e9ff11df03cb3f4e00baaaedf0db3f87fe8c6511fdaabf459d4131854ecf3f188e8d9ef740b1bfe4af7ec947a7c23f51406e73cf3dadbf32ab665035b0b63f54ccb46e8efea6bfb3faed32f8baab3f931960e8606aa1bf21a4d2ebd0e9a03fa7ff8ae2b6bb99bf2ed2ec2a5481943fec71e8517caa92bfff98bddf7e9f883fe447ef1c51b08abf3d2a465c112f7d3ff3a1283cead982bf52954c0982ff703f0a6e88ef105b7abf7792f2f25759633fae2fe24b5b4172bfaf7b475e9455553f35b27300421469bf43c08be59273463f778d727e2b1861bf
forward_amplitude 2 42598c9763a0ff3f98c16401d9f2fbbf
back_amplitude 2 768949df5c06d5bfe8aee71681a0a93f
q_ext_optical_theorem 2 42598c9763a0ff3f
amplitude_s1 2 2dac74f4dc25eb3f4ce6806838cfe1bf
amplitude_s2 2 c1aabb87342fe73f687959017025a13f
asymmetry 2 d6ec3ea9452ee53f
q_pr 2 02cad8ab31c8f23f
q_back 2 7352e9c7e544bc3f
lidar_ratio 2 41a4f5601d1e6c40
q_ext 2 42598c9763a0ff3f
q_sca 2 d52db7f0d267f33f
q_abs 2 da56aa4d2171e83f
single_scattering_albedo 2 4573ed4c7da2e33f
mean_q_ext 2 356e66c4882e0940
mean_q_sca 2 cc4f538241030040
mean_q_abs 2 d23c26848e56f23f
anomalous_diffraction_q_ext 2 689fc8b3c638fa3f
anomalous_diffraction_q_abs 2 e0bcb3d8582dde3f
terms_f32 0.5 00001041
work_len_f32 0.5 00009041
coefficients_f32 0.5 000010416177c73b98f1c8bc9147903833f1b3b9595eed34f73b19b63077e43033de15b2dad78e2cb136bdad7bf6f927629f26a974632123d52758a43300201e0e0b579ff022fb184b39299a21dc8c39461c5fba55cef9355565cab63e00fc312c88cdb2848fa22d38ff84ae056d1129235ceea94ded3e242aa11ca538bb3f1f2c671da07403181a35acf99abf25c3141559a095
internal_coefficients_f32 0.5 00001041f225333ff4303cbde454e63ef48f91bd3e03953edb8a93bd792e403e5d8182bd8064f63d1b0457bdbbcc9c3d106229bdb4e6453ddb5501bd9267f73cc2f3c0bc20f7983c844e8dbc7399433f483f04bd652de73e4a13a2bd761c913e9c599dbd4717383ea52487bda85ae93d21355abde82e933dc06129bd9257383d13c2ffbcd0d1e43c4f10bdbc557c8c3c9e6e89bc
forward_amplitude_f32 0.5 651f1f3ce48b1fbd
back_amplitude_f32 0.5 af470c3ce20e0ebd
q_ext_optical_theorem_f32 0.5 651f1f3e
amplitude_s1_f32 0.5 34e2173c74d518bd
amplitude_s2_f32 0.5 1329263b974d1fbc
asymmetry_f32 0.5 07c6483d
q_pr_f32 0.5 1b5a1e3e
q_back_f32 0.5 d844a73c
lidar_ratio_f32 0.5 1745bf42
q_ext_f32 0.5 651f1f3e
q_sca_f32 0.5 548e7b3c
q_abs_f32 0.5 80660f3e
single_scattering_albedo_f32 0.5 b95aca3d
mean_q_ext_f32 0.5 794f043f
mean_q_sca_f32 0.5 3184473e
mean_q_abs_f32 0.5 dadca43e
anomalous_diffraction_q_ext_f32 0.5 53978a3e
anomalous_diffraction_q_abs_f32 0.5 19ae1b3e
terms_f32 2 00007041
work_len_f32 2 0000f041
coefficients_f32 2 000070416830e73e7c55babe3abd033e028461bedd44e93bf01ae3bcf155ba39d0b8e1ba350e6637f26f92b8c5ddcb34d37f04b66eb6053273f02fb3768e062f187b32b0630ad62b88c40eadd6da8928ffaeb8a98baf1225a12845a6c915832112a6b0a2da87c71d1bba069ff6e0021aa50d319b3a811516748c4a977b600c3f76d45bbe3cfc463d6c37a7bd2388ff3aa2d7a8bb7f0e943888fc58b91ec80036ff6ac4b65deb273330d802b498c128309e4205b1e44f062dd803d6adc247ad29a2eb8aaa7abc382667c814a74e6da52220b285a3a351fc1e6377cc9ff0d4251bc6aa069ccbc93d174e621a987dd03e13426f1b94
internal_coefficients_f32 2 00007041e63b283f3809673f05ba533f0c250e3e0c40e13ea97947bddeaa823e710e7ebddd3a1e3e9a6761bd163fc23d88f235bdd0206f3dcf190cbddfcc123d2772d1bc981eb33c1a4899bcdf8a583c7bbb5cbca849013c59d71cbca0ed973bc866dcbb33d22e3b8c5999bbed88c33ad38653bb850d523a73b710bbbdd6283f4bcb203fc8de433ffe1e583e6c87df3e73e857bd2b747a3eb6078abd403a153e75ee69bdad81b53d6ff437bdc5d75d3d06530bbd8b4e073db7ddcdbca50aa43ce25395bcfdfb443c8a8255bc9278e93b54cf16bc17fc873b8bd8d2bbc8ca1a3bde0a92bbaeacaa3a15a248bba39c333a5fc108bb
forward_amplitude_f32 2 1c03fd3fc696dfbf
back_amplitude_f32 2 e832a8be0c044d3d
q_ext_optical_theorem_f32 2 1c03fd3f
amplitude_s1_f32 2 e72e593fc5790ebf
amplitude_s2_f32 2 a579393f6d2b093d
asymmetry_f32 2 2d72293f
q_pr_f32 2 8d41963f
q_back_f32 2 3127e23d
lidar_ratio_f32 2 e8f06043
q_ext_f32 2 1c03fd3f
q_sca_f32 2 973e9b3f
q_abs_f32 2 0a89433f
single_scattering_albedo_f32 2 ea131d3f
mean_q_ext_f32 2 45744940
mean_q_sca_f32 2 0b1a0040
mean_q_abs_f32 2 73b4923f
anomalous_diffraction_q_ext_f32 2 36c6d13f
anomalous_diffraction_q_abs_f32 2 c86af13e

package Math::RiceMath::Conjunction::FFI;
use strict;
use warnings;
use FFI::Platypus 2.00;
use Carp qw(croak);
use Math::RiceMath::Conjunction::Error;
{

    package Math::RiceMath::Conjunction::FFI::Encounter;    ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( map { ( 'double' => $_ ) } qw(xm zm sxx sxz szz) );

    package Math::RiceMath::Conjunction::FFI::Encounter32;    ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( map { ( 'float' => $_ ) } qw(xm zm sxx sxz szz) );

    package Math::RiceMath::Conjunction::FFI::Principal;      ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( map { ( 'double' => $_ ) } qw(var_major var_minor angle) );

    package Math::RiceMath::Conjunction::FFI::Principal32;    ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( map { ( 'float' => $_ ) } qw(var_major var_minor angle) );

    package Math::RiceMath::Conjunction::FFI::Maximum;        ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( double => 'pc', double => 'k' );

    package Math::RiceMath::Conjunction::FFI::Maximum32;      ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( float => 'pc', float => 'k' );

    package Math::RiceMath::Conjunction::FFI::Pair;           ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( double => 'lo', double => 'hi' );

    package Math::RiceMath::Conjunction::FFI::Pair32;         ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( float => 'lo', float => 'hi' );

    package Math::RiceMath::Conjunction::FFI::State;          ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( 'double[3]' => 'r', 'double[3]' => 'v' );

    package Math::RiceMath::Conjunction::FFI::State32;        ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( 'float[3]' => 'r', 'float[3]' => 'v' );

    package Math::RiceMath::Conjunction::FFI::Cov3;           ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1(
        double => 'xx',
        double => 'xy',
        double => 'xz',
        double => 'yy',
        double => 'yz',
        double => 'zz'
    );

    package Math::RiceMath::Conjunction::FFI::Cov332;         ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1(
        float => 'xx',
        float => 'xy',
        float => 'xz',
        float => 'yy',
        float => 'yz',
        float => 'zz'
    );

    package Math::RiceMath::Conjunction::FFI::Approach;       ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( double => 't', double => 'miss', double => 'speed' );

    package Math::RiceMath::Conjunction::FFI::Approach32;     ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( float => 't', float => 'miss', float => 'speed' );

    package Math::RiceMath::Conjunction::FFI::Frame;          ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( 'double[3]' => 'x', 'double[3]' => 'y', 'double[3]' => 'z' );

    package Math::RiceMath::Conjunction::FFI::Frame32;        ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( 'float[3]' => 'x', 'float[3]' => 'y', 'float[3]' => 'z' );

    package Math::RiceMath::Conjunction::FFI::Vec3;           ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( double => 'x', double => 'y', double => 'z' );

    package Math::RiceMath::Conjunction::FFI::Vec332;         ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1( float => 'x', float => 'y', float => 'z' );

    package Math::RiceMath::Conjunction::FFI::Detail;         ## no critic (Modules::ProhibitMultiplePackages) -- C record layouts need separate classes.
    use FFI::Platypus::Record;
    record_layout_1(
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        double        => 'expected_value',
        double        => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason'
    );
}
my $ffi;

sub library {
    return $ffi if $ffi;
    my $path   = Math::RiceMath::Conjunction::library_path();
    my $loaded = FFI::Platypus->new( api => 2 );
    $loaded->lib($path);
    $ffi = $loaded;
    return $ffi;
}

my %fields = (
    Encounter => [qw(xm zm sxx sxz szz)],
    Principal => [qw(var_major var_minor angle)],
    Maximum   => [qw(pc k)],
    Pair      => [qw(lo hi)],
    State     => [qw(r v)],
    Cov3      => [qw(xx xy xz yy yz zz)],
    Approach  => [qw(t miss speed)],
    Frame     => [qw(x y z)],
    Vec3      => [qw(x y z)],
);
my %input_type = ( e => 'Encounter', map { $_ => 'State' } qw(s s1 s2) );
$input_type{$_} = 'Cov3' for qw(c c1 c2 c1_rtn c2_rtn);
$input_type{$_} = 'Vec3' for qw(dr dv axes);

sub input_record {
    my ( $class, $value, $type ) = @_;
    return $class->new( %{$value} )         if $type ne 'Vec3';
    croak 'A vector expects three elements' if ref $value ne 'ARRAY' || @{$value} != 3;
    my %vector;
    @vector{qw(x y z)} = @{$value};
    return $class->new(%vector);
}

sub wrapper {
    my ( $name, $c_name, $args, $result, $narrow ) = @_;
    my $scalar       = $narrow ? 'float' : 'double';
    my $suffix       = $narrow ? '32'    : q{};
    my $prefix       = __PACKAGE__ . '::';
    my @types        = map { $input_type{$_} } @{$args};
    my @classes      = map { $_ ? $prefix . $_ . $suffix : undef } @types;
    my $result_class = $result ? $prefix . $result . $suffix : undef;
    my $function;
    return sub {
        croak "$name expects " . scalar @{$args} . ' arguments' if @_ != @{$args};
        $function //= library()->function(
            $c_name,
            [   ( map { $_ ? "record($_)*" : $scalar } @classes ),
                $result_class ? "record($result_class)*" : "$scalar*",
                "record(${prefix}Detail)*"
            ],
            'sint32'
        );
        my @values = @_;
        for my $i ( 0 .. $#values ) {
            $values[$i] = input_record( $classes[$i], $values[$i], $types[$i] ) if $classes[$i];
        }
        my $detail = Math::RiceMath::Conjunction::FFI::Detail->new;
        my $out    = $result_class ? $result_class->new : 0;
        my $status = $function->call( @values, $result_class ? $out : \$out, $detail );
        Math::RiceMath::Conjunction::Error->from_detail($detail) if $status;
        return $out                                              if !$result_class;
        my @keys = @{ $fields{$result} };
        return [ map { $out->$_() } @keys ] if $result eq 'Vec3';
        return { map { $_ => $out->$_() } @keys };
    };
}
1;
__END__
=head1 NAME

Math::RiceMath::Conjunction::FFI - Internal C library loader and records

=head1 DESCRIPTION

Uses the native library discovery in Math::RiceMath::Conjunction.
Records follow the C header. Each call owns its output and error detail.

MIT OR Apache-2.0. Copyright Kevin J. Rice.

=cut

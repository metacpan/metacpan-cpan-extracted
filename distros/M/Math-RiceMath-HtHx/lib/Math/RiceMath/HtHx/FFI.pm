package Math::RiceMath::HtHx::FFI;
use 5.020;
use strict;
use warnings;
use Math::RiceMath::HtHx::Error;
my $ready;

# Records are laid out on first use, so the module compiles without FFI::Platypus.
sub _records {
    return if $ready++;
    require FFI::Platypus;
    FFI::Platypus->VERSION(2.00);
    require FFI::Platypus::Record;
    my %layout = (
        Detail => [
            qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
                double expected_value double found_value string(32) field string(128) reason)
        ],
        Pair     => [qw(double first double second)],
        Pair32   => [qw(float first float second)],
        Rating   => [qw(double duty double t_hot_out double t_cold_out)],
        Rating32 => [qw(float duty float t_hot_out float t_cold_out)],
        Peak     => [qw(double ntu double effectiveness)],
        Peak32   => [qw(float ntu float effectiveness)],
    );
    for my $name ( sort keys %layout ) {
        my $class = "Math::RiceMath::HtHx::FFI::$name";
        my $code  = eval "package $class; sub { FFI::Platypus::Record::record_layout_1(\@_) }";    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- The layout must run in the record package.
        $code->( @{ $layout{$name} } );
    }
    return;
}

sub load {
    require Math::RiceMath::HtHx;
    my $path = Math::RiceMath::HtHx::find_library();
    _records();
    my $ffi = FFI::Platypus->new( api => 2 );
    $ffi->lib($path);
    return $ffi;
}
1;
__END__
=head1 NAME

Math::RiceMath::HtHx::FFI - Internal C loader and caller-owned records

Loads the native library through the discovery functions in C<Math::RiceMath::HtHx>.
Records match the C header.

=cut

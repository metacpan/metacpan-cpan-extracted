package Math::RiceMath::Stability::FFI;
## no critic (Modules::ProhibitMultiplePackages) -- The header detail record stays with its internal loader.
package Math::RiceMath::Stability::FFI::Detail;
use 5.020;
use strict;
use warnings;
use FFI::Platypus::Record;
record_layout_1(
    qw(sint32 code uint32 set uint64 expected uint64 found uint64 index
        double expected_value double found_value),
    'string(32)'  => 'field',
    'string(128)' => 'reason'
);

package Math::RiceMath::Stability::FFI;
use FFI::Platypus 2.00;
use Math::RiceMath::Stability::Error;

sub library { return Math::RiceMath::Stability::library(); }

sub ffi {
    state $ffi = do {
        my $instance = FFI::Platypus->new( api => 2 );
        $instance->lib( library() );
        $instance->type( 'record(Math::RiceMath::Stability::FFI::Detail)*' => 'detail' );
        $instance;
    };
    return $ffi;
}

sub text { my ($text) = @_; $text =~ s/\x00.*\z//xms; return $text; }

sub failure {
    my ( $status, $detail ) = @_;
    my $kind = ffi()->function( 'rm_stability_error_kind', ['sint32'] => 'sint32' )->call($status);
    my $name
        = ffi()->function( 'rm_stability_error_kind_name', ['sint32'] => 'string' )->call($status);
    my @classes
        = qw(UnknownError InvalidInput NotFinite NotConverged NullPointer Panic UnknownError);
    my %fields = (
        status    => $status,
        kind      => $kind,
        kind_name => $name,
        field     => text( $detail->field ),
        reason    => text( $detail->reason ),
        position  => $status >= 256 ? int( $status / 256 ) - 1 : undef
    );
    my $bit = 1;
    for my $field (qw(expected found index expected_value found_value)) {
        $fields{$field} = $detail->$field() if $detail->set & $bit;
        $bit *= 2;
    }
    my $class = 'Math::RiceMath::Stability::Error::' . ( $classes[$kind] // 'UnknownError' );
    $class->throw( \%fields );
    return;
}

sub binding {
    my ( $name, $arguments, $pair, $type ) = @_;
    my @types = map {$type} @{$arguments};
    push @types, "$type*";
    push @types, "$type*" if $pair;
    push @types, 'detail';
    my $function = ffi()->function( $name, \@types => 'sint32' );
    return sub {
        die "Expected arguments: @{$arguments}\n" if @_ != @{$arguments};
        my $detail = Math::RiceMath::Stability::FFI::Detail->new;
        my ( $first, $other ) = ( 0, 0 );
        my $status = $function->call( @_, \$first, ( $pair ? ( \$other ) : () ), $detail );
        failure( $status, $detail ) if $status;
        return $pair ? { k => $first, m => $other } : $first;
    };
}
1;
__END__
=head1 NAME

Math::RiceMath::Stability::FFI - Internal RiceMath loader and C detail record

=head1 DESCRIPTION

Uses the lazy native library discovery in Math::RiceMath::Stability.
Each call owns its detail record. Pair results use the header's two output pointers.

=cut

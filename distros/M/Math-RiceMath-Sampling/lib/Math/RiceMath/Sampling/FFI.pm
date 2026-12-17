package Math::RiceMath::Sampling::FFI::Detail;    ## no critic (Modules::RequireFilenameMatchesPackage) -- internal helper class of this file

use 5.020;
use strict;
use warnings;

# rm_sampling_error_detail, 208 bytes: a zeroed buffer with the C field order and types.
my $LAYOUT = 'l L Q Q Q d d Z32 Z128';
my @FIELDS = qw(code set expected found index expected_value found_value field reason);

sub new { my ($class) = @_; my $bytes = "\0" x 208; return bless \$bytes, $class }

sub pointer { my ($self) = @_; return Math::RiceMath::Sampling::FFI::buffer_pointer( ${$self} ) }

for my $position ( 0 .. $#FIELDS ) {
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- builds the accessors from one list
    *{ __PACKAGE__ . "::$FIELDS[$position]" }
        = sub { my ($self) = @_; return ( unpack $LAYOUT, ${$self} )[$position] };
}

package Math::RiceMath::Sampling::FFI;    ## no critic (Modules::ProhibitMultiplePackages) -- the detail buffer class sits beside its only user

use Math::RiceMath::Sampling::Error   ();
use Math::RiceMath::Sampling::Library ();

our $VERSION = 'v0.1.2';

# Loaded when this module runs, not when it compiles: a syntax check needs no FFI::Platypus.
require FFI::Platypus;
require FFI::Platypus::Buffer;
FFI::Platypus->VERSION(2.00);

sub buffer_pointer {    ## no critic (Subroutines::RequireArgUnpacking) -- needs the caller's own scalar, not a copy
    return ( FFI::Platypus::Buffer::scalar_to_buffer( $_[0] ) )[0];
}

my $ffi = FFI::Platypus->new( api => 2, lib => [ Math::RiceMath::Sampling::Library::find() ] );
$ffi->type( '(opaque)->uint64' => 'next_u64' );
my $kind_of      = $ffi->function( rm_sampling_error_kind      => ['sint32'] => 'sint32' );
my $kind_name_of = $ffi->function( rm_sampling_error_kind_name => ['sint32'] => 'string' );

sub function {
    my ( $name, $types ) = @_;
    return $ffi->function( $name => [ @{$types}, 'opaque' ] => 'sint32' );
}
sub callback  { my ($code) = @_; return $ffi->closure($code) }
sub kind      { my ($code) = @_; return $kind_of->call($code) }
sub kind_name { my ($code) = @_; return $kind_name_of->call($code) }

1;

__END__

=head1 NAME

Math::RiceMath::Sampling::FFI - Internal: finds the C library (see Math::RiceMath::Sampling::Library) and binds it

=cut

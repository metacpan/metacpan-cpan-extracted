package Math::RiceMath::PhysStats::FFI;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::PhysStats::Error;
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(ffi library_path check);

my $ERROR = 'Math::RiceMath::PhysStats::Error';
my %CLASS = ( 1 => 'InvalidInput', 2 => 'NoValue', 3 => 'NullPointer', 4 => 'Panic' );
my %NUMBER
    = ( 1 => 'expected', 2 => 'found', 4 => 'index', 8 => 'expected_value', 16 => 'found_value' );
my $FFI;

sub library_path {
    require Math::RiceMath::PhysStats;
    return Math::RiceMath::PhysStats::library_path();
}

sub ffi {
    return $FFI if $FFI;
    my $path = library_path();
    require FFI::Platypus;
    FFI::Platypus->VERSION('2.00');
    require FFI::Platypus::Record;
    FFI::Platypus::Record::record_layout_1(
        sint32        => 'code',
        uint32        => 'set',
        uint64        => 'expected',
        uint64        => 'found',
        uint64        => 'index',
        double        => 'expected_value',
        double        => 'found_value',
        'string(32)'  => 'field',
        'string(128)' => 'reason',
    );
    return $FFI = FFI::Platypus->new( api => 2, lib => $path );
}

sub check {
    my ( $status, $detail ) = @_;
    return 1 if $status == 0;
    my $kind  = $status & 255;
    my $class = "${ERROR}::" . ( $CLASS{$kind} || 'UnknownError' );
    my $namer = ffi()->function( rm_physstats_error_kind_name => ['sint32'] => 'string' );
    my %extra;
    for my $bit ( grep { $detail->set & $_ } keys %NUMBER ) {
        my $accessor = $NUMBER{$bit};
        $extra{$accessor} = $detail->$accessor;
    }
    my $name = $namer->call($status);
    my $slot = $status >> 8;
    return $class->throw(
        status    => $status,
        kind      => $kind,
        kind_name => $name,
        field     => $detail->field  =~ s/\0.*\z//xmsr,
        reason    => $detail->reason =~ s/\0.*\z//xmsr,
        position  => $slot ? $slot - 1 : undef,
        %extra,
    );
}
1;
__END__

=head1 NAME

Math::RiceMath::PhysStats::FFI - Internal FFI::Platypus plumbing of Math::RiceMath::PhysStats

=head1 DESCRIPTION

C<library_path> uses the discovery rules in L<Math::RiceMath::PhysStats>.
Missing libraries throw C<Math::RiceMath::PhysStats::Error::LibraryNotFound>.
C<ffi> gives the shared FFI::Platypus object; C<check> throws for non-zero status.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut

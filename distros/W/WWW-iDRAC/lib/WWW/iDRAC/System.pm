package WWW::iDRAC::System;

# ABSTRACT: Inventory and state of the server behind an iDRAC

use Moo;
use WWW::iDRAC::Util qw( health_of number state_of text );
use namespace::autoclean;

our $VERSION = '0.001';

sub area { 'system' }

with 'WWW::iDRAC::Role::Capability';


sub info {
  my ( $self ) = @_;
  return $self->info_from( $self->resource( Systems => 'info' ) );
}

sub info_from {
  my ( $class, $doc ) = @_;
  my $cpu    = ref $doc->{ProcessorSummary} eq 'HASH' ? $doc->{ProcessorSummary} : {};
  my $memory = ref $doc->{MemorySummary} eq 'HASH'    ? $doc->{MemorySummary}    : {};
  return {
    manufacturer => text( $doc->{Manufacturer} ),
    model        => text( $doc->{Model} ),
    service_tag  => text( $doc->{SKU} ),
    serial       => text( $doc->{SerialNumber} ),
    uuid         => text( $doc->{UUID} ),
    asset_tag    => text( $doc->{AssetTag} ),
    hostname     => text( $doc->{HostName} ),
    bios_version => text( $doc->{BiosVersion} ),
    power_state  => state_of( $doc->{PowerState} ),
    health       => health_of( $doc->{Status} ),
    cpu_count    => number( $cpu->{Count} ),
    cpu_model    => text( $cpu->{Model} ),
    memory_gib   => number( $memory->{TotalSystemMemoryGiB} )
  };
}


sub _parts {
  my ( $self, $key, $method ) = @_;
  my $path = $self->linked_path( $self->resource( Systems => $method ), $key, $method );
  return $self->fetch_members( $path, $method );
}

sub processors {
  my ( $self ) = @_;
  return [ map { $self->processor_from($_) } $self->_parts( Processors => 'processors' ) ];
}

sub processor_from {
  my ( $class, $doc ) = @_;
  return {
    name      => text( $doc->{Socket} ) // text( $doc->{Name} ) // text( $doc->{Id} ),
    model     => text( $doc->{Model} ),
    cores     => number( $doc->{TotalCores} ),
    threads   => number( $doc->{TotalThreads} ),
    speed_mhz => number( $doc->{MaxSpeedMHz} ),
    health    => health_of( $doc->{Status} )
  };
}


sub memory {
  my ( $self ) = @_;
  return [ map { $self->memory_from($_) } $self->_parts( Memory => 'memory' ) ];
}

sub memory_from {
  my ( $class, $doc ) = @_;
  return {
    name         => text( $doc->{DeviceLocator} ) // text( $doc->{Name} ) // text( $doc->{Id} ),
    size_mib     => number( $doc->{CapacityMiB} ),
    type         => text( $doc->{MemoryDeviceType} ),
    speed_mhz    => number( $doc->{OperatingSpeedMhz} ),
    manufacturer => text( $doc->{Manufacturer} ),
    part_number  => text( $doc->{PartNumber} ),
    serial       => text( $doc->{SerialNumber} ),
    health       => health_of( $doc->{Status} )
  };
}


sub nics {
  my ( $self ) = @_;
  return [ map { $self->nic_from($_) } $self->_parts( EthernetInterfaces => 'nics' ) ];
}

sub nic_from {
  my ( $class, $doc ) = @_;
  my $link = text( $doc->{LinkStatus} );
  return {
    name       => text( $doc->{Id} ) // text( $doc->{Name} ),
    mac        => text( $doc->{MACAddress} ) // text( $doc->{PermanentMACAddress} ),
    speed_mbps => number( $doc->{SpeedMbps} ),
    link_up    => defined $link ? ( $link eq 'LinkUp' ? 1 : 0 ) : undef,
    health     => health_of( $doc->{Status} )
  };
}


sub probe_info       { $_[0]->resource( Systems => 'info' ) }
sub probe_processors { $_[0]->linked_document( $_[0]->resource( Systems => 'processors' ), Processors => 'processors' ) }
sub probe_memory     { $_[0]->linked_document( $_[0]->resource( Systems => 'memory' ), Memory => 'memory' ) }
sub probe_nics       { $_[0]->linked_document( $_[0]->resource( Systems => 'nics' ), EthernetInterfaces => 'nics' ) }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::System - Inventory and state of the server behind an iDRAC

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $info = $idrac->system->info;
    print $info->{model}, ' ', $info->{service_tag}, "\n";

    print $_->{name}, ': ', $_->{size_mib}, "\n" for @{ $idrac->system->memory };

=head1 DESCRIPTION

What the server is made of. Every method returns hashes with the keys named
below; a key the controller has nothing for is there and C<undef>.

=head2 info

C<manufacturer>, C<model>, C<service_tag>, C<serial>, C<uuid>, C<asset_tag>,
C<hostname>, C<bios_version>, C<power_state>, C<health>, C<cpu_count>,
C<cpu_model>, C<memory_gib>.

=head2 info_from

    my $info = WWW::iDRAC::System->info_from($system_document);

The translation behind L</info>, without I/O. The same exists for the other
methods as L</processor_from>, L</memory_from> and L</nic_from>.

=head2 processors

One hash per processor: C<name>, C<model>, C<cores>, C<threads>,
C<speed_mhz>, C<health>.

=head2 processor_from

Turns one processor document into the hash of L</processors>, without I/O.

=head2 memory

One hash per memory module: C<name>, C<size_mib>, C<type>, C<speed_mhz>,
C<manufacturer>, C<part_number>, C<serial>, C<health>.

=head2 memory_from

Turns one memory module document into the hash of L</memory>, without I/O.

=head2 nics

One hash per network interface of the server: C<name>, C<mac>,
C<speed_mbps>, C<link_up>, C<health>.

=head2 nic_from

Turns one Ethernet interface document into the hash of L</nics>, without I/O.

=head2 probe_info

Reads the system resource behind L</info>.

=head2 probe_processors

Reads the processor collection that the system links to, as L</processors> does.

=head2 probe_memory

Reads the memory collection that the system links to, as L</memory> does.

=head2 probe_nics

Reads the Ethernet interface collection that the system links to, as L</nics> does.

What L<WWW::iDRAC::Role::Area/supports> asks.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut

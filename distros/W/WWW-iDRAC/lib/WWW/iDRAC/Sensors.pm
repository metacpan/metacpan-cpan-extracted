package WWW::iDRAC::Sensors;

# ABSTRACT: Temperatures, fans, voltages and power supplies of a server

use Moo;
use WWW::iDRAC::Util qw( health_of list_of number text );
use namespace::autoclean;

our $VERSION = '0.001';

sub area { 'sensors' }

with 'WWW::iDRAC::Role::Capability';


sub _document {
  my ( $self, $key, $method ) = @_;
  return $self->linked_document( $self->resource( Chassis => $method ), $key, $method );
}

sub temperatures {
  my ( $self ) = @_;
  return [ map { $self->temperature_from($_) } list_of( $self->_document( Thermal => 'temperatures' )->{Temperatures} ) ];
}

sub temperature_from {
  my ( $class, $doc ) = @_;
  return {
    name           => text( $doc->{Name} ),
    celsius        => number( $doc->{ReadingCelsius} ),
    upper_warning  => number( $doc->{UpperThresholdNonCritical} ),
    upper_critical => number( $doc->{UpperThresholdCritical} ),
    lower_warning  => number( $doc->{LowerThresholdNonCritical} ),
    lower_critical => number( $doc->{LowerThresholdCritical} ),
    health         => health_of( $doc->{Status} )
  };
}


sub fans {
  my ( $self ) = @_;
  return [ map { $self->fan_from($_) } list_of( $self->_document( Thermal => 'fans' )->{Fans} ) ];
}

sub fan_from {
  my ( $class, $doc ) = @_;
  return {
    name    => text( $doc->{FanName} ) // text( $doc->{Name} ),
    reading => number( $doc->{Reading} ),
    units   => text( $doc->{ReadingUnits} ),
    health  => health_of( $doc->{Status} )
  };
}


sub voltages {
  my ( $self ) = @_;
  return [ map { $self->voltage_from($_) } list_of( $self->_document( Power => 'voltages' )->{Voltages} ) ];
}

sub voltage_from {
  my ( $class, $doc ) = @_;
  return {
    name   => text( $doc->{Name} ),
    volts  => number( $doc->{ReadingVolts} ),
    health => health_of( $doc->{Status} )
  };
}


sub power_supplies {
  my ( $self ) = @_;
  return [ map { $self->power_supply_from($_) } list_of( $self->_document( Power => 'power_supplies' )->{PowerSupplies} ) ];
}

sub power_supply_from {
  my ( $class, $doc ) = @_;
  # an iDRAC 7 says what a supply can deliver only per input range
  my ( $largest ) = sort { $b <=> $a } grep { defined } map { number( $_->{OutputWattage} ) } list_of( $doc->{InputRanges} );
  return {
    name           => text( $doc->{Name} ),
    model          => text( $doc->{Model} ),
    serial         => text( $doc->{SerialNumber} ),
    firmware       => text( $doc->{FirmwareVersion} ),
    capacity_watts => number( $doc->{PowerCapacityWatts} ) // $largest,
    input_volts    => number( $doc->{LineInputVoltage} ),
    output_watts   => number( $doc->{LastPowerOutputWatts} ) // number( $doc->{PowerOutputWatts} ),
    health         => health_of( $doc->{Status} )
  };
}


sub probe_temperatures   { $_[0]->_document( Thermal => 'temperatures' ) }
sub probe_fans           { $_[0]->_document( Thermal => 'fans' ) }
sub probe_voltages       { $_[0]->_document( Power   => 'voltages' ) }
sub probe_power_supplies { $_[0]->_document( Power   => 'power_supplies' ) }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Sensors - Temperatures, fans, voltages and power supplies of a server

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    for my $t ( @{ $idrac->sensors->temperatures } ) {
      next unless defined $t->{celsius};
      print $t->{name}, ': ', $t->{celsius}, "\n";
    }

=head1 DESCRIPTION

What the chassis measures. A sensor the controller lists without a reading,
an empty socket for example, is listed here too, with the reading C<undef>.

=head2 temperatures

One hash per sensor: C<name>, C<celsius>, C<upper_warning>,
C<upper_critical>, C<lower_warning>, C<lower_critical>, C<health>.

=head2 temperature_from

    my $t = WWW::iDRAC::Sensors->temperature_from($entry);

The translation of one entry, without I/O. The same exists as L</fan_from>,
L</voltage_from> and L</power_supply_from>.

=head2 fans

One hash per fan: C<name>, C<reading>, C<units> (C<RPM> or C<Percent>),
C<health>.

=head2 fan_from

Turns one fan entry of the thermal document into the hash of L</fans>, without I/O.

=head2 voltages

One hash per voltage sensor: C<name>, C<volts>, C<health>.

=head2 voltage_from

Turns one voltage entry of the power document into the hash of L</voltages>, without I/O.

=head2 power_supplies

One hash per power supply: C<name>, C<model>, C<serial>, C<firmware>,
C<capacity_watts>, C<input_volts>, C<output_watts>, C<health>.

=head2 power_supply_from

Turns one power supply entry of the power document into the hash of L</power_supplies>, without I/O.

=head2 probe_temperatures

Reads the thermal document behind L</temperatures>.

=head2 probe_fans

Reads the thermal document behind L</fans>.

=head2 probe_voltages

Reads the power document behind L</voltages>.

=head2 probe_power_supplies

Reads the power document behind L</power_supplies>.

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

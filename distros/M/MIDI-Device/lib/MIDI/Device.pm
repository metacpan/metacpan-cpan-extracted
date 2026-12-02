package MIDI::Device;
our $AUTHORITY = 'cpan:GENE';

# ABSTRACT: MIDI device metadata

our $VERSION = '0.0305';

use Moo;
use strictures 2;
use Carp qw(croak);
# use Data::Dumper::Compact qw(ddc);
use File::ShareDir qw(dist_dir);
use File::Spec ();
use YAML::XS qw(LoadFile);
use namespace::clean;


has name => (
    is       => 'ro',
    required => 1,
);


has module => (
    is       => 'ro',
    default  => 'MIDI::Device',
    required => 1,
);


has shared => (
    is => 'lazy',
);
sub _build_shared {
    my ($self) = @_;
    my $shared = eval { dist_dir($self->module) } || './share/';
    croak "File $shared doesn't exist: $!" unless -e $shared;
    return $shared;
}

has _device => (
    is      => 'rw',
    default => sub { {} },
);


sub cc {
    my ($self) = @_;
    my $cc = $self->_device->{control_change} || [];
    return $cc;
}


sub manufacturer {
    my ($self) = @_;
    return $self->_device->{manufacturer};
}


sub BUILD {
    my ($self) = @_;
    return unless $self->name;

    my $file = File::Spec->catfile($self->shared, $self->name . '.yml');
    croak "File $file doesn't exist: $!" unless -e $file;

    $self->_device(LoadFile($file));
}


sub note_on {
    my ($self) = @_;
    return $self->_device->{note_on};
}


sub pitch_bend {
    my ($self) = @_;
    return $self->_device->{pitch_wheel_change};
}


sub port_in {
    my ($self) = @_;
    return $self->_device->{port}{in};
}


sub port_out {
    my ($self) = @_;
    return $self->_device->{port}{out};
}


sub find {
    my ($self, $key, $value) = @_;
    return unless exists $self->_device->{$key};
    my @found;
    for my $i (@{ $self->_device->{$key} }) {
        push @found, $i if $i->{note} =~ /\Q$value\E/i;
    }
    return \@found;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MIDI::Device - MIDI device metadata

=head1 VERSION

version 0.0305

=head1 SYNOPSIS

  use MIDI::Device ();

  my $device = MIDI::Device->new(name => 'midi-device-name'); # e.g. 'hpd-15'
  print 'Device: ', join(", ", $device->name, $device->manufacturer), "\n";

  my $ccs = $device->cc; # [{ number => 1, name => 'Modulation' }, ...]

  my $found = $device->find('control_change', 'pan'); # [{ note => "Panpot (PAN knob)", number => 10 }]

=head1 DESCRIPTION

This module contains device metadata and is a point of reference for
other C<MIDI::Device::*> modules. Currently, this can have any of the
following:

  name
  manufacturer
  port
  note_on
  control_change
  program_change
  pitch_wheel_change
  key_after_touch

=head1 EXTENDING

Make a L<YAML> file named for the device (preferably in lower-case).
Save it in the distribution F<share> directory. Make a package to
instantiate the device object.

YAML file F<share/my-device.yml>:

  name: "My Device"
  manufacturer: "My Company, Inc."
  port:
      in: "My MIDI Port In"  # "generic" for a non-class-compliant device
      out: "My MIDI Port Out"
  control_change:
    - number: 0
      note: "Bank Select"
    - number: 32
      note: "Bank Select"
    ...

Perl module F<lib/MIDI/Device/My_Device.pm>:

  package MIDI::Device::My_Device;

  # ABSTRACT: My Device MIDI device metadata

  our $VERSION = '0.0100';

  use Moo;
  extends 'MIDI::Device';

  =encoding utf8

  =head1 SYNOPSIS

    use MIDI::Device::My_Device ();
    my $device = MIDI::Device::My_Device->new;
    print "Device: ", join(", ", $device->name, $device->manufacturer), "\n";
    my $ccs = $device->cc; # [ { number => 0, note => 'Bank Select' }, ... ]

  =head1 DESCRIPTION

  My device metadata.

  =cut

  =head1 ATTRIBUTES

  =head2 module

  The name of this module: C<'MIDI::Device::My_Device'>.

  =cut

  has module => (
      is      => 'ro',
      default => 'MIDI::Device::My_Device',
  );

  =head2 name

  Device name: C<my_device>

  =cut

  has name => (
      is      => 'ro',
      default => 'my_device',
  );

  =head1 METHODS

  =head2 new

    $device = MIDI::Device::My_Device->new;

  Return a new C<MIDI::Device::My_Device> object.

  =cut

  1;

=head1 ATTRIBUTES

=head2 name

  $name = $device->name;

Name of the device

Known device names:

  ez-ag           # Yamaha
  hpd-15          # Roland
  kaoss-pad-v     # Korg
  microkorg       # Korg
  midi-rock-stone # MIDI Rock
  se-02           # Roland
  sh-4d           # Roland
  volca-drum      # Korg

=head2 module

  $module = $device->module;

Name of the module. This is the name of a subclass, like
C<'MIDI::Device::DX7'>.

Default: C<MIDI::Device>

=head2 shared

  $shared = $device->shared;

Name of the device shared directory

=head1 METHODS

=head2 cc

  $ccs = $device->cc;

List of control change numbers and notes.

List entries are typically of the form:

  { number => 1, note => 'Modulation' }

But these can also contain control value attributes:

  { number => 42, note => 'Switch', off => 0, on => 127 }

=head2 manufacturer

  $manufacturer = $device->manufacturer;

Manufacturer of the device

=head2 new

  $device = MIDI::Device->new(name => $port_name)

Return a new C<MIDI::Device> object given a port B<name> of an available
MIDI device on the system.

=for Pod::Coverage BUILD

=head2 note_on

  $note_on = $device->note_on;

The C<note_on> section of the device

=head2 pitch_bend

  $pitch_bend = $device->pitch_bend;

The C<pitch_wheel_change> section of the device.

=head2 port_in

  $port_in = $device->port_in;

Input port name of the device

=head2 port_out

  $port_out = $device->port_out;

Output port name of the device

=head2 find

  $found = $device->find('control_change', 'pan');

Search the device for an item.

=head1 SEE ALSO

L<MIDI::Device::DX7> :)

L<File::ShareDir>

L<File::Spec>

L<YAML::XS>

=head1 AUTHOR

Gene Boggs <gene.boggs@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Gene Boggs.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut

# AgilentN1996A.pm
# Perl module to control a Agilent N1996A.pm Spectrum Analyser using SCPI over TCPIP
#
# Author: Mike McCauley (mikem@airspayce.com),
# Copyright (C) AirSpayce Pty Ltd
# $Id: $

package Device::GPIB::Agilent::AgilentN1996A;
@ISA = qw(Device::GPIB::SCPI);
use Device::GPIB::SCPI;
use strict;

sub new($$$)
{
    my ($class, $device, $address) = @_;

    my $self = $class->SUPER::new($device, $address);

    if ($self->idn() !~ /^Agilent Technologies, N1996A/)
    {
	warn "Not a Agilent N1996A at $self->{Device}->{Port} $self->{Address}: $self->{Id}";
	return;
    }
    return $self
}

# Wait until complete
sub screendump($$)
{
    my ($self, $filename) = @_;

    my $temp_file_name = 'e:temp_screen.png';
    $self->mmem_stor_scr($temp_file_name);
    if ($self->opcQ(12000) != 1) # Takes about 10 secs to complete
    {
        die ":MMEMory:STORe:SCReen did not complete. Is the required external storage plugged in?\n";
    }
    #$self->mmem_cat('E:');
    my $data = $self-> mmem_data($temp_file_name);
    open(my $fh, '>:raw', $filename) 
	or die "Could not open file '$filename': $!";
    print {$fh} $data;
    close($fh) or die "Could not close '$filename': $!";
    $self->mmem_del($temp_file_name);
}

1;

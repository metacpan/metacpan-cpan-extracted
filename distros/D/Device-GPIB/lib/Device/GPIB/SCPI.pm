# SCPI.pm
# Support for SCPI commands
# Standard Commands For Programmable Instruments
# https://en.wikipedia.org/wiki/Standard_Commands_for_Programmable_Instruments
# https://www.ivifoundation.org/downloads/SCPI/scpi-99.pdf
#
# These commands are mandatory:
#
# *CLS *ESE *ESE? *ESR? *IDN? *OPC *OPC? *RST *SRE *SRE? *STB? *TST? *WAI
#
# These are optional:
# *AAD *CAL? *DDT *DDT? *DLF *DMC *EMC *EMC? *GMC? *IST? *LMC? *LRN? *OPT? *PCB *PMC
# *PRE *PRE? *PSC *PSC? *PUD *PUD? *RCL *RDT *RDT? *SAV *TRG *RMC *SDS

package Device::GPIB::SCPI;
@ISA = qw(Device::GPIB::Generic);
use Device::GPIB::Generic;
use strict;

sub new($$$)
{
    my ($class, $device, $address) = @_;
    
    my $self = {};
    bless $self, $class;

    $self->{Device} = $device;
    $self->{Address} = $address;
    
    return $self;
}

# Clear Status
# This command clears all status data structures in a device. 
sub cls($)
{
    my ($self) = @_;
    return $self->send("*CLS");
}

# Set the number status enable registers bitmask
sub ese($)
{
    my ($self, $mask) = @_;
    $mask = int($mask);
    return $self->send("*ESE $mask");
}

# Query the status enable register
sub eseQ($)
{
    my ($self) = @_;
    return $self->sendAndRead("*ESE?");
}

# Set the service request enable register
sub sre($)
{
    my ($self, $mask) = @_;
    $mask = int($mask);
    return $self->send("*SRE $mask");
}

# Query the service request enable register
sub sreQ($)
{
    my ($self) = @_;
    return $self->sendAndRead("*SRE?");
}

# Read ststus byte
sub stbQ($)
{
    my ($self) = @_;
    return $self->sendAndRead("*STB?");
}

# Reset
sub rst($)
{
    my ($self) = @_;
    $self->{Id} = $self->send("*RST");
}

# Operation Complete Sequential
# Essentially waits for the previous command(s) to complete
# Caution: may need to set timeout long enough for it to complete
# If timeout is specified, it wil be used as the temporary timout
# for the wait
sub opcQ($$)
{
    my ($self, $timeout) = @_;

    my $original_timeout = $self->{Device}->{ReadCharTimeout};
    $self->{Device}->{ReadCharTimeout} = $timeout if ($timeout);
    my $result = $self->sendAndRead("*OPC?");
    $self->{Device}->{ReadCharTimeout} = $original_timeout if ($timeout);
    return $result eq '+1';
}

# Self Test query
sub tstQ($)
{
    my ($self) = @_;
    my $result = $self->sendAndRead("*TST?");
    return $result eq '+1';
}

# Wait command
# After executing *WAI the device must execute no further commands or queries
# until the No Operation Pending flag is TRUE, or receipt of a dcas message, or a power on
sub wai($)
{
    my ($self) = @_;
    my $result = $self->send("*WAI");
}

sub idn($)
{
    my ($self) = @_;
    $self->{Id} = $self->sendAndRead("*IDN?");
    if (!$self->{Id})
    {
	warn "No SCPI device at address $self->{Address}";
	return;
    }
    return $self->{Id};
}

# Initiate a trigger
sub trg($)
{
    my ($self) = @_;
    my $result = $self->send("*TRG");
}

#####################################################3
# Optional, not required SCPI commands, may not be implemented on your instrument
#####################################################3

# Return a quoted, comma separated list of options, available at the time of the installed
# firmware release
sub optQ($)
{
    my ($self) = @_;
    my $result = $self->sendAndRead("*OPT?");
}

sub sav($$)
{
    my ($self, $register) = @_;
    my $result = $self->send("*SAV $register");
    return $result;
}

sub rcl($$)
{
    my ($self, $register) = @_;
    my $result = $self->send("*RCL $register");
    return $result;
}

# power-on state clear
sub psc($$)
{
    my ($self, $state) = @_;
    my $state = $state ? '1' : '0';
    my $result = $self->send("*PSC $state");
}

sub pscQ($)
{
    my ($self) = @_;
    my $result = $self->sendAndRead("*PSC?");
}

# Gets all the current errors from the error queue
# in an array, one entry per error.
sub syst_err_all($)
{
    my ($self) = @_;
    my @errors;

    while (1)
    {
	my $err = $self->syst_err_next();
	if (!defined $err)
	{
	    die "no reply from syst_err_next\n";
	}
	elsif ($err eq '+0,"No error"')
	{
	    return @errors;
	}
	else
	{
	    push(@errors, $err);
	}
    }
}

# Gets the next error from the error queue
# returns undef if there was no reply
sub syst_err_next($)
{
    my ($self) = @_;
    my $err = $self->sendAndRead("SYST:ERR:NEXT?");
    return $err;
}

# get catalog of mass memory
# The CATalog command is query-only and returns information on the current contents and
# state of the mass storage media. Upon a CATalog? query, the instrument shall read the
# specified mass memory device and returns its directory information in the following format:
#    <numeric_value>,<numeric_value> {,<file_entry>}
# Each file entry is:
# <file_name>,<file_type>,<file_size>
# on the N1996A, there are additional file_entries and no file_type (at least for screen dumps)
sub mmem_cat($)
{
    my ($self, $msus) = @_;

    my $catalog = $self->sendAndRead(":MMEM:CAT? '$msus'");
}

# Save a screen shot to mass storage
# YOU MUST HAVE EXTERNAL STORAGE (SUCH AS USB DRIVE) CONNECTED
sub mmem_stor_scr($$)
{
    my ($self, $filename) = @_;

    my $result = $self->send(":MMEMory:STORe:SCReen '$filename'");
    return $result;
}

# Read a 488.2 block format binary file from mass memory
# Format is #<n>,<m1....mn>bytes
sub mmem_data($$)
{
    my ($self, $filename) = @_;

    my $result = $self->send(":MMEMory:DATA? '$filename'");
    my $data = $self->{Device}->read_block();
    return $data;
}

sub mmem_del($$)
{
    my ($self, $filename) = @_;
    my $result = $self->send(":MMEMory:DEL '$filename'");
    return $result;
}

1;

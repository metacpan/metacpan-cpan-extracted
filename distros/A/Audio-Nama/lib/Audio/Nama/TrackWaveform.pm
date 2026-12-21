package Audio::Nama::TrackWaveform;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use Role::Tiny;

sub waveform ($self) {
	Audio::Nama::Waveform->new( 	project => $self->project, 
						wav     => $self->current_wav,
						start   => $self->startpoint,
						end     => $self->endpoint,
						track	=> $self,
	);
}


1 # obligatory
	
__END__
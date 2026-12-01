package Test::FakeMidiOut;

# Stand-in for MIDI::RtMidi::FFI::Device::Out that records messages
# instead of opening a real MIDI port.

use v5.40;
use parent -norequire, 'MIDI::RtMidi::FFI::Device::Out';

sub new ($class) {
    return bless { calls => [] }, $class;
}

for my $method (qw(clock panic note_on note_off program_change)) {
    no strict 'refs';
    *{ __PACKAGE__ . "::$method" } = sub ($self, @args) {
        push $self->{calls}->@*, [ $method, @args ];
        return;
    };
}

sub calls ($self) { return $self->{calls} }

sub count ($self, $method) {
    return scalar grep { $_->[0] eq $method } $self->{calls}->@*;
}

# the real destructor would free an rtmidi handle we never made
sub DESTROY {}

1;
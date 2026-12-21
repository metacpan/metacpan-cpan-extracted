package Audio::Nama::RtMidiTrackNullOut;

use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

sub new { bless {}, shift }
sub send_event {}
sub close_port {}
sub open_virtual_port {}

1;
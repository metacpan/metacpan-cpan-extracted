package Audio::Nama::TrackLatency;
use Role::Tiny;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use Audio::Nama::Globals qw($setup);

sub latency_offset ($track) {
	no warnings 'uninitialized';
	$setup->{latency}->{sibling}->{$track->name} 
		- $setup->{latency}->{track}->{$track->name}->{total};
}

sub capture_latency ($track) {
	my $io = $track->input_object;
	return $io->capture_latency if $io isa 'Audio::Nama::IO';
}
sub playback_latency ($track) {
	my $io = $track->input_object;
	return $io->playback_latency if $io isa 'Audio::Nama::IO';
}
sub sibling_latency ($track) {
	$setup->{latency}->{sibling}->{$track->name}
}
sub sibling_count ($track) {
	$setup->{latency}->{sibling_count}->{$track->name}
}

1;
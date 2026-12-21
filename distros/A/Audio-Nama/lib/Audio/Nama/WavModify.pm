package Audio::Nama::WavModify;
use Role::Tiny;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;

sub normalize ($track) {
	if (! $track->candidate_play){
		Audio::Nama::throw($track->name, ": You must set track to PLAY before normalizing, skipping.\n");
		return;
	} 
	# track version will exist if PLAY status
	my $cmd = 'ecanormalize ';
	$cmd .= $track->full_path;
	Audio::Nama::notify("executing: $cmd\n");
	system $cmd;
}
sub fixdc ($track) {
	if (! $track->candidate_play){
		Audio::Nama::throw($track->name, ": You must set track to PLAY before fixing dc level, skipping.\n");
		return;
	} 

	my $cmd = 'ecafixdc ';
	$cmd .= $track->full_path;
	Audio::Nama::notify("executing: $cmd\n");
	system $cmd;
}
1;
package Audio::Nama::StatusSnapshot;

use Role::Tiny;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
{
package Audio::Nama;

	# these track fields will be inspected
	
	my @relevant_track_fields = qw(
		name
		n
		input_channels
		group 
		playat
		region_start	
		region_end
		looping
		source_id
		source_type
		send_id
		send_type
		candidate_rw
		current_version
 );
	my @relevant_bus_fields = qw(
		name
		version
		send_type
		send_id
		engine_group
		class
	);
sub status_snapshot {

	#
	# hashref output for detecting if we need to reconfigure engine
	# compared as YAML strings


	# %status_snaphot indicates Nama's internal
	# state. It consists of 
	# - the values of selected global variables
	# - selected field values of each track
	
	my %snapshot = ( project 		=> 	$project->{name},
					 mastering_mode => $mode->mastering,
					 preview        => $mode->{preview},
					 doodle			=> $mode->{doodle},
					 jack_running	=> jackd_running(),
					 tracks			=> [],
					 buses			=> [], );
	map { push $snapshot{tracks}->@*, $_->snapshot(\@relevant_track_fields) }
	grep{ ! $_->candidate_off } grep { $_->group ne 'Temp' } Audio::Nama::all_tracks();
	for my $bus (sort { $a->name cmp $b->name } Audio::Nama::Bus::all()){
		my %bus_snapshot = map { $_ => $bus->$_ } @relevant_bus_fields;
		push $snapshot{buses}->@*, \%bus_snapshot;
	}
	\%snapshot;
}
sub status_snapshot_string { 
	my $json = json_out(status_snapshot());
	$json =~ s/: "(\d+)"/: $1/g; 
	$json
}
}
	
1;
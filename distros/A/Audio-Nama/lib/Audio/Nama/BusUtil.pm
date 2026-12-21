{
package Audio::Nama::BusUtil;
use Role::Tiny;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use Audio::Nama::Globals qw(%tn %bn);

sub version_has_edits { 
	my ($track) = @_;
	grep
		{ 		$_->host_track eq $track->name
     		and $_->host_version == $track->playback_version
		} values %Audio::Nama::Edit::by_name;
}	
sub bus_tree ($track) { # for solo function to work in sub buses
	my $mix = $track->group;
	return if $mix eq 'Main';
	($mix, $tn{$mix}->bus_tree);
}

sub activate_bus ($track) {
	 Audio::Nama::add_bus($track->name) unless $track->is_system_track;
}
sub is_mixer ($track) {
	my $type = $track->{source_type};
	return unless defined $type and $type eq 'bus';
	my $id = $track->{source_id};
	my $bus = $bn{$id};
	$bus	
}
}
1;
{
package Audio::Nama::TrackRegion;
use Role::Tiny;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use Audio::Nama::TimelineAdjustment ();

# these behaviors are associated with WAV playback

sub is_region { defined $_[0]->{region_start} }

sub startpoint ($track) {
	return unless $track->is_region;
	#return if $track->rec_status ne PLAY;
	#carp $track->name, ": expected PLAY status" if $track->rec_status ne PLAY;
	Audio::Nama::Mark::time_from_tag( $track->region_start )
}
sub endpoint ($track) {
	return unless $track->is_region;
	#return if $track->rec_status ne PLAY;
	#carp $track->name, ": expected PLAY status" if $track->rec_status ne PLAY;
	no warnings 'uninitialized'; 
	if ( $track->region_end eq 'END' ){
		return $track->wav_length;
	} else {
		Audio::Nama::Mark::time_from_tag( $track->region_end )
	}
}
sub timeline_position ($track) {
	#carp $track->name, ": expected PLAY status" if $track->rec_status ne PLAY;
	#return if $track->rec_status ne PLAY;
	Audio::Nama::Mark::time_from_tag( $track->playat )
}

# the following methods adjust
# region start and playat values during edit mode

sub adjusted_duration ($track) {
	if (Audio::Nama::timeline_adjustment_active()) {
		my $adjustment = $track->timeline_adjustment;
		return $adjustment->adjusted_endpoint
			 - $adjustment->adjusted_startpoint
	}
	my $duration;
	if ($track->region_start){
		$duration = 	$track->endpoint
			  - $track->startpoint
	} else {
		$duration = 	$track->wav_length;
	}
	$duration
}

sub adjusted_timeline_endpoint ($track) {
	my $adjustment = $track->timeline_adjustment
		if Audio::Nama::timeline_adjustment_active();
	my $setup_length = $adjustment
		? $adjustment->adjusted_endpoint - $adjustment->adjusted_startpoint
		: $track->adjusted_duration;
	no warnings 'uninitialized';
	$setup_length += $adjustment
		? $adjustment->adjusted_timeline_position
		: $track->adjusted_timeline_position;
}

sub timeline_adjustment ($track) {
	return Audio::Nama::timeline_adjustment(Audio::Nama::timeline_adjustment_args($track))
		if Audio::Nama::timeline_adjustment_active();

	Audio::Nama::TimelineAdjustmentResult->new(
		window_overlap_case => 'unadjusted',
		adjusted_timeline_position => $track->timeline_position,
		adjusted_startpoint => $track->startpoint,
		adjusted_endpoint => $track->endpoint,
	)
}

sub adjusted_startpoint ($track) {
	$track->timeline_adjustment->adjusted_startpoint
	
}
sub adjusted_timeline_position ($track) {
	$track->timeline_adjustment->adjusted_timeline_position
}
sub adjusted_endpoint ($track) {
	$track->timeline_adjustment->adjusted_endpoint
}

sub region_is_out_of_bounds ($track) {
	return unless Audio::Nama::timeline_adjustment_active();
	! $track->timeline_adjustment->is_playable
}

}
1
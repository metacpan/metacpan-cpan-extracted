# ---------- Track -----------
#
package Audio::Nama;
{
package Audio::Nama::Track;
use Role::Tiny::With;
with 'Audio::Nama::Wav',
	 'Audio::Nama::WavModify',
	 'Audio::Nama::TrackRegion',
	 'Audio::Nama::TrackIO',
	 'Audio::Nama::TrackComment',
	 'Audio::Nama::TrackEffect',
	 'Audio::Nama::TrackLatency',
	 'Audio::Nama::TrackWaveform',
	 'Audio::Nama::EffectNickname',
	 'Audio::Nama::BusUtil';
use Audio::Nama::Globals qw(REC PLAY MON OFF $this_engine %bn %en $ui $mode);
use Audio::Nama::Log qw(logpkg);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use Carp qw(croak);
use Memoize qw(memoize unmemoize);
no warnings qw(uninitialized redefine);

use Audio::Nama::Util qw(input_node join_path);
use Audio::Nama::Assign qw(json_out);
use vars qw($n %by_name @by_index %track_names %by_index);
use Audio::Nama::Object qw(
					class 			
					is_mix_track	
					n   			
					name
					group 			
					rw				
					version         
					midi_versions		
					input_channels 
					ops 			
					vol				
					pan				
					fader			
					latency_op		
					offset			
					old_vol_level	
					old_pan_level
					playat			
					region_start	
					region_end
					modifiers		
					looping			
					hide			
					source_id		
					source_type		
					last_source		
					send_id			
					send_type
					target			
					project			
					forbid_user_ops	
					engine_group
					current_edit    

);

# Note that ->vol_id return the effect_id 
# ->old_volume_level is the level saved before muting
# ->old_pan_level is the level saved before pan full right/left
# commands

initialize();

### class subroutines

sub initialize {
	$n = 0; 	# incrementing numeric key
	%by_index = ();	# return ref to Track by numeric key
	%by_name = ();	# return ref to Track by name
	%track_names = (); 
}

sub idx { # return first free track index
	my $n = 0;
	while (++$n){
		return $n if not $by_index{$n}
	}
}
sub new {
	# returns a reference to an object 
	#
	# tracks are indexed by:
	# (1) name and 
	# (2) by an assigned index that is used as chain_id
	#     the index may be supplied as a parameter
	#
	# 

	my $class = shift;
	my %vals = @_;
	my $novol = delete $vals{novol};
	my $nopan = delete $vals{nopan};
	my $restore = delete $vals{restore};
	Audio::Nama::notify("restoring track $vals{name}") if $restore;
	my @undeclared = grep{ ! $_is_field{$_} } keys %vals;
    croak "undeclared field: @undeclared" if @undeclared;
	
	# silently return if track already exists
	# why not return track? TODO
	
	return if $by_name{$vals{name}};

	my $n = $vals{n} || idx(); 
	my $object = bless { 


		## 		defaults ##
					class	=> $class,
					name 	=> "Audio_$n", 
					group	=> 'Main', 
					n    	=> $n,
					ops     => [],
					input_channels => 1,
					vol  	=> undef,
					pan 	=> undef,
					rw		=> 'MON',

					modifiers 		=> q(), # start, reverse, audioloop, playat
					looping 		=> undef, # do we repeat our sound sample
					source_type 	=> q(soundcard),
					source_id   	=> "1",
					send_type 		=> undef,
					send_id   		=> undef,
					old_vol_level	=> undef,

					@_ 			}, $class;

	$track_names{$vals{name}}++;
	$by_index{$n} = $object;
	$by_name{ $object->name } = $object;
	Audio::Nama::add_pan_control($n) unless $nopan or $restore;
	Audio::Nama::add_volume_control($n) unless $novol or $restore;

	$Audio::Nama::this_track = $object;
	$Audio::Nama::ui->track_gui($object->n) unless $object->hide;
	logpkg(__FILE__,__LINE__,'debug',$object->name, ": ","newly created track",$/,json_out($object->as_hash));
	$object;
}


### object methods

# Counts at the chain boundary. Operator/graph propagation will refine output
# counts later; for now output_channels deliberately equals source_channels.
sub source_channels ($track) {
    $track->candidate_play ? $track->file_channels : $track->input_channels;
}
sub output_channels ($track) { $track->source_channels }

sub snapshot ($track, $fields) {
	my %snap; 
	my $i = 0;
	for(@$fields){
		$snap{$_} = $track->$_;
	}
	\%snap;
}


# create an edge representing sound source

# blows up when I move it to TrackIO

sub input_path ($track) {

	# the corresponding bus handles input routing for mix tracks
	# so they don't need to be connected here
	
	return() if $track->is_mixer and ! $track->candidate_play;

	# the track may route to:
	# + another track
	# + an external source (soundcard or JACK client)
	# + a WAV file

	if($track->source_type eq 'track'){ ($track->source_id, $track->name) } 

	elsif($track->candidate_rw =~ /REC|MON/){
		(input_node($track->source_type), $track->name) } 

	elsif($track->candidate_play and ! $mode->doodle){
		(input_node('wav'), $track->name) 
	}
}

# remove track object and all effects

sub remove ($track) {
	my $n = $track->n;
	$ui->remove_track_gui($n); 
	# remove corresponding fades
	map{ $_->remove } grep { $_->track eq $track->name } values %Audio::Nama::Fade::by_index;
	# remove effects
 	map{ Audio::Nama::remove_effect($_) } $track->ops->@*;
 	delete $by_index{$n};
 	delete $by_name{$track->name};
}


# Modified from Object.p to save class
# should this be used in other classes?
sub as_hash ($self) {
	my $class = ref $self;
	my %guts = $self->%*;
	$guts{class} = $class; # make sure we save the correct class name
	return \%guts;
}
sub input_object ($track) {
	$Audio::Nama::IO::by_name{$track->name}->{input}
}
sub output_object ($track) {
	$Audio::Nama::IO::by_name{$track->name}->{output}
}
sub rec_setup_script ($track) {
	join_path(Audio::Nama::project_dir(), $track->name."-rec-setup.sh")
}
sub rec_cleanup_script ($track) {
	join_path(Audio::Nama::project_dir(), $track->name."-rec-cleanup.sh")
}
sub current_edit { $_[0]->{current_edit}//={} }
sub bus { $bn{$_[0]->group} }

{ my %system_track = map{ $_, 1} qw( Main Mixdown Eq Low
Mid High Boost midi_record_buffer);
sub is_user_track { ! $system_track{$_[0]->name} }
sub is_system_track { $system_track{$_[0]->name} } 
}

sub engine_group ($track) {
	$track->{engine_group} || $Audio::Nama::config->{ecasound_engine_name}
}
sub engine ($track) {
	$en{$track->engine_group}
}
sub select_track ($track) {
		$Audio::Nama::this_track = $track;
		$this_engine->current_chain( $track->n );
		# XXX wrong engine for MIDI track
		Audio::Nama::set_current_bus();
}
sub is_selected { $Audio::Nama::this_track->name eq $_[0]->name }

sub rec  { $_[0]->rw eq REC }
sub mon  { $_[0]->rw eq MON }
sub play { $_[0]->rw eq PLAY }
sub off  { $_[0]->rw eq OFF }

sub candidate_rec  { $_[0]->candidate_rw eq REC }
sub candidate_mon  { $_[0]->candidate_rw eq MON }
sub candidate_play { $_[0]->candidate_rw eq PLAY }
sub candidate_off  { $_[0]->candidate_rw eq OFF }

# These predicates are intentionally false until graph pruning has supplied an
# effective rw.  Callers that run before pruning should use candidate_*.
sub effective_rec  { ($_[0]->effective_rw // '') eq REC }
sub effective_mon  { ($_[0]->effective_rw // '') eq MON }
sub effective_play { ($_[0]->effective_rw // '') eq PLAY }
sub effective_off  { ($_[0]->effective_rw // '') eq OFF }

sub show_tracks_setting ($track) {
	return join(' but ', $track->rw, $track->effective_rw)
		if $track->rw ne $track->effective_rw;
	$track->rec_status_display;
}
sub show_tracks_source      { $_[0]->source_status }
sub show_tracks_destination { $_[0]->destination }
sub show_tracks_volume      { $_[0]->vol_level }
sub show_tracks_pan         { $_[0]->pan_level }

sub current_midi {}
sub fades { grep { $_->{track} eq $_[0]->name } values %Audio::Nama::Fade::by_index  }

} # end package


# subclasses


{
package Audio::Nama::SimpleTrack; # used for Main track
use Audio::Nama::Globals qw(MON OFF %tn);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use SUPER;
no warnings qw(uninitialized redefine);
our @ISA = 'Audio::Nama::Track';
sub candidate_rw ($track) {
 	$track->rw ne OFF ? MON : OFF 
}
sub destination ($track) {
	return 'Mixdown' if $tn{Mixdown} && $tn{Mixdown}->rec;
	return $track->SUPER() if $track->rw ne OFF
}
#sub rec_status_display { $_[0]->rw ne OFF ? PLAY : OFF }
sub activate_bus {}
}
{
package Audio::Nama::MasteringTrack; # used for mastering chains 
use Audio::Nama::Globals qw(MON OFF %en $mode);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
no warnings qw(uninitialized redefine);
our @ISA = 'Audio::Nama::SimpleTrack';

sub candidate_rw ($track) {
 	return OFF if $track->engine_group ne $en{$Audio::Nama::config->{ecasound_engine_name}}->name;
	$mode->mastering ? MON :  OFF;
}
sub source_status {}
sub group_last {0}
sub version {0}
}
{
package Audio::Nama::EarTrack; # for submix helper tracks
use Audio::Nama::Globals qw(%tn);
use Audio::Nama::Util qw(dest_string);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use SUPER;
no warnings qw(uninitialized redefine);
our @ISA = 'Audio::Nama::SlaveTrack';
sub destination ($track) {
	my $bus = $track->bus;
	dest_string($bus->send_type,$bus->send_id, $track->output_channels);
}
sub source_status { $tn{$_[0]->target}->source_status }
sub candidate_rw { $_[0]->{rw} }
sub input_channels { $_[0]->{input_channels} }
}
{
package Audio::Nama::SlaveTrack;
use Audio::Nama::Globals qw(%tn);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
no warnings qw(uninitialized redefine);
our @ISA = 'Audio::Nama::Track';
sub input_channels { $tn{$_[0]->target}->input_channels }
sub source_channels { $tn{$_[0]->target}->source_channels }
sub candidate_rw { $tn{$_[0]->target}->candidate_rw }
sub full_path { $tn{$_[0]->target}->full_path} 
sub playback_version { $tn{$_[0]->target}->playback_version} 
sub source_type { $tn{$_[0]->target}->source_type}
sub source_id { $tn{$_[0]->target}->source_id}
sub source_status { $tn{$_[0]->target}->source_status }
sub send_type { $tn{$_[0]->target}->send_type }
sub send_id {   $tn{$_[0]->target}->send_id   }

sub dir { $tn{$_[0]->target}->dir }
}
{
package Audio::Nama::BoostTrack; 
use Audio::Nama::Globals qw(MON OFF %tn $mode);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
no warnings qw(uninitialized redefine);
our @ISA = 'Audio::Nama::Track';
sub candidate_rw ($track) {
	$mode->mastering ? MON :  OFF;
}
sub send_type { $tn{Main}->send_type }
sub send_id { $tn{Main}->send_id }
}
{
package Audio::Nama::CacheRecTrack;
use feature 'signatures';
our $VERSION = 1.0;
use Audio::Nama::Globals qw(%tn);
our @ISA = qw(Audio::Nama::SlaveTrack);
sub source_channels ($track) { $tn{$track->target}->output_channels }
sub current_version ($track) {
	my $target = $tn{$track->target};
	$target->last + 1
}
sub current_wav ($track) {
		$tn{$track->target}->name . '_' . $track->current_version . '.wav'
}
sub full_path ($track) { Audio::Nama::join_path( $track->dir, $track->current_wav) }
}
{
package Audio::Nama::MixDownTrack; 
use feature 'signatures';
our $VERSION = 1.0;
use Audio::Nama::Globals qw(REC PLAY %tn);
use SUPER;
our @ISA = qw(Audio::Nama::Track);
sub current_version ($track) {
	my $last = $track->last;
	my $status = $track->candidate_rw;
	#logpkg(__FILE__,__LINE__,'debug', "last: $last status: $status");
	if 	($status eq REC){ return ++$last}
	elsif ( $status eq PLAY){ return $track->playback_version } 
	else { return 0 }
}
sub source_status ($track) {
	return 'Main' if $track->rec;
	my $super = $track->super('source_status');
	$super->($track)
}
sub destination ($track) {
	$tn{Main}->destination if $track->play
}
sub candidate_rw ($track) {
	$track->rw
# 	return REC if $track->rec;
# 	Audio::Nama::Track::rec_status($track);
}
sub forbid_user_ops { 1 }
}
{
package Audio::Nama::EditTrack;
use feature 'signatures';
use Audio::Nama::Globals qw(REC PLAY);
use Audio::Nama::Log qw(logpkg);
our $VERSION = 1.0;
our @ISA = 'Audio::Nama::Track';
our $AUTOLOAD;
sub AUTOLOAD {
	my $self = shift;
	logpkg(__FILE__,__LINE__,'debug', $self->name, ": args @_");
    # get tail of method call
    my ($call) = $AUTOLOAD =~ /([^:]+)$/;
	$Audio::Nama::Edit::by_name{$self->name}->$call(@_);
}
sub DESTROY {}
sub current_version ($track) {
	my $last = $track->last;
	my $status = $track->candidate_rw;
	#logpkg(__FILE__,__LINE__,'debug', "last: $last status: $status");
	if 	($status eq REC){ return ++$last}
	elsif ( $status eq PLAY){ return $track->playback_version } 
	else { return 0 }
}
sub timeline_position {
	logpkg(__FILE__,__LINE__,'debug',$_[0]->name . "->timeline_position");
	$_[0]->play_start_time
}
}
{
package Audio::Nama::VersionTrack;
our $VERSION = 1.0;
our @ISA ='Audio::Nama::Track';
sub set_version {}
sub versions { [$_[0]->version] }
}
{
package Audio::Nama::Clip;
use feature 'signatures';

# Clips are the units of audio used to 
#  to make sequences. 

# A clip is created from a track. Clips extend the Track
# class in providing a position which derives from the
# object's ordinal position in an array (clips attribute) of
# the parent sequence object.
 
# Clips differ from tracks in that clips
# their one-based position (index) in the sequence items array.
# index is one-based.

use Audio::Nama::Globals qw(PLAY OFF);
our $VERSION = 1.0;
our @ISA = qw( Audio::Nama::VersionTrack Audio::Nama::Track );

sub sequence ($self) { $Audio::Nama::bn{$self->group} };

sub index ($self) { my $i = 0;
	for( $self->sequence->items->@* ){
		$i++;
		return $i if $self->name eq $_
	}
}
sub predecessor ($self) {
	$self->sequence->clip($self->index - 1)
}
sub duration ($self) {
	$self->{duration} 
		? Audio::Nama::Mark::duration_from_tag($self->{duration})
		: $self->is_region 
			? $self->endpoint - $self->startpoint
			: $self->wav_length;
}
sub timeline_endpoint ($self) {
	$self->duration + ( $self->predecessor ?  $self->predecessor->timeline_endpoint : 0 )
}
sub timeline_position ($self) {
	my $previous = $self->predecessor;
	$previous ? $previous->timeline_endpoint : 0
}
sub candidate_rw { $_[0]->version ? PLAY : OFF }

# we currently are not compatible with offset run mode
# perhaps we can enforce OFF status for clips under 
# offset run mode

} # end package
{ 
package Audio::Nama::Spacer;
our $VERSION = 1.0;
our @ISA = 'Audio::Nama::Clip';
use SUPER;
use Audio::Nama::Object qw(duration);
sub candidate_rw { OFF }
sub new { 
	my ($class,%args) = @_;

	# remove args we will process
	my $duration = delete $args{duration};

	# give the remainder to the superclass constructor
	@_ = ($class, %args);
	my $self = super();
	#logpkg(__FILE__,__LINE__,'debug',"new object: ", json_out($self->as_hash));
	#logpkg(__FILE__,__LINE__,'debug', "items: ",json_out($items));

	# set the args removed above
	$self->{duration} = $duration;
	$self;
}
} # end package
{ 
package Audio::Nama::WetTrack; # for inserts
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
our @ISA = 'Audio::Nama::SlaveTrack';
}

{
package Audio::Nama::MidiTrack; 
use Audio::Nama::Globals qw(REC PLAY MON OFF);
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.0;
use SUPER;
use Audio::Nama::Log qw(logpkg);
our @ISA = qw(Audio::Nama::Track);
sub new {
	my ($class, %args) = @_;
	my $self = super();
	$self
}
sub mute {   
	my $track = shift;
	my $engine = $track->engine or return;
	$engine->mute_track($track->midi_version_name($_))
		for $track->versions->@*;
}
sub unmute { 
	my $track = shift;
	my $engine = $track->engine or return;
	my $current = $track->current_midi;
	$engine->mute_track($track->midi_version_name($_))
		for grep { $track->midi_version_name($_) ne ($current // '') }
			$track->versions->@*;
	$engine->unmute_track($current);
}
sub rw_set {
	my $track = shift;
	my ($bus, $setting) = @_;
	$track->{rw} = uc $setting;
}
sub exists_midi ($track) {
	my $engine = $track->engine or return;
	$engine->has_track($track->current_midi);
}
sub candidate_rw ($self) {
		if	 ( $self->rec and	$self->is_selected )							{ REC  } 
		elsif( $self->rec and	! $self->is_selected )							{ PLAY } 
		elsif( $self->play )													{ PLAY }
		else																		{ OFF  }
}
sub versions { $_[0]->{midi_versions} }

sub show_tracks_setting ($track) {
	return join(' v', REC, $track->current_version) if $track->rec;
	$track->rw;
}
sub show_tracks_source      { $_[0]->source_id }
sub show_tracks_destination { $_[0]->send_id }
sub show_tracks_volume      {}
sub show_tracks_pan         {}


sub select_track ($track) {
		$Audio::Nama::this_track = $track;
		Audio::Nama::set_current_bus();
}
sub current_midi ($track) {
	# current MIDI track
	# provides the name of the midish track corresponding to the selected version
	# example: synth_2, for track synth, version 2
	# analagous to current_wav() for audio track which would output synth_2.wav
	 
	
	if 	($track->candidate_rw eq REC)
	{ 
		$track->midi_version_name($track->current_version)
	} 
	elsif ( $track->candidate_rw eq PLAY)
	{ 
		$track->midi_version_name($track->playback_version)
	} 
	else 
	{ 
		logpkg(__FILE__,__LINE__,'debug', "track ", $track->name, ": no current version") ;
		undef; 
	}
}
sub set_io {
	my $track = shift;
	my ($direction, $id) = @_;
	my $type = 'midi';
	
	my $type_field = $direction."_type";
	my $id_field   = $direction."_id";

	# respond to query
	if ( ! $id ){ return $track->$type_field ? $track->$id_field : undef }

	# set values, returning new setting
	$track->set($type_field => $type);
	$track->set($id_field => $id);
} 
sub set_rw {
	my ($track, $setting) = @_;
	Audio::Nama::throw("can't set MIDI track to MON. Setting is unchanged"), return if $setting eq MON;
	if ($setting =~ /^(?:PLAY|REC)$/
		and grep { ! defined $_ or ! length $_ }
			($track->source_id, $track->send_id)) {
		Audio::Nama::throw($track->name,
			": set MIDI source and send before setting the track to $setting");
		return;
	}
	my $current = $track->current_midi;
	$track->{rw} = $setting;
	if ($setting eq OFF) {
		my $engine = $track->engine;
		$engine->mute_track($current) if $engine;
	}
	elsif ($setting eq PLAY) {
		$track->unmute;
	}
}
sub create_midi_version ($track, $n) {
	Audio::Nama::add_midi_track($track->midi_version_name($n), hide => 1);
}

sub set_version ($track, $n) {
    my $name = $track->name;
	my $status = $track->candidate_rw;
    if ($n == 0) {
		my $v = $track->last;
		$track->set( version => $v );
        Audio::Nama::notify("$name: selecting latest playback version ($v). Current track status: $status");
    } elsif (grep { $n == $_ } $track->versions->@*) {
        Audio::Nama::notify("$name: selecting version $n. Current track status: $status");
        $track->set(version => $n);
    } else {
        Audio::Nama::throw("$name: version $n does not exist, skipping.\n");
        return;
    }
    my $destination = $track->midi_version;
    Audio::Nama::midish_cmd("ct $destination") if $destination;
}
sub midi_version ($track) {
	$track->midi_version_name($track->playback_version);
}
sub midi_version_name {
	my ($track, $version) = @_;
	return unless $version;
	join '_', $track->name, $version;
}

}

1;
__END__
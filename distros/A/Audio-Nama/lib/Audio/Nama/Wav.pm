package Audio::Nama::Wav;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

our $VERSION = 1.001;
use Audio::Nama::Globals qw(%bn $config);
use Audio::Nama::Util qw(join_path);
use Audio::Nama::Assign qw(json_out);
use Audio::Nama::Log qw(logpkg);
use Path::Tiny;
use Memoize qw(memoize unmemoize); # called by code in Audio::Nama::Memoize.pm
use warnings;
no warnings qw(uninitialized);

use Role::Tiny;

sub wav_length ($track) {
	Audio::Nama::wav_length($track->full_path)
}
sub wav_format ($track) {
	Audio::Nama::wav_format($track->full_path)
}

# Inspect the selected playback version even when the track is armed to REC.
sub file_channels ($track, $version = undef) {
    $version //= $track->playback_version;
    return unless defined $version;
    my $filename = $track->targets->{$version};
    return unless defined $filename;
    my $format = Audio::Nama::wav_format(join_path($track->dir, $filename));
    return unless defined $format;
    Audio::Nama::channels($format);
}

	
sub dir ($self) {
	 $self->project  
		? join_path(Audio::Nama::project_root(), $self->project, '.wav')
		: Audio::Nama::this_wav_dir();
}

sub basename ($self) {
	$self->target || $self->name
}

sub full_path ($track) { join_path($track->dir, $track->current_wav) }

sub group_last ($track) {
	my $bus = $bn{$track->group}; 
	$bus->last;
}

sub last { $_[0]->versions->[-1] || 0 }
sub current_wav ($track) {
	my $last = $track->current_version;
	if 	($track->candidate_rec){
		$track->name . '_' . $last . '.wav'
	} elsif ($track->candidate_play){
		my $filename = $track->targets->{ $track->playback_version } ;
		$filename
	} else {
		logpkg(__FILE__,__LINE__,'debug', "track ", $track->name, ": no current version") ;
		undef; 
	}
}

sub current_version ($track) {

	# two possible version numbers, depending on REC/PLAY status
	
	if 	($track->candidate_rec)
	{ 
		my $last = $config->{use_group_numbering} 
					? Audio::Nama::Bus::overall_last()
					: $track->last;
		return ++$last
	}
	elsif ($track->candidate_play){ return $track->playback_version }
	else { return 0 }
}

sub playback_version ($track) {
	return $track->version if $track->version 
				and grep {$track->version  == $_ } $track->versions->@* ;
	$track->last;
}
sub targets ($self) { # WAV file targets, distinct from 'target' attribute
	_targets(dir => $self->dir, name => $self->basename)
}
sub versions ($self) {
	_versions(dir => $self->dir, name => $self->basename) 
}


sub get_versions {
	my %args = @_;
	$args{sep} //= '_';
	$args{ext} //= 'wav';
	my ($sep, $ext) = ($args{sep}, $args{ext});
	my ($dir, $basename) = ($args{dir}, $args{name});
	logpkg(__FILE__,__LINE__,'debug',"getver: dir $dir basename $basename sep $sep ext $ext");
	my %versions = ();
	for my $candidate ( candidates($dir) ) {
	#	logpkg(__FILE__,__LINE__,'debug',"candidate: $candidate");
	
		my( $match, $dummy, $num) = 
			( $candidate =~ m/^ ( $basename 
			   ($sep (\d+))? 
			   \.$ext ) 
			  $/x
			  ); # regex statement
		if ( $match ) { $versions{ $num || 'bare' } =  $match }
	}
	logpkg(__FILE__,__LINE__,'debug',sub{"get_version: " , Audio::Nama::json_out(\%versions)});
	%versions;
}

sub candidates {
	my $dir = shift;
	$dir = path($dir)->realpath->stringify;
	opendir my $wavdir, $dir or die "cannot open $dir: $!";
	my @candidates = readdir $wavdir;
	closedir $wavdir;
	@candidates = grep{ ! (-s join_path($dir, $_) == 44 ) } @candidates;
	#logpkg(__FILE__,__LINE__,'debug',join $/, @candidates);
	@candidates;
}

sub _targets {
	
	my %args = @_;

#	$Audio::Nama::debug2 and print "&targets\n";
	
		my %versions =  get_versions(%args);
		if ($versions{bare}) {  $versions{1} = $versions{bare}; 
			delete $versions{bare};
		}
	logpkg(__FILE__,__LINE__,'debug',sub{"\%versions\n================\n", json_out(\%versions)});
	\%versions;
}

sub _versions {  
#	$Audio::Nama::debug2 and print "&versions\n";
	my %args = @_;
	[ sort { $a <=> $b } keys _targets(%args)->%* ]  
}
1;
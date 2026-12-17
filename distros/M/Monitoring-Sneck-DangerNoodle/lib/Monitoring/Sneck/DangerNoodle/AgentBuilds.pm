package Monitoring::Sneck::DangerNoodle::AgentBuilds;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Digest::SHA;
use File::Path qw(make_path);
use File::Spec;
use JSON;

=head1 NAME

Monitoring::Sneck::DangerNoodle::AgentBuilds - fatpacked agents built on the server, for agent_update jobs

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::AgentBuilds;

    my $builds = Monitoring::Sneck::DangerNoodle::AgentBuilds->new( schema => $schema, config => $dn->config );
    my $row    = $builds->start( created_by => 'nss:jdoe' );
    # run $builds->command($row) in a child, then...
    $builds->finish( id => $row->id, exit_code => 0, stdout => $stdout, stderr => $stderr );

=head1 DESCRIPTION

Builds a single file agent_dangernoodle on the server, via
L<Monitoring::Sneck::DangerNoodle::Agent::FatPack> from the agent's dist,
which must be installed on the server along with System::InvAndConf and
App::FatPacker, or found in C<agent_build_lib>. It is not a dependency
of the server, only needed for building.

Each build is a row in C<agent_builds>, C<building> until the child
building it exits, then C<ok> or C<failed>. A good build is kept as
C<$base_dir/agent_builds/$sha256.fat>, and agent_update jobs hand it to
agents, see L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.

A build the same as one already kept fails, naming that one, so each
file is kept once.

=head1 CONFIG

- agent_build_lib :: Array of dirs to load the agent and
  System::InvAndConf from before C<@INC>, such as the C<lib> dirs of
  checkouts. Default :: []

- agent_build_timeout :: Seconds a build may take before it is killed.
  Default :: 900

=head1 METHODS

=head2 new

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref.

    my $builds = Monitoring::Sneck::DangerNoodle::AgentBuilds->new( schema => $schema, config => $dn->config );

=cut

# The child perl's code. Builds to the first arg, with the second as
# min_perl unless empty, and the rest as include dirs, then prints the
# result of build plus the versions it was built from as JSON.
our $BUILD_CODE = <<'END_BUILD';
use strict;
use warnings;
use JSON;
use Monitoring::Sneck::DangerNoodle::Agent::FatPack;
my ( $output, $min_perl, @include_dirs ) = @ARGV;
my %build_args = ( output => $output, include_dirs => \@include_dirs );
$build_args{min_perl} = $min_perl if $min_perl ne '';
my $built = Monitoring::Sneck::DangerNoodle::Agent::FatPack::build(%build_args);
require Monitoring::Sneck::DangerNoodle::Agent;
require System::InvAndConf;
$built->{agent_version}      = Monitoring::Sneck::DangerNoodle::Agent->VERSION;
$built->{invandconf_version} = System::InvAndConf->VERSION;
$built->{perl_version}       = sprintf( '%vd', $^V );
print JSON->new->canonical(1)->encode($built) . "\n";
END_BUILD

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema => $opts{schema},
		config => $opts{config},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 dir

Returns the dir builds are kept in, C<$base_dir/agent_builds>.

=cut

sub dir {
	my ($self) = @_;

	return File::Spec->catdir( $self->{config}{base_dir}, 'agent_builds' );
}

=head2 path_for

Returns the path of the kept build with a SHA-256, whether or not it
exists. Dies if it is not 64 lower case hex characters.

    my $path = $builds->path_for('9f86d0...');
    # /var/db/dangernoodle/agent_builds/9f86d0....fat

=cut

sub path_for {
	my ( $self, $sha256 ) = @_;

	if ( !defined($sha256) || $sha256 !~ /\A[0-9a-f]{64}\z/ ) {
		die( 'not a SHA-256: ' . ( $sha256 // 'undef' ) . "\n" );
	}

	return File::Spec->catfile( $self->dir, $sha256 . '.fat' );
}

=head2 start

Adds a row for a new build, in the C<building> state. Dies if another
is still building, or C<min_perl> is not a version.

- created_by :: Who asked for it, such as C<nss:jdoe>.

- min_perl :: Optional oldest Perl it should run on, such as C<5.026>.
  The builder's default is used if not given.

- note :: Optional note kept with it.

Returns the row.

    my $row = $builds->start( created_by => 'nss:jdoe', min_perl => '5.026' );

=cut

sub start {
	my ( $self, %opts ) = @_;

	if ( defined( $opts{min_perl} ) && ( ref( $opts{min_perl} ) || $opts{min_perl} !~ /\A5\.[0-9]{1,6}\z/ ) ) {
		die( '"min_perl" must be a version such as 5.026' . "\n" );
	}
	if ( defined( $opts{note} ) && ref( $opts{note} ) ) {
		die( '"note" must be a string' . "\n" );
	}

	my $row;
	$self->{schema}->txn_do(
		sub {
			my $building = $self->{schema}->resultset('AgentBuild')->search( { state => 'building' } )->first;
			if ( defined($building) ) {
				die( 'build ' . $building->id . ' is still building' . "\n" );
			}
			$row = $self->{schema}->resultset('AgentBuild')->create(
				{
					created_by => $opts{created_by},
					min_perl   => $opts{min_perl},
					note       => $opts{note},
				}
			);
			$row->discard_changes;
		}
	);

	return $row;
} ## end sub start

=head2 temp_path

Returns the path a build is written to while building,
C<$dir/.build-$id.fat>, beside where it is kept, so it can be renamed
into place.

    my $temp = $builds->temp_path(12);

=cut

sub temp_path {
	my ( $self, $id ) = @_;

	return File::Spec->catfile( $self->dir, '.build-' . $id . '.fat' );
}

=head2 command

Returns a array ref of the command building a row, the perl running the
server with C<-I> for each of C<agent_build_lib>, running
C<$BUILD_CODE>. Makes the builds dir if missing.

    my $command = $builds->command($row);
    # [ '/usr/local/bin/perl', '-I', '/src/agent/lib', '-e', '...', '/var/db/dangernoodle/agent_builds/.build-12.fat', '', '/src/agent/lib' ]

=cut

sub command {
	my ( $self, $row ) = @_;

	my $dir = $self->dir;
	if ( !-d $dir ) {
		make_path( $dir, { mode => oct('0755') } );
	}

	my @include_dirs = @{ $self->{config}{agent_build_lib} // [] };

	return [
		$EXECUTABLE_NAME, ( map { ( '-I', $_ ) } @include_dirs ),
		'-e', $BUILD_CODE,
		$self->temp_path( $row->id ),
		$row->min_perl // '',
		@include_dirs
	];
} ## end sub command

=head2 finish

Records how a build went once its child has exited. On success, the
file is hashed and renamed to L</path_for> its SHA-256. A build the
same as a kept one fails, naming it, and its file is removed.

- id :: The build's ID.

- exit_code :: The child's exit code, or undef if it was killed.

- stdout :: What it printed to stdout, the JSON from C<$BUILD_CODE>.

- stderr :: What it printed to stderr, used as the error on failure.

- error :: Optional error to fail it with instead, such as it timing
  out.

Returns the row.

    my $row = $builds->finish( id => 12, exit_code => 0, stdout => $stdout, stderr => '' );
    # $row->state is 'ok', $row->sha256 is '9f86d0...'

=cut

sub finish {
	my ( $self, %opts ) = @_;

	my $row = $self->{schema}->resultset('AgentBuild')->find( $opts{id} );
	if ( !defined($row) ) {
		die( 'no agent build with the ID "' . ( $opts{id} // 'undef' ) . '"' . "\n" );
	}
	my $temp = $self->temp_path( $row->id );

	my $error = $opts{error};
	my $built;
	if ( !defined($error) && ( $opts{exit_code} // -1 ) != 0 ) {
		$error = $opts{stderr} // '';
		$error =~ s/\s+\z//;
		$error = 'build exited ' . ( $opts{exit_code} // 'by a signal' ) . ( $error ne '' ? ': ' . $error : '' );
	}
	if ( !defined($error) ) {
		my ($line) = grep { /\A\{/ } split( /\n/, $opts{stdout} // '' );
		$built = eval { JSON->new->decode( $line // '' ) };
		if ( ref($built) ne 'HASH' ) {
			$error = 'build did not say what it built';
		} elsif ( !-f $temp ) {
			$error = 'build did not write ' . $temp;
		}
	}

	my %update = ( done_at => \'now()' );
	if ( !defined($error) ) {
		my $digest = Digest::SHA->new(256);
		$digest->addfile($temp);
		my $sha256 = $digest->hexdigest;
		my $same   = $self->{schema}->resultset('AgentBuild')->search( { sha256 => $sha256 } )->first;
		if ( defined($same) ) {
			$error = 'same as build ' . $same->id;
		} elsif ( !rename( $temp, $self->path_for($sha256) ) ) {
			$error = 'failed to rename ' . $temp . ': ' . $OS_ERROR;
		} else {
			%update = (
				%update,
				state              => 'ok',
				sha256             => $sha256,
				bytes              => -s $self->path_for($sha256),
				agent_version      => $built->{agent_version},
				invandconf_version => $built->{invandconf_version},
				perl_version       => $built->{perl_version},
				packed             => $built->{packed},
				host_needs         => $built->{host_needs}      // [],
				not_core_at_min    => $built->{not_core_at_min} // [],
			);
		} ## end else [ if ( defined($same) ) ]
	} ## end if ( !defined($error) )
	if ( defined($error) ) {
		unlink($temp);
		%update = ( %update, state => 'failed', error => $error );
	}
	$row->update( \%update );

	return $row;
} ## end sub finish

=head2 abandon

Fails every build left C<building>, as when the daemon restarts while
one was. Returns how many there were.

    my $abandoned = $builds->abandon;

=cut

sub abandon {
	my ($self) = @_;

	my $count = 0;
	my $rs    = $self->{schema}->resultset('AgentBuild')->search( { state => 'building' } );
	while ( my $row = $rs->next ) {
		unlink( $self->temp_path( $row->id ) );
		$row->update( { state => 'failed', error => 'the daemon stopped while it was building', done_at => \'now()' } );
		$count++;
	}

	return $count;
} ## end sub abandon

=head2 resolve

Finds the good build to hand out, by ID or C<latest>, the newest good
one. Dies if there is none.

    my $row = $builds->resolve('latest');
    my $row = $builds->resolve(12);

=cut

sub resolve {
	my ( $self, $which ) = @_;

	my $rs = $self->{schema}->resultset('AgentBuild');
	my $row;
	if ( defined($which) && !ref($which) && $which eq 'latest' ) {
		$row = $rs->search( { state => 'ok' }, { order_by => { -desc => 'id' }, rows => 1 } )->first;
		die( 'there is no good agent build' . "\n" ) if !defined($row);
	} elsif ( defined($which) && !ref($which) && $which =~ /\A[1-9][0-9]{0,17}\z/ ) {
		$row = $rs->find($which);
		if ( !defined($row) || $row->state ne 'ok' ) {
			die( 'no good agent build with the ID "' . $which . '"' . "\n" );
		}
	} else {
		die( '"build" must be a agent build ID or latest' . "\n" );
	}

	return $row;
} ## end sub resolve

=head2 in_use

Returns the IDs of the pending or in progress agent_update jobs handing
out a build, sorted.

    my @jobs = $builds->in_use(12);

=cut

sub in_use {
	my ( $self, $id ) = @_;

	return sort { $a <=> $b } $self->{schema}->resultset('Job')->search(
		{
			job_type => 'agent_update',
			state    => { -in => [ 'pending', 'in_progress' ] },
			-and     => [ \[ q{job_details->>'build' = ?}, $id ] ],
		}
	)->get_column('id')->all;
} ## end sub in_use

=head2 remove

Removes a build and its file. Dies if it is still building, or a
pending or in progress agent_update job hands it out.

Returns the removed row.

    my $row = $builds->remove(12);

=cut

sub remove {
	my ( $self, $id ) = @_;

	my $row = $self->{schema}->resultset('AgentBuild')->find($id);
	if ( !defined($row) ) {
		die( 'no agent build with the ID "' . ( $id // 'undef' ) . '"' . "\n" );
	}
	if ( $row->state eq 'building' ) {
		die( 'build ' . $row->id . ' is still building' . "\n" );
	}
	my @jobs = $self->in_use( $row->id );
	if ( defined( $jobs[0] ) ) {
		die( 'build ' . $row->id . ' is used by unfinished jobs: ' . join( ', ', @jobs ) . "\n" );
	}

	$row->delete;
	if ( defined( $row->sha256 ) ) {
		unlink( $self->path_for( $row->sha256 ) );
	}

	return $row;
} ## end sub remove

=head2 hash

Returns a row as a plain hash ref of its columns, plus C<path>, where it
is kept, for good builds.

    my $hash = $builds->hash($row);

=cut

sub hash {
	my ( $self, $row ) = @_;

	my %hash = $row->get_inflated_columns;
	if ( defined( $hash{sha256} ) ) {
		$hash{path} = $self->path_for( $hash{sha256} );
	}

	return \%hash;
} ## end sub hash

1;

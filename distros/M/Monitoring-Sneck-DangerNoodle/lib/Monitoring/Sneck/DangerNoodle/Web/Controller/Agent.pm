package Monitoring::Sneck::DangerNoodle::Web::Controller::Agent;

use Mojo::Base 'Mojolicious::Controller';
use English      qw(-no_match_vars);
use Fcntl        qw(:flock);
use File::Path   qw(make_path);
use MIME::Base64 qw(decode_base64);
use File::Slurp  qw(read_file write_file);
use File::Spec;
use JSON;
use List::Util qw(first);
use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Inventory;
use Monitoring::Sneck::DangerNoodle::AgentBuilds;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Secrets;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Sneck;
use Monitoring::Sneck::DangerNoodle::Names  qw(valid_name parse_full_name full_name);
use Monitoring::Sneck::DangerNoodle::Target qw(patterns_match);
use Monitoring::Sneck::DangerNoodle::Units  ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Web::Controller::Agent - agent routes for Monitoring::Sneck::DangerNoodle::Web

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The most characters of a rollback_detail kept, the rest being cut off.
our $MAX_ROLLBACK_DETAIL = 1000;

=head1 DESCRIPTION

See L<Monitoring::Sneck::DangerNoodle::Web> for the routes.

=head1 METHODS

=head2 register

Registers an instance using a registration key.

=cut

sub register {
	my ($self) = @_;

	my $args = $self->req->json;
	if ( ref($args) ne 'HASH' ) {
		return $self->_error( 400, 'body must be a JSON object' );
	}

	foreach my $key (qw(slug group instance)) {
		if ( !valid_name( $args->{$key} ) ) {
			return $self->_error( 400, '"' . $key . '" is missing or not a valid name' );
		}
	}
	if ( !defined( $args->{api_key} ) || ref( $args->{api_key} ) || length( $args->{api_key} ) < 32 ) {
		return $self->_error( 400, '"api_key" must be at least 32 characters' );
	}
	if ( !defined( $args->{registration_key} ) || ref( $args->{registration_key} ) ) {
		return $self->_error( 403, 'invalid registration key' );
	}
	if ( defined( $args->{hostname} ) && ref( $args->{hostname} ) ) {
		return $self->_error( 400, '"hostname" must be a string' );
	}

	my $schema    = $self->schema;
	my $full_name = full_name( $args->{slug}, $args->{group}, $args->{instance} );
	my ( $code, $message );

	eval {
		$schema->txn_do(
			sub {
				my $key
					= $schema->resultset('RegistrationKey')
					->search( { key => Monitoring::Sneck::DangerNoodle::hash_key( $args->{registration_key} ) },
						{ for => 'update' } )
					->single;
				if ( !defined($key) ) {
					$code    = 403;
					$message = 'invalid registration key';
					return;
				}
				$schema->set_changed_by( 'register:' . $key->id . ':' . $full_name );

				my $usable = $schema->resultset('RegistrationKey')->search(
					{
						id   => $key->id,
						-and => [
							-or => [ { expire    => undef }, { expire    => { '>', \'now()' } } ],
							-or => [ { remaining => undef }, { remaining => { '>', 0 } } ],
						],
					}
				)->count;
				if ( !$usable ) {
					$code    = 403;
					$message = 'registration key is expired or used up';
					return;
				}

				if (   !patterns_match( $key->slugs, $args->{slug} )
					|| !patterns_match( $key->groups,    $args->{group} )
					|| !patterns_match( $key->instances, $args->{instance} ) )
				{
					$code    = 403;
					$message = 'registration key may not be used for ' . $full_name;
					return;
				}

				my $slug  = $schema->resultset('Slug')->find( { name => $args->{slug} } );
				my $group = $schema->resultset('Group')->find( { name => $args->{group} } );
				if ( !defined($slug) || !defined($group) ) {
					$code    = 400;
					$message = 'the slug and group must already exist';
					return;
				}

				my $moved = $schema->resultset('Instance')
					->find( { previous_name => $full_name }, { key => 'instances_previous_name_key' } );
				if ( defined($moved) ) {
					$code    = 409;
					$message = $full_name . ' was moved and its agent has not switched yet';
					return;
				}

				my %values = (
					api_key         => Monitoring::Sneck::DangerNoodle::hash_key( $args->{api_key} ),
					api_key_pending => undef,
					api_key_mtime   => \'now()',
					hostname        => $args->{hostname},
				);

				my $instance = $schema->resultset('Instance')->find(
					{
						name     => $args->{instance},
						slug_id  => $slug->id,
						group_id => $group->id,
					}
				);
				if ( defined($instance) ) {
					if ( !$args->{reregister} ) {
						$code    = 409;
						$message = $full_name . ' already exists, reregister to replace its key';
						return;
					}
					if ( !$key->reregister ) {
						$code    = 409;
						$message = 'registration key does not allow reregistering';
						return;
					}
					$instance->update( \%values );
				} else {
					$schema->resultset('Instance')->create(
						{
							%values,
							name     => $args->{instance},
							slug_id  => $slug->id,
							group_id => $group->id,
						}
					);
				} ## end else [ if ( defined($instance) ) ]

				if ( defined( $key->remaining ) ) {
					$key->update( { remaining => \'remaining - 1' } );
				}

				$code    = 200;
				$message = undef;
			}
		);
	};
	if ($EVAL_ERROR) {
		$self->app->log->error( 'registration of ' . $full_name . ' failed: ' . $EVAL_ERROR );
		return $self->_error( 500, 'registration failed' );
	}

	if ( $code != 200 ) {
		$self->app->log->warn( 'registration of ' . $full_name . ' refused: ' . $message );
		$self->audit->log(
			event    => 'agent.register',
			instance => $full_name,
			ok       => 0,
			error    => $message,
			remote   => $self->tx->remote_address
		);
		return $self->_error( $code, $message );
	} ## end if ( $code != 200 )

	$self->app->log->info( 'registered ' . $full_name );
	my $reregister;
	if ( $args->{reregister} ) {
		$reregister = 1;
	}
	$self->audit->log(
		event      => 'agent.register',
		instance   => $full_name,
		ok         => 1,
		reregister => $reregister,
		remote     => $self->tx->remote_address
	);

	return $self->render(
		json => {
			full_name     => $full_name,
			poll_interval => $self->dn->config->{poll_interval} + 0,
		}
	);
} ## end sub register

=head2 auth

Checks the name and API key headers. Stashes the Instance row as
C<instance> and the full name as C<full_name>.

An instance moved by C<instance.move> is also found by its old name, with
C<moved> stashed so poll can tell the agent its new name. Once the agent
uses the new name, the old name stops working.

=cut

sub auth {
	my ($self) = @_;

	my $name = $self->req->headers->header('X-DangerNoodle-Name');
	my $key  = $self->req->headers->header('X-DangerNoodle-API-Key');

	my @name_parts    = eval { parse_full_name($name) };
	my $slug_name     = $name_parts[0];
	my $group_name    = $name_parts[1];
	my $instance_name = $name_parts[2];
	if ( !defined($slug_name) || !defined($key) ) {
		$self->audit->log( event => 'agent.auth', instance => $name, ok => 0, remote => $self->tx->remote_address );
		$self->_error( 401, 'authentication failed' );
		return undef;
	}

	my $schema   = $self->schema;
	my $instance = $schema->resultset('Instance')->search(
		{
			'me.name'    => $instance_name,
			'slug.name'  => $slug_name,
			'group.name' => $group_name,
		},
		{ join => [ 'slug', 'group' ] }
	)->single;
	my $moved = 0;
	if ( !defined($instance) ) {
		$instance = $schema->resultset('Instance')
			->find( { previous_name => $name }, { key => 'instances_previous_name_key' } );
		if ( defined($instance) ) {
			$moved = 1;
		}
	}

	if ( !defined($instance) ) {
		$self->audit->log( event => 'agent.auth', instance => $name, ok => 0, remote => $self->tx->remote_address );
		$self->_error( 401, 'authentication failed' );
		return undef;
	}

	if ( !Monitoring::Sneck::DangerNoodle::key_matches( $key, $instance->api_key ) ) {
		if ( !Monitoring::Sneck::DangerNoodle::key_matches( $key, $instance->api_key_pending ) ) {
			$self->app->log->warn( 'bad API key for ' . $name . ' from ' . $self->tx->remote_address );
			$self->audit->log( event => 'agent.auth', instance => $name, ok => 0, remote => $self->tx->remote_address );
			$self->_error( 401, 'authentication failed' );
			return undef;
		}

		# The agent has switched to the key from a api_key_update job, so
		# the old one is retired.
		$schema->txn_by(
			'agent:' . $name,
			sub {
				$instance->update(
					{
						api_key         => $instance->api_key_pending,
						api_key_pending => undef,
						api_key_mtime   => \'now()',
					}
				);
			}
		);
		$self->app->log->info( 'API key for ' . $name . ' updated' );
		$self->audit->log( event => 'agent.api_key', instance => $name, ok => 1 );
	} ## end if ( !Monitoring::Sneck::DangerNoodle::key_matches...)

	if ( !$moved && defined( $instance->previous_name ) ) {
		$schema->txn_by(
			'agent:' . $name,
			sub {
				$instance->update( { previous_name => undef } );
			}
		);
		$self->app->log->info( $name . ' has switched to its new name' );
		$self->audit->log( event => 'agent.moved', instance => $name, ok => 1 );
	} ## end if ( !$moved && defined( $instance->previous_name...))

	$self->stash( instance  => $instance );
	$self->stash( full_name => $name );
	$self->stash( moved     => $moved );

	# Tells the agent its request reached DangerNoodle and was taken, not
	# a proxy in front replying, so it may switch to a new key, see AUTH.
	$self->res->headers->header( 'X-DangerNoodle-Name' => $name );

	return 1;
} ## end sub auth

=head2 poll

Updates the last seen time and, if sent, the hostname, agent version,
whether it runs as a fatpacked file and that file's SHA-256,
boot time, keyring, the job types the agent is limited to, and whether
it enforces signing and how many signatures it needs, and whether it
pulls its CMDB config and the revision it has. Returns tasks ready to
run and tasks to cancel, a paused instance getting none, and for a
agent pulling its CMDB config, the revision it should have. After a
move, C<name> carries the new slug, group, and instance until the agent
uses it.

=cut

sub poll {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	my $args     = $self->req->json // {};
	# anything but a hash, such as a JSON array, says nothing
	$args = {} if ref($args) ne 'HASH';

	my %update = ( lastseen => \'now()' );
	if ( defined( $args->{hostname} ) && !ref( $args->{hostname} ) ) {
		$update{hostname} = $args->{hostname};
	}
	if ( defined( $args->{version} ) && !ref( $args->{version} ) ) {
		$update{agent_version} = substr( $args->{version}, 0, 64 );
	}
	# Whether it runs as a fatpacked file and that file's SHA-256, see
	# AGENT UPDATES in Monitoring::Sneck::DangerNoodle::Jobs.
	if ( exists( $args->{fatpacked} ) ) {
		$update{agent_fatpacked}    = $args->{fatpacked} ? 1 : 0;
		$update{agent_build_sha256} = undef;
		if (   defined( $args->{build_sha256} )
			&& !ref( $args->{build_sha256} )
			&& $args->{build_sha256} =~ /\A[0-9a-f]{64}\z/ )
		{
			$update{agent_build_sha256} = $args->{build_sha256};
		}
	} ## end if ( exists( $args...))
	if ( exists( $args->{keyring} ) ) {
		my $keyring = $args->{keyring};
		if ( !defined($keyring) ) {
			$update{keyring_job_id}    = undef;
			$update{keyring_not_after} = undef;
		} elsif ( ref($keyring) eq 'HASH'
			&& defined( $keyring->{job_id} )
			&& $keyring->{job_id} =~ /\A[1-9][0-9]{0,17}\z/
			&& ( !defined( $keyring->{not_after} ) || $keyring->{not_after} =~ /\A[0-9]{1,12}\z/ ) )
		{
			$update{keyring_job_id}    = $keyring->{job_id};
			$update{keyring_not_after} = undef;
			if ( defined( $keyring->{not_after} ) ) {
				$update{keyring_not_after} = \[ 'to_timestamp(?)', $keyring->{not_after} ];
			}
		} ## end elsif ( ref($keyring) eq 'HASH' && defined( $keyring...))
	} ## end if ( exists( $args...))
	# Only moved when off by more than a minute, as Linux works its boot
	# time out from the clock, so it shifts with clock steps.
	if (   defined( $args->{boot_time} )
		&& !ref( $args->{boot_time} )
		&& $args->{boot_time} =~ /\A[1-9][0-9]{0,11}\z/ )
	{
		$update{boot_time} = \[
			'CASE WHEN boot_time IS NULL OR abs( extract( epoch FROM boot_time ) - ? ) > 60'
				. ' THEN to_timestamp(?) ELSE boot_time END',
			$args->{boot_time}, $args->{boot_time}
		];
	} ## end if ( defined( $args...))
	if ( exists( $args->{job_types} ) ) {
		my $job_types = $args->{job_types};
		if ( !defined($job_types) ) {
			$update{job_types} = undef;
		} elsif ( ref($job_types) eq 'ARRAY' ) {
			my $all_known = 1;
			foreach my $job_type ( @{$job_types} ) {
				if (
					  !defined($job_type)
					|| ref($job_type)
					|| (   !$Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{$job_type}
						&& !defined( Monitoring::Sneck::DangerNoodle::Units::unit_of($job_type) ) )
					)
				{
					$all_known = 0;
				}
			} ## end foreach my $job_type ( @{$job_types} )
			if ($all_known) {
				$update{job_types} = [ @{$job_types} ];
			}
		} ## end elsif ( ref($job_types) eq 'ARRAY' )
	} ## end if ( exists( $args...))
	# Whether the agent enforces signing and how many signatures it needs,
	# left as it was if not sent, so old agents stay unknown.
	if ( ref( $args->{signing} ) eq 'HASH' ) {
		my $enforced = $args->{signing}{enforced};
		my $required = $args->{signing}{required};
		if ( ref($enforced) && ref($enforced) =~ /Boolean\z/ ) {
			$enforced = $enforced ? 1 : 0;
		}
		if ( defined($enforced) && !ref($enforced) && $enforced =~ /\A[01]\z/ ) {
			$update{signing_enforced} = $enforced;
			$update{signing_required} = undef;
			if ( defined($required) && !ref($required) && $required =~ /\A[1-9][0-9]{0,8}\z/ ) {
				$update{signing_required} = $required;
			}
		}
	} ## end if ( ref( $args->{...}))
	# A agent pulling its CMDB config sends the revision it has, null for
	# none, noted as what it was pushed. One sending nothing gets
	# cmdb_push jobs instead.
	my $cmdb_pull = 0;
	if ( ref( $args->{cmdb} ) eq 'HASH' ) {
		$cmdb_pull = 1;
		my $revision = $args->{cmdb}{revision};
		if ( defined($revision) && ( ref($revision) || $revision !~ /\A[0-9a-f]{64}\z/ ) ) {
			$revision = undef;
		}
		$update{cmdb_pushed} = $revision;
	}
	$update{cmdb_pull} = $cmdb_pull;

	my $schema = $self->schema;
	$schema->txn_by(
		'agent:' . $self->stash('full_name'),
		sub {
			$instance->update( \%update );
		}
	);

	# A paused instance is handed nothing, so its tasks wait for it.
	my @pending_tasks = $schema->resultset('Task')->search(
		{
			'me.instance_id' => $instance->id,
			'me.state'       => 'pending',
			'me.released_at' => { '!=' => undef },
			'job.cancel'     => 0,
			-and             => [
				-or => [ { 'job.start'  => undef }, { 'job.start'  => { '<=', \'now()' } } ],
				-or => [ { 'job.expire' => undef }, { 'job.expire' => { '>',  \'now()' } } ],
			],
		},
		{ prefetch => 'job', order_by => 'me.id' }
	)->all;
	my @tasks;
	if ( !$instance->paused ) {
		foreach my $pending_task (@pending_tasks) {
			push(
				@tasks,
				{
					id       => $pending_task->id + 0,
					job_id   => $pending_task->job_id + 0,
					job_type => $pending_task->job->job_type,
				}
			);
		} ## end foreach my $pending_task (@pending_tasks)
	} ## end if ( !$instance->paused )

	my @cancel_ids = $schema->resultset('Task')->search(
		{
			'me.instance_id' => $instance->id,
			'me.state'       => 'picked_up',
			'job.cancel'     => 1,
		},
		{ join => 'job' }
	)->get_column('me.id')->all;
	my @cancel;
	foreach my $cancel_id (@cancel_ids) {
		push( @cancel, $cancel_id + 0 );
	}

	my %reply = (
		poll_interval => $self->dn->config->{poll_interval} + 0,
		tasks         => \@tasks,
		cancel        => \@cancel,
	);
	if ( $self->stash('moved') ) {
		$reply{name} = { slug => $instance->slug->name, group => $instance->group->name, instance => $instance->name };
	}
	# The revision a pulling agent should have, null for none, so it can
	# fetch or remove its copy. Paused instances and cmdb_push being off
	# get nothing, as for cmdb_push tasks.
	my $push_on = $self->dn->config->{cmdb_push} // 1;
	if ( $cmdb_pull && $push_on && !$instance->paused ) {
		my $system = $schema->resultset('CmdbSystem')
			->find( { instance_id => $instance->id }, { key => 'cmdb_systems_instance_id_key' } );
		my $revision;
		if ( defined($system) ) {
			$revision = $system->revision;
		}
		$reply{cmdb} = { revision => $revision };
	}

	return $self->render( json => \%reply );
} ## end sub poll

=head2 cmdb

Hands a agent pulling its CMDB config what a cmdb_push task would, see
L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>. 409 if the instance
is paused, 404 if C<cmdb_push> is off in the config.

=cut

sub cmdb {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	if ( $instance->paused ) {
		return $self->_error( 409, 'instance is paused' );
	}
	if ( !( $self->dn->config->{cmdb_push} // 1 ) ) {
		return $self->_error( 404, 'cmdb_push is off' );
	}

	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $self->schema,
		config => $self->dn->config,
		jobs   => $self->jobs
	);

	return $self->render( json => $cmdb->deliver( { job_type => 'cmdb_push' }, {}, $instance->id ) );
} ## end sub cmdb

=head2 safe_hostname

Returns the hostname if it is letters, digits, C<->, and dots, at most
253 characters, so it is safe to put in a command; otherwise undef.

    safe_hostname('web-01.example.org');    # 'web-01.example.org'
    safe_hostname('x; reboot');            # undef

=cut

sub safe_hostname {
	my ($hostname) = @_;

	return undef if !defined($hostname) || ref($hostname) || length($hostname) > 253;
	return $hostname
		if $hostname =~ /\A[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?)*\z/;

	return undef;
}

=head2 pickup

Claims a pending task and returns what is needed to run it, with the
secrets the job names and the CMDB configs it asks for filled in, see
L<Monitoring::Sneck::DangerNoodle::Secrets> and
L<Monitoring::Sneck::DangerNoodle::CMDB>. For a canary with a sneckary,
C<sneckary> and C<sneckary_timeout> are included. See
L<Monitoring::Sneck::DangerNoodle::Jobs/SNECKARY>.

A task of a delegated chain link gets C<for>, a hash of C<full_name>,
C<slug>, C<group>, C<instance>, and C<hostname> (null unless it passes
L</safe_hostname>, since it was reported by that instance's own agent)
of the instance it runs for. See
L<Monitoring::Sneck::DangerNoodle::Jobs/DELEGATES>.

For a signed job, what is filled in is checked against what its payload
pinned. If anything changed, the task is errored instead, saying what,
and 409 returned. See L<Monitoring::Sneck::DangerNoodle::Jobs/SIGNING>.

=cut

sub pickup {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	my $schema   = $self->schema;
	my $task_id  = $self->param('id');

	if ( $instance->paused ) {
		return $self->_error( 409, 'instance is paused' );
	}

	# Secrets are filled in before claiming, so a task whose secrets can't
	# be had is left pending, not handed out without them.
	my $pending = $schema->resultset('Task')
		->find( { id => $task_id, instance_id => $instance->id, state => 'pending' }, { prefetch => 'job' } );
	my $job_details;
	my $signed_payload;
	my $cron_payload;
	my $template_payload;
	if ( defined($pending) ) {
		my $target = first { $_->{id} == $instance->id } @{ $self->jobs->instances };
		$job_details = eval {
			my $secrets
				= Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $schema, config => $self->dn->config );
			$secrets->resolve( $pending->job->job_details, $target );
		};
		if ($EVAL_ERROR) {
			$self->app->log->error(
				'secrets for task ' . $task_id . ' of ' . $self->stash('full_name') . ': ' . $EVAL_ERROR );
			return $self->_error( 500, 'secrets for the task are not available' );
		}
		$job_details = eval {
			my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
				schema => $schema,
				config => $self->dn->config,
				jobs   => $self->jobs
			);
			$cmdb->deliver( $pending->job, $job_details, $instance->id );
		};
		if ($EVAL_ERROR) {
			$self->app->log->error(
				'CMDB config for task ' . $task_id . ' of ' . $self->stash('full_name') . ': ' . $EVAL_ERROR );
			return $self->_error( 500, 'the CMDB config for the task is not available' );
		}

		# Stops at the first that fails, leaving the rest undef.
		eval {
			$signed_payload   = $self->jobs->payload( $pending->job );
			$cron_payload     = $self->jobs->cron_payload( $pending->job );
			$template_payload = $self->jobs->template_payload( $pending->job );
		};
		if ($EVAL_ERROR) {
			$self->app->log->error(
				'signing payload for task ' . $task_id . ' of ' . $self->stash('full_name') . ': ' . $EVAL_ERROR );
			return $self->_error( 500, 'the signing payload for the task is not available' );
		}
		# A signed job runs with what was pinned when it was created, or its
		# cron or template was signed, so a secret or CMDB config changed
		# since errors the task.
		my @changed;
		foreach my $standing ( $cron_payload, $template_payload ) {
			next if !defined($standing);
			next if defined( $changed[0] );
			my $decoded = JSON->new->decode($standing);
			@changed = Monitoring::Sneck::DangerNoodle::Signing::server_data_changes(
				$decoded->{secrets},
				Monitoring::Sneck::DangerNoodle::Signing::server_data_hashes(
					$decoded->{salt}, $pending->job->job_details, $job_details
				)
			);
		} ## end foreach my $standing ( $cron_payload, $template_payload)
		if ( !defined( $changed[0] ) && defined( $pending->job->signing->[0] ) ) {
			@changed = $self->jobs->server_data_changes( $pending->job, $self->stash('full_name'), $job_details );
		}
		if ( defined( $changed[0] ) ) {
			my $reason = 'secrets or CMDB configs changed since the job was signed, ' . join( ', ', @changed );
			$self->_error_task( $pending, $reason );
			return $self->_error( 409, 'task ' . $task_id . ' not handed out, ' . $reason );
		}
	} ## end if ( defined($pending) )

	my $claimed = 0;
	$schema->txn_by(
		'agent:' . $self->stash('full_name'),
		sub {
			$claimed = $schema->resultset('Task')->search(
				{
					id          => $task_id,
					instance_id => $instance->id,
					state       => 'pending',
					released_at => { '!=' => undef },
					job_id      => {
						-in => $schema->resultset('Job')->search(
							{
								cancel => 0,
								-and   => [
									-or => [ { start  => undef }, { start  => { '<=', \'now()' } } ],
									-or => [ { expire => undef }, { expire => { '>',  \'now()' } } ],
								],
							}
						)->get_column('id')->as_query
					},
				}
			)->update( { state => 'picked_up', pickup_time => \'now()' } );
		}
	);

	# update returns the rows changed, "0E0" for none.
	if ( $claimed < 1 ) {
		return $self->_error( 409, 'task ' . $task_id . ' is not pending' );
	}

	my $task = $schema->resultset('Task')->find( $task_id, { prefetch => 'job' } );
	my $job  = $task->job;

	my %reply = (
		id          => $task->id + 0,
		job_id      => $job->id + 0,
		job_type    => $job->job_type,
		job_details => $job_details // $job->job_details,
		run_timeout => ( $job->run_timeout // $self->dn->config->{run_timeout} ) + 0,
		stream      => JSON::false(),
	);
	if ( $job->stream ) {
		$reply{stream} = JSON::true();
	}
	if ( defined($signed_payload) ) {
		$reply{signed} = {
			payload => $signed_payload,
			signatures => [ map { $_->{signature} } @{ $job->signing } ],
		};
	}
	if ( defined($cron_payload) ) {
		$reply{cron_signed} = {
			payload => $cron_payload,
			signatures => [ map { $_->{signature} } @{ $job->cron_signing } ],
		};
	}
	if ( defined($template_payload) ) {
		$reply{template_signed} = {
			payload => $template_payload,
			signatures => [ map { $_->{signature} } @{ $job->template_signing } ],
		};
	}
	if ( $self->jobs->expects_sneckary( $job, $task->stage ) ) {
		$reply{sneckary} = $job->sneckary;
		$reply{sneckary_timeout}
			= ( $job->sneckary_timeout // $Monitoring::Sneck::DangerNoodle::Jobs::SNECKARY_TIMEOUT ) + 0;
	}
	if ( defined( $task->for_instance_id ) ) {
		my $for = $schema->resultset('Instance')->find( $task->for_instance_id, { prefetch => [ 'slug', 'group' ] } );
		if ( defined($for) ) {
			$reply{for} = {
				full_name => full_name( $for->slug->name, $for->group->name, $for->name ),
				slug      => $for->slug->name,
				group     => $for->group->name,
				instance  => $for->name,
				hostname  => safe_hostname( $for->hostname ),
			};
		}
	} ## end if ( defined( $task->for_instance_id ) )

	my $cmdb = Monitoring::Sneck::DangerNoodle::CMDB->new(
		schema => $schema,
		config => $self->dn->config,
		jobs   => $self->jobs
	);
	my %job_columns = $job->get_inflated_columns;
	my $uses_cmdb;
	if ( $cmdb->uses_cmdb( \%job_columns ) ) {
		$uses_cmdb = 1;
	}
	$self->audit->log(
		event    => 'task.pickup',
		instance => $self->stash('full_name'),
		task_id  => $task->id,
		job_id   => $job->id,
		job_type => $job->job_type,
		secrets  => [ Monitoring::Sneck::DangerNoodle::Secrets::secret_names( $job->job_details ) ],
		cmdb     => $uses_cmdb,
		ok       => 1,
	);

	return $self->render( json => \%reply );
} ## end sub pickup

=head2 start

Records the time a task started.

=cut

sub start {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	my $schema   = $self->schema;
	my $args     = $self->req->json // {};

	my $start_time;
	if ( ref($args) eq 'HASH' ) {
		$start_time = $args->{start_time};
	}
	if ( !defined($start_time) || $start_time !~ /\A[0-9]+(?:\.[0-9]+)?\z/ ) {
		return $self->_error( 400, '"start_time" must be seconds since the epoch' );
	}

	my $updated = 0;
	$schema->txn_by(
		'agent:' . $self->stash('full_name'),
		sub {
			$updated = $schema->resultset('Task')->search(
				{
					id          => $self->param('id'),
					instance_id => $instance->id,
					state       => 'picked_up',
				}
			)->update( { start_time => \[ 'to_timestamp(?)', $start_time ] } );
		}
	);

	# update returns the rows changed, "0E0" for none.
	if ( $updated < 1 ) {
		return $self->_error( 409, 'task ' . $self->param('id') . ' is not picked up' );
	}

	return $self->render( json => { ok => 1 } );
} ## end sub start

=head2 finish

Saves the output of a task and its final state, and for a multi or
ensure task, how each step went, C<step_results>, see
L<Monitoring::Sneck::DangerNoodle::Jobs/clean_step_results>.

A task with a confirm window, see
L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>, also has
C<rolled_back>, C<1> if it rolled back or C<0> if it was confirmed, and
C<rollback_detail>, a short note of what happened, cut to 1000
characters. Both are accepted from any task, not only ones with a
confirm window.

C<changed>, C<1> or C<0>, says whether the task changed something.

=cut

sub finish {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	my $schema   = $self->schema;
	my $task_id  = $self->param('id');

	if ( $self->req->is_limit_exceeded ) {
		return $self->_error( 413, 'upload too large' );
	}

	my $state = $self->param('state') // '';
	if ( $state !~ /\A(?:ok|failed|errored|run_timed_out|canceled)\z/ ) {
		return $self->_error( 400, '"state" must be ok, failed, errored, run_timed_out, or canceled' );
	}
	my %values = ( state => $state, notify_time => \'now()' );

	my $exit = $self->param('exit');
	if ( defined($exit) && $exit ne '' ) {
		if ( $exit !~ /\A-?[0-9]+\z/ ) {
			return $self->_error( 400, '"exit" must be a integer' );
		}
		$values{exit} = $exit;
	}
	foreach my $time_field (qw(start_time end_time)) {
		my $time = $self->param($time_field);
		next if !defined($time);
		next if $time eq '';
		if ( $time !~ /\A[0-9]+(?:\.[0-9]+)?\z/ ) {
			return $self->_error( 400, '"' . $time_field . '" must be seconds since the epoch' );
		}
		$values{$time_field} = \[ 'to_timestamp(?)', $time ];
	}

	my $task
		= $schema->resultset('Task')->find( { id => $task_id, instance_id => $instance->id }, { prefetch => 'job' } );
	if ( !defined($task) || ( $task->state ne 'picked_up' && $task->state ne 'lost' ) ) {
		return $self->_error( 409, 'task ' . $task_id . ' is not picked up' );
	}

	if ( $self->jobs->expects_sneckary( $task->job, $task->stage ) ) {
		my $sneckary = $self->param('sneckary') // '';
		if ( $sneckary =~ /\A(?:passed|failed|timed_out)\z/ ) {
			$values{sneckary}        = $sneckary;
			$values{sneckary_detail} = $self->param('sneckary_detail');
		} else {
			$values{sneckary}        = 'failed';
			$values{sneckary_detail} = 'the agent did not check the sneckary';
		}
	} ## end if ( $self->jobs->expects_sneckary( $task->...))

	my $step_results = $self->param('step_results');
	if ( defined($step_results) && $step_results ne '' ) {
		if ( $task->job->job_type !~ /\A(?:multi|ensure)\z/ ) {
			return $self->_error( 400, '"step_results" is only for multi and ensure tasks' );
		}
		my $clean = eval { Monitoring::Sneck::DangerNoodle::Jobs::clean_step_results($step_results) };
		if ( !defined($clean) ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\s+\z//;
			return $self->_error( 400, $error );
		}
		# A resultset update does not deflate, so it goes in as JSON.
		$values{step_results} = JSON->new->canonical(1)->encode($clean);
	} ## end if ( defined($step_results) && $step_results...)

	my $changed = $self->param('changed');
	if ( defined($changed) && $changed ne '' ) {
		if ( $changed !~ /\A[01]\z/ ) {
			return $self->_error( 400, '"changed" must be 0 or 1' );
		}
		$values{changed} = $changed;
	}

	my $rolled_back = $self->param('rolled_back');
	if ( defined($rolled_back) && $rolled_back ne '' ) {
		if ( $rolled_back !~ /\A[01]\z/ ) {
			return $self->_error( 400, '"rolled_back" must be 0 or 1' );
		}
		$values{rolled_back} = $rolled_back;
	}
	my $rollback_detail = $self->param('rollback_detail');
	if ( defined($rollback_detail) && $rollback_detail ne '' ) {
		if ( length($rollback_detail) > $MAX_ROLLBACK_DETAIL ) {
			$rollback_detail = substr( $rollback_detail, 0, $MAX_ROLLBACK_DETAIL );
		}
		$values{rollback_detail} = $rollback_detail;
	}

	my $new_api_key = $self->param('new_api_key');
	if ( defined($new_api_key) ) {
		if ( $task->job->job_type ne 'api_key_update' || $state ne 'ok' ) {
			return $self->_error( 400, '"new_api_key" is only valid for successful api_key_update tasks' );
		}
		if ( length($new_api_key) < 32 ) {
			return $self->_error( 400, '"new_api_key" must be at least 32 characters' );
		}
	}

	my $dir = $self->dn->results_dir( $task->job_id, $task->id );
	eval { make_path( $dir, { mode => oct('0750') } ); };
	if ( !-d $dir ) {
		$self->app->log->error( 'failed to create ' . $dir . ': ' . ( $EVAL_ERROR || $OS_ERROR ) );
		return $self->_error( 500, 'failed to save results' );
	}
	# Hold the stream lock while replacing streamed output, and mark it
	# finished first so a stream can not append after.
	my $lock = _stream_lock( $dir, LOCK_EX );
	if ( !defined($lock) ) {
		return $self->_error( 500, 'failed to save results' );
	}
	write_file( File::Spec->catfile( $dir, '.finished' ), { err_mode => 'quiet' }, '' );
	foreach my $stream (qw(stdout stderr combined)) {
		my $upload = $self->req->upload($stream);
		my $path   = File::Spec->catfile( $dir, $stream );
		if ( defined($upload) ) {
			my $tmp = $path . '.tmp.' . $PID;
			eval {
				$upload->move_to($tmp);
				rename( $tmp, $path ) or die( 'rename failed: ' . $OS_ERROR );
			};
			if ($EVAL_ERROR) {
				unlink($tmp);
				$self->app->log->error( 'failed to save ' . $path . ': ' . $EVAL_ERROR );
				return $self->_error( 500, 'failed to save results' );
			}
			$values{ $stream . '_size' } = $upload->size;
		} else {
			unlink($path);
			$values{ $stream . '_size' } = 0;
		}
	} ## end foreach my $stream (qw(stdout stderr combined))
	close($lock);

	# The stdout of a inventory or sneck_fetch job is a report to store. If
	# it can't be stored, the task is errored with why added to stderr.
	my %report_kind = ( inventory => 'inventory', sneck_fetch => 'sneck' );
	my $kind        = $report_kind{ $task->job->job_type };
	if ( defined($kind) && $state eq 'ok' ) {
		my $error = $self->_apply_report_file( $kind, File::Spec->catfile( $dir, 'stdout' ) );
		if ( defined($error) ) {
			$values{state} = 'errored';
			foreach my $stream (qw(stderr combined)) {
				my $path = File::Spec->catfile( $dir, $stream );
				if ( open( my $fh, '>>', $path ) ) {
					print $fh "\ndangernoodle: failed to store " . $kind . ' results: ' . $error . "\n";
					close($fh);
				}
				$values{ $stream . '_size' } = -s $path;
			}
		} ## end if ( defined($error) )
	} ## end if ( defined($kind) && $state eq 'ok' )

	# A config task that went fine is checked against the inventory its
	# agent sends after, see VERIFYING in Monitoring::Sneck::DangerNoodle::Jobs.
	if ( $values{state} eq 'ok'
		&& Monitoring::Sneck::DangerNoodle::Jobs::verify_vars( $task->job->job_type, $task->job->job_details ) )
	{
		$values{verify} = 'pending';
	}

	my $updated = 0;
	$schema->txn_by(
		'agent:' . $self->stash('full_name'),
		sub {
			$updated = $schema->resultset('Task')->search(
				{
					id          => $task->id,
					instance_id => $instance->id,
					state       => [ 'picked_up', 'lost' ],
				}
			)->update( \%values );
			if ( $updated && $updated > 0 && defined($new_api_key) ) {
				$instance->update( { api_key_pending => Monitoring::Sneck::DangerNoodle::hash_key($new_api_key) } );
			}
			# How long since its CMDB was last put on whole.
			if (   $updated
				&& $updated > 0
				&& $values{state} eq 'ok'
				&& $task->job->job_type eq 'ensure'
				&& !( ref( $task->job->job_details ) eq 'HASH' && $task->job->job_details->{dry_run} ) )
			{
				$instance->update( { last_ensure_ok => \'now()' } );
			}
		}
	);

	# update returns the rows changed, "0E0" for none.
	if ( $updated < 1 ) {
		return $self->_error( 409, 'task ' . $task_id . ' is not picked up' );
	}

	$self->audit->log(
		event       => 'task.finish',
		instance    => $self->stash('full_name'),
		task_id     => $task->id,
		job_id      => $task->job_id,
		state       => $values{state},
		exit        => $values{exit},
		sneckary    => $values{sneckary},
		changed     => $values{changed},
		rolled_back => $values{rolled_back},
		ok          => 1,
	);

	return $self->render( json => { ok => 1 } );
} ## end sub finish

=head2 stream

WebSocket for streaming task output. See
L<Monitoring::Sneck::DangerNoodle::Web/GET /api/v1/task/:id/stream>.

=cut

sub stream {
	my ($self) = @_;

	my $instance = $self->stash('instance');
	my $task_id  = $self->param('id');
	my $task     = $self->schema->resultset('Task')
		->find( { id => $task_id, instance_id => $instance->id }, { prefetch => 'job' } );
	if ( !defined($task) || $task->state ne 'picked_up' ) {
		return $self->_error( 409, 'task ' . $task_id . ' is not picked up' );
	}
	if ( !$task->job->stream ) {
		return $self->_error( 403, 'job ' . $task->job_id . ' did not ask for streaming' );
	}

	my $dir = $self->dn->results_dir( $task->job_id, $task->id );
	eval { make_path( $dir, { mode => oct('0750') } ); };
	if ( !-d $dir ) {
		$self->app->log->error( 'failed to create ' . $dir . ': ' . ( $EVAL_ERROR || $OS_ERROR ) );
		return $self->_error( 500, 'failed to create the results dir' );
	}
	if ( -e File::Spec->catfile( $dir, '.finished' ) ) {
		return $self->_error( 409, 'task ' . $task_id . ' has finished' );
	}

	# Held for as long as the connection is open, so a second connection
	# for the task, possibly in another worker, is refused.
	my $connection_lock = _stream_lock( $dir, LOCK_EX | LOCK_NB, '.stream.connection' );
	if ( !defined($connection_lock) ) {
		return $self->_error( 409, 'task ' . $task_id . ' is already being streamed' );
	}

	my $max_upload = $self->dn->config->{max_upload};
	my $full_name  = $self->stash('full_name');
	my $schema     = $self->schema;
	my $log        = $self->app->log;

	$self->inactivity_timeout(600);

	my $send_have = sub {
		my %have;
		foreach my $stream (qw(stdout stderr combined)) {
			my $size = -s File::Spec->catfile( $dir, $stream ) // 0;
			$have{$stream} = $size + 0;
		}
		$self->send( { json => { have => \%have } } );
	};
	my $stop = sub {
		my ($reason) = @_;
		$self->send( { json => { stop => $reason } } );
		# Not $self->finish, which is the finish route of this controller.
		$self->tx->finish(1000) if defined( $self->tx );
	};

	# Stop once the task is no longer running, such as when canceled and
	# the agent never got to the finish upload.
	my $check = Mojo::IOLoop->recurring(
		10 => sub {
			my $state = eval { $schema->resultset('Task')->find($task_id)->state };
			if ( !defined($state) ) {
				$state = '';
			}
			$stop->('task is no longer picked up') if $state ne 'picked_up';
		}
	);

	$self->on(
		json => sub {
			my ( $ws, $message ) = @_;

			if (   ref($message) ne 'HASH'
				|| !defined( $message->{stream} )
				|| $message->{stream} !~ /\A(?:stdout|stderr|combined)\z/
				|| !defined( $message->{offset} )
				|| $message->{offset} !~ /\A[0-9]+\z/
				|| !defined( $message->{data} )
				|| ref( $message->{data} ) )
			{
				return $stop->('bad message');
			} ## end if ( ref($message) ne 'HASH' || !defined( ...))

			my $lock = _stream_lock( $dir, LOCK_EX );
			return $stop->('failed to lock the results dir') if !defined($lock);
			if ( -e File::Spec->catfile( $dir, '.finished' ) ) {
				close($lock);
				return $stop->('task has finished');
			}

			my $path = File::Spec->catfile( $dir, $message->{stream} );
			my $size = -s $path // 0;
			if ( $message->{offset} != $size ) {
				close($lock);
				return $send_have->();
			}

			my $data = decode_base64( $message->{data} );
			if ( $size + length($data) > $max_upload ) {
				close($lock);
				return $stop->('max_upload reached');
			}

			my $appended = 0;
			if ( open( my $fh, '>>:raw', $path ) ) {
				if ( print {$fh} $data ) {
					if ( close($fh) ) {
						$appended = 1;
					}
				}
			}
			close($lock);
			if ( !$appended ) {
				$log->error( 'failed to append to ' . $path . ': ' . $OS_ERROR );
				return $stop->('failed to save output');
			}
		}
	);

	$self->on(
		finish => sub {
			Mojo::IOLoop->remove($check);
			close($connection_lock);
		}
	);

	$log->info( 'streaming task ' . $task_id . ' from ' . $full_name );
	$send_have->();

	return;
} ## end sub stream

# _stream_lock
#
# Opens and flocks a lock file in a results dir.
#
# Args...
#   - dir :: The results dir of the task.
#   - mode :: The flock mode, such as LOCK_EX or LOCK_EX | LOCK_NB.
#   - name :: The lock file name. Default is '.stream.lock', which guards
#     appending and replacing the output files.
#
# Returns the locked file handle, which unlocks when closed, or undef if
# the lock could not be had.
#
# Example...
#   my $lock = _stream_lock( $dir, LOCK_EX ) // die 'no lock';
#   ...
#   close($lock);
sub _stream_lock {
	my ( $dir, $mode, $name ) = @_;

	my $lock_name = $name // '.stream.lock';
	my $fh;
	if ( !open( $fh, '>>', File::Spec->catfile( $dir, $lock_name ) ) ) {
		return undef;
	}
	if ( !flock( $fh, $mode ) ) {
		close($fh);
		return undef;
	}

	return $fh;
} ## end sub _stream_lock

=head2 inventory

Stores an inventory report pushed by the agent.

=cut

sub inventory {
	my ($self) = @_;

	return $self->_push('inventory');
}

=head2 sneck

Stores a sneck cache pushed by the agent.

=cut

sub sneck {
	my ($self) = @_;

	return $self->_push('sneck');
}

=head2 ping

Checks the agent can reach the server and its API key works, changing
nothing, not even the last seen time. Used by an agent's self test.
Returns C<ok> and C<full_name>.

=cut

sub ping {
	my ($self) = @_;

	return $self->render( json => { ok => JSON::true(), full_name => $self->stash('full_name') } );
}

=head2 agent_build

Sends a agent build by its SHA-256, as a file. Only to a agent with a
picked up task of a agent_update job handing out that build, so builds
are only fetched for updating. 404 otherwise, or if the build is gone.

=cut

sub agent_build {
	my ($self) = @_;

	my $sha256   = $self->stash('sha256');
	my $instance = $self->stash('instance');
	my $schema   = $self->schema;

	my $wanted = $schema->resultset('Task')->search(
		{
			'me.instance_id' => $instance->id,
			'me.state'       => 'picked_up',
			'job.job_type'   => 'agent_update',
			-and             => [ \[ q{job.job_details->>'sha256' = ?}, $sha256 ] ],
		},
		{ join => 'job' }
	)->count;
	if ( !$wanted ) {
		return $self->_error( 404, 'no picked up agent_update task for that build' );
	}

	my $build  = $schema->resultset('AgentBuild')->search( { sha256 => $sha256, state => 'ok' } )->first;
	my $builds = Monitoring::Sneck::DangerNoodle::AgentBuilds->new( schema => $schema, config => $self->dn->config );
	if ( !defined($build) || !-f $builds->path_for($sha256) ) {
		return $self->_error( 404, 'that build is gone' );
	}

	$self->res->headers->content_type('application/octet-stream');
	return $self->reply->file( $builds->path_for($sha256) );
} ## end sub agent_build

# _push
#
# Handles a report pushed by the agent as the JSON body.
#
# Args...
#   - kind :: 'inventory' or 'sneck'.
#
# Returns the rendered response. 400 with the error if the report is not
# valid, 413 if too large.
#
# Example...
#   return $self->_push('sneck');
sub _push {
	my ( $self, $kind ) = @_;

	if ( $self->req->is_limit_exceeded ) {
		return $self->_error( 413, $kind . ' report too large' );
	}

	my $report = $self->req->json;
	if ( ref($report) ne 'HASH' ) {
		return $self->_error( 400, 'body must be a JSON object' );
	}

	my $changes = eval { $self->_store( $kind, $report ) };
	if ( !defined($changes) ) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		$self->app->log->warn( $kind . ' from ' . $self->stash('full_name') . ' refused: ' . $error );
		return $self->_error( 400, $error );
	}

	return $self->render( json => { ok => 1, changes => $changes } );
} ## end sub _push

# _store
#
# Stores a decoded report for the authenticated instance.
#
# Args...
#   - kind :: 'inventory' for a inventory report, or 'sneck' for a sneck
#     cache.
#   - report :: The decoded JSON.
#
# Returns the changes hash ref from the apply method of
# Monitoring::Sneck::DangerNoodle::Inventory or
# Monitoring::Sneck::DangerNoodle::Sneck. Dies if it is not valid.
#
# If a inventory changes the OS, OS release, or kernel, the central
# waivers of the instance are worked out again, as they may match on
# those.
#
# Example...
#   my $changes = $self->_store( 'sneck', $cache );
sub _store {
	my ( $self, $kind, $report ) = @_;

	my $who         = 'agent:' . $self->stash('full_name');
	my $instance_id = $self->stash('instance')->id;
	my $jobs  = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $self->schema, config => $self->dn->config );
	my $sneck = Monitoring::Sneck::DangerNoodle::Sneck->new( schema => $self->schema, jobs => $jobs );

	if ( $kind eq 'inventory' ) {
		my $os_before = $self->_os_of($instance_id);
		my $inventory
			= Monitoring::Sneck::DangerNoodle::Inventory->new( schema => $self->schema, config => $self->dn->config );
		my $changes = $inventory->apply( $instance_id, $report, $who );
		$self->app->log->warn( $self->stash('full_name') . ': ' . $_ ) foreach @{ $changes->{warnings} // [] };
		$changes->{hosts} = { changed => scalar( keys( %{ $inventory->link_hosts($instance_id) } ) ) };
		if ( $self->_os_of($instance_id) ne $os_before ) {
			$sneck->reapply_waivers( [$instance_id], $who );
		}
		return $changes;
	} ## end if ( $kind eq 'inventory' )

	return $sneck->apply( $instance_id, $report, $who );
} ## end sub _store

# _os_of
#
# Gets the OS, OS release, and kernel from the inventory of a instance,
# as one string for checking if any of them changed.
#
# Args...
#   - instance_id :: The instance ID.
#
# Returns the three joined by a null, with missing ones as empty
# strings, or a empty string if it has no inventory.
#
# Example...
#   $self->_os_of(4);    # "freebsd\0FreeBSD 14.3-RELEASE-p4\014.3-RELEASE-p4"
sub _os_of {
	my ( $self, $instance_id ) = @_;

	my $system = $self->schema->resultset('InvAreaSystem')->find( { instance_id => $instance_id } );
	return '' if !defined($system);

	my $os         = $system->os         // '';
	my $os_release = $system->os_release // '';
	my $kernel     = $system->kernel     // '';

	return join( "\0", $os, $os_release, $kernel );
} ## end sub _os_of

# _apply_report_file
#
# Reads a report from a file, such as the stdout of a inventory or
# sneck_fetch task, and stores it for the authenticated instance.
#
# Args...
#   - kind :: 'inventory' or 'sneck'.
#   - path :: Path to the file holding the JSON.
#
# Returns undef on success, or a error message.
#
# Example...
#   my $error = $self->_apply_report_file( 'sneck', '/var/db/dangernoodle/results/4-9/stdout' );
sub _apply_report_file {
	my ( $self, $kind, $path ) = @_;

	my $raw = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($raw) ) {
		return 'failed to open ' . $path . ': ' . $OS_ERROR;
	}

	my $report = eval { JSON->new->utf8->decode($raw) };
	if ( !defined($report) ) {
		return 'stdout is not valid JSON';
	}

	my $changes = eval { $self->_store( $kind, $report ) };
	if ( !defined($changes) ) {
		my $error = $EVAL_ERROR;
		$error =~ s/\n+\z//;
		return $error;
	}

	return undef;
} ## end sub _apply_report_file

# _error
#
# Renders a JSON error.
#
# Args...
#   - status :: The HTTP status code, such as 409.
#   - message :: The error message.
#
# Returns what render returns.
#
# Example...
#   return $self->_error( 409, 'task 4 is not pending' );
#   # 409 {"error":"task 4 is not pending"}
sub _error {
	my ( $self, $status, $message ) = @_;

	return $self->render( status => $status, json => { error => $message } );
}

# _error_task
#
# Marks a pending task errored without handing it out, with why as its
# stderr and combined output, so it shows in the job's results.
#
# Args...
#   - task :: The Task row, with its job.
#   - reason :: Why, without secret values.
#
# Returns nothing. Logs if the output can not be written, and still
# errors the task.
#
# Example...
#   $self->_error_task( $task, 'secrets or CMDB configs changed since the job was signed, env DB_PASS changed' );
sub _error_task {
	my ( $self, $task, $reason ) = @_;

	my $message = 'dangernoodle: ' . $reason . "\n";
	my %values  = ( state => 'errored', notify_time => \'now()', stdout_size => 0 );
	my $dir     = $self->dn->results_dir( $task->job_id, $task->id );
	eval { make_path( $dir, { mode => oct('0750') } ); };
	foreach my $stream (qw(stderr combined)) {
		my $path = File::Spec->catfile( $dir, $stream );
		if ( write_file( $path, { err_mode => 'quiet' }, $message ) ) {
			$values{ $stream . '_size' } = length($message);
		} else {
			$self->app->log->error( 'failed to write ' . $path . ': ' . $OS_ERROR );
		}
	}

	my $schema = $self->schema;
	$schema->txn_by(
		'agent:' . $self->stash('full_name'),
		sub {
			$schema->resultset('Task')->search( { id => $task->id, state => 'pending' } )->update( \%values );
		}
	);
	$self->app->log->warn( 'task ' . $task->id . ' of ' . $self->stash('full_name') . ' errored, ' . $reason );
	$self->audit->log(
		event    => 'task.refused',
		instance => $self->stash('full_name'),
		task_id  => $task->id,
		job_id   => $task->job_id,
		reason   => $reason,
		ok       => 0,
	);

	return;
} ## end sub _error_task

1;

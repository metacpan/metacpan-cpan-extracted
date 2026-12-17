package Monitoring::Sneck::DangerNoodle::Web;

use Mojo::Base 'Mojolicious';
use English qw(-no_match_vars);
use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Audit;
use Monitoring::Sneck::DangerNoodle::Syslog;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Web - the DangerNoodle HTTP(S) endpoint for agents

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    mojo_dangernoodle prefork -l 'https://*:5443?cert=/path/cert.pem&key=/path/key.pem'

=head1 DESCRIPTION

A L<Mojolicious> app. The config file is read from
C<DANGERNOODLE_CONFIG> or the default, as described in
L<Monitoring::Sneck::DangerNoodle>.

It does not migrate the database. The management daemon does that.

Requests are logged in the combined format to C<access_log_dir>, by
default C</var/log/dangernoodle/access.log-YYYY-MM-DD>. See
L<Monitoring::Sneck::DangerNoodle::Web::AccessLog>.

=head1 REVERSE PROXY

By default the client address is that of the connection, which behind
a reverse proxy is the proxy. It shows up in the access log and in
warnings about bad API keys. Mojolicious can take it from the
C<X-Forwarded-For> header instead, set via one of the environment
variables below. The rc files in the dist have settings for both.

- C<MOJO_TRUSTED_PROXIES> :: Comma separated addresses or CIDR networks
of the proxies, such as C<127.0.0.1,::1> or C<10.0.0.0/8>. The headers
are only used for connections from them. The client address is the last
address in C<X-Forwarded-For> that is not one of them, so a chain of
trusted proxies works and a client cannot fake its address by sending
the header itself. Prefer this one.

- C<MOJO_REVERSE_PROXY> :: If true, the headers are used for every
connection, the client address being the last entry of
C<X-Forwarded-For>. Anyone who can reach the endpoint directly can then
set the address they are logged as. Only use it if nothing but the
proxy can reach the endpoint.

Either one also takes C<https> from C<X-Forwarded-Proto> as the
scheme.

The proxy must add the client to C<X-Forwarded-For>, such as via
C<proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;> for
nginx, and pass WebSocket upgrades for
C</api/v1/task/:id/stream> if streaming is used. As agents send their
API key with every request, the proxy should serve HTTPS, and the
endpoint should only listen where the proxy can reach it, such as
C<-l http://127.0.0.1:8080>.

=head1 AUTH

Every route other than C</api/v1/register> needs the headers below.

- X-DangerNoodle-Name :: The full name, C<$slug:$group:$instance>.

- X-DangerNoodle-API-Key :: The API key.

The key is checked against the SHA-256 hash stored for the instance. If
it matches the pending key from a api_key_update job instead, the
pending key replaces the old one.

Failed auth returns 401.

A request that passes auth gets C<X-DangerNoodle-Name> back, the name it
sent, on whatever the route then returns, so the agent can tell its key
was taken by DangerNoodle rather than a proxy in front of it. The agent
only switches to a new key once a reply has it.

=head1 ROUTES

All bodies and responses are JSON unless noted. Errors are returned as
C<{"error":"..."}>.

=head2 POST /api/v1/register

Takes C<registration_key>, C<slug>, C<group>, C<instance>, C<api_key>,
C<hostname>, and C<reregister>. The API key must be at least 32
characters. The slug and group must already exist.

Returns C<full_name> and C<poll_interval>. 403 for a bad, expired, used
up, or out of scope registration key. 409 if the instance exists and
reregistering was not asked for or is not allowed by the key.

=head2 POST /api/v1/poll

Takes C<hostname>. Updates the last seen time and hostname. Agents
also send C<version>, C<job_types> if limited, and C<keyring>, a hash of
the C<job_id> of the keyring_update job they last installed and its
C<not_after>, or null for none. C<boot_time>, seconds since the epoch,
replaces the stored one unless within a minute of it. C<signing>, a hash
of C<enforced>, 1 or 0 for whether the agent enforces signing, and
C<required>, how many signatures it needs, is kept as sent. C<cmdb>, a
hash of C<revision>, the revision of the CMDB config the agent has, or
null for none, says it pulls its config, so sync makes it no cmdb_push
jobs. See L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>.
C<fatpacked>, 1 or 0 for whether the agent runs as a fatpacked file, and
C<build_sha256>, that file's SHA-256, are kept for agent_update jobs.
See L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.

Returns C<poll_interval>, C<tasks>, an array of pending tasks ready to
run as hashes with C<id>, C<job_id>, and C<job_type>, and C<cancel>, an
array of IDs of picked up tasks whose job was canceled. A paused
instance gets no tasks. After an instance move, C<name>, a hash of the
new C<slug>, C<group>, and C<instance>, is returned until the agent
uses it. For a agent that sent C<cmdb>, C<cmdb>, a hash of C<revision>,
that of its system's config, or null if it has none, so the agent can
fetch or remove its copy. Left out for a paused instance or with
C<cmdb_push> off.

=head2 POST /api/v1/cmdb

Returns the instance's CMDB config as a cmdb_push task's C<job_details>
would have it, C<files>, C<full_name>, and C<revision>, or C<remove>,
true, if it has no system. 409 if the instance is paused, 404 with
C<cmdb_push> off.

=head2 POST /api/v1/task/:id/pickup

Claims a pending task. Returns C<id>, C<job_id>, C<job_type>,
C<job_details>, C<run_timeout>, and C<stream>, true if the job wants
its output streamed. A task of a delegated chain link gets C<for>, a
hash of C<full_name>, C<slug>, C<group>, C<instance>, and C<hostname>
(null unless it looks like a hostname) of the instance it runs for.
Canaries that must pass a sneckary get C<sneckary> and
C<sneckary_timeout>.

409 if the task is no longer pending, the job was canceled, the
instance is paused, or, for a signed job, any secret or CMDB config its
payload pins changed since it was created, in which case the task is
also errored.

Jobs with a signing payload get C<signed>, a hash of C<payload>, the
exact string signed, and C<signing>, an array of hashes of C<signature>
and C<fingerprint>. Agents enforcing signatures run what the payload
says, only taking the secret values and CMDB configs it pins from
C<job_details>. Jobs made by a signed cron also get C<cron_signed>, the
same for the cron's payload and signatures. See
L<Monitoring::Sneck::DangerNoodle::Cron/SIGNING>. Jobs covered by a
signed template get C<template_signed>, the same for the template's.
See L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING> and
L<Monitoring::Sneck::DangerNoodle::Signing>.

=head2 POST /api/v1/task/:id/start

Takes C<start_time> in seconds since the epoch. Records when it started.

=head2 POST /api/v1/task/:id/finish

Multipart form with the fields below.

- state :: One of ok, failed, errored, run_timed_out, or canceled.

- exit :: The exit code, if any.

- start_time :: Seconds since the epoch.

- end_time :: Seconds since the epoch.

- new_api_key :: Only for api_key_update tasks with a state of ok.

- changed :: 1 if the task changed something, such as installing a
package or writing a file, else 0. A dry run changes nothing.

- rolled_back :: For a task with a confirm window, 1 if it rolled back,
or 0 if it was confirmed. Not sent otherwise. See
L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>.

- rollback_detail :: For a task with a confirm window, a short note of
how it went. Cut to 1000 characters.

- step_results :: For multi and ensure tasks, how each step went. See
L<Monitoring::Sneck::DangerNoodle::Jobs/clean_step_results>.

- sneckary, sneckary_detail :: For a canary that must pass a sneckary,
C<passed>, C<failed>, or C<timed_out>, and a short note of how it went.
Left out, it counts as failed.

- stdout, stderr, combined :: File uploads of the output.

Accepted for tasks that are picked up or were marked lost. 409
otherwise.

For inventory tasks with a state of ok, stdout is stored as an inventory
report. For sneck_fetch tasks, it is stored as a sneck cache. If
storing either fails, the task is stored as errored with the reason
added to stderr.

The uploaded output replaces anything streamed for the task.

=head2 GET /api/v1/task/:id/stream

WebSocket for streaming the output of a picked up task as it runs.
Refused with 403 unless the job asked for streaming, 409 if the task is
not picked up or is already being streamed.

Streamed output is appended to the result files, so it can be read via
C<dangernoodle job output --follow> while the task runs. Once the task
finishes, the upload replaces it. Messages are JSON text frames.

- {"have":{"stdout":N,"stderr":N,"combined":N}} :: To the agent, on
connect and when a chunk does not start where expected. How many bytes
of each stream are saved.

- {"stream":"stdout","offset":N,"data":"..."} :: From the agent. Base64
of the next bytes of a stream, starting at byte offset N.

- {"stop":"reason"} :: To the agent, before closing. Sent when the task
is no longer picked up, or C<max_upload> would be passed.

=head2 POST /api/v1/inventory

Takes an inventory report, as described in
L<Monitoring::Sneck::DangerNoodle::Inventory>, and stores it for the
instance. Returns C<changes>, the counts per type. 400 if the report is
invalid.

=head2 POST /api/v1/sneck

Takes a sneck cache, the JSON written by L<Monitoring::Sneck>, and
stores its check and compliance results for the instance, as described
in L<Monitoring::Sneck::DangerNoodle::Sneck>. Returns C<changes>, the
counts for checks and compliance. 400 if the cache is invalid.

=head2 POST /api/v1/ping

Checks the agent can reach the server and its API key works, changing
nothing, not even the last seen time. Returns C<ok> and C<full_name>.
Used by the agent's self test.

=head2 GET /api/v1/agent_build/:sha256

Sends the agent build with that SHA-256 as a file. Only for a agent with
a picked up task of a agent_update job handing it out, 404 otherwise.
See L<Monitoring::Sneck::DangerNoodle::Jobs/AGENT UPDATES>.

=cut

# Syslog priorities for Mojo::Log levels.
my %MOJO_PRIORITIES
	= ( trace => 'debug', debug => 'debug', info => 'info', warn => 'warning', error => 'err', fatal => 'crit' );

sub startup {
	my ($self) = @_;

	my $dn = Monitoring::Sneck::DangerNoodle->new;
	$self->helper( dn => sub { return $dn } );

	$self->helper( schema => sub { return $dn->schema } );

	# One per process, as the server may fork workers after startup.
	my %audit;
	$self->helper(
		audit => sub {
			$audit{$PID} //=
				Monitoring::Sneck::DangerNoodle::Audit->new( config => $dn->config, process => 'endpoint' );
			return $audit{$PID};
		}
	);

	# Logs go to syslog as syslog_ident, and to STDERR too only if it is a
	# terminal, so daemon(8) or systemd do not pass them on a second time.
	if ( $dn->config->{syslog_logs} ) {
		my $ident    = $dn->config->{syslog_ident};
		my $facility = $dn->config->{syslog_facility};
		$self->log->unsubscribe('message') if !-t STDERR;    ## no critic (InputOutput::ProhibitInteractiveTest)
		$self->log->on(
			message => sub {
				my ( $log, $level, @lines ) = @_;
				Monitoring::Sneck::DangerNoodle::Syslog::send_line(
					$ident, $facility,
					$MOJO_PRIORITIES{$level} // 'info',
					join( ' ', @lines )
				);
			}
		);
	} ## end if ( $dn->config->{syslog_logs} )

	my $jobs;
	$self->helper(
		jobs => sub {
			$jobs //= Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $dn->schema, config => $dn->config );
			return $jobs;
		}
	);

	$self->max_request_size( $dn->config->{max_upload} );
	$self->secrets( [ Monitoring::Sneck::DangerNoodle::generate_key() ] );
	$self->sessions->cookie_name('dangernoodle');

	if ( $dn->config->{access_log_dir} ne '' ) {
		$self->plugin(
			'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => {
				dir  => $dn->config->{access_log_dir},
				keep => $dn->config->{prune_access_log},
			}
		);
	}

	my $routes = $self->routes;
	$routes->add_type( sha256 => qr/[0-9a-f]{64}/ );
	$routes->namespaces( ['Monitoring::Sneck::DangerNoodle::Web::Controller'] );

	my $api = $routes->any('/api/v1');
	$api->post('/register')->to('Agent#register');

	my $auth = $api->under('/')->to('Agent#auth');
	$auth->post('/poll')->to('Agent#poll');
	$auth->post('/cmdb')->to('Agent#cmdb');
	$auth->post('/task/<id:num>/pickup')->to('Agent#pickup');
	$auth->post('/task/<id:num>/start')->to('Agent#start');
	$auth->post('/task/<id:num>/finish')->to('Agent#finish');
	$auth->websocket('/task/<id:num>/stream')->to('Agent#stream');
	$auth->post('/inventory')->to('Agent#inventory');
	$auth->post('/sneck')->to('Agent#sneck');
	$auth->post('/ping')->to('Agent#ping');
	$auth->get('/agent_build/<sha256:sha256>')->to('Agent#agent_build');

	return;
} ## end sub startup

1;

package Monitoring::Sneck::DangerNoodle::RepoJobs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use Digest::SHA    qw(sha256_hex);
use File::Basename qw(basename dirname);
use File::Slurp    qw(read_file);
use File::Spec;
use JSON                                   ();
use MIME::Base64                           qw(encode_base64);
use POSIX                                  ();
use Monitoring::Sneck::DangerNoodle::Names qw(valid_name strip_error);
use Monitoring::Sneck::DangerNoodle::YAML  qw(load_yaml);
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Cron;
use Monitoring::Sneck::DangerNoodle::Target;

=head1 NAME

Monitoring::Sneck::DangerNoodle::RepoJobs - job templates and crons kept in files_dir, and their signatures

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The file a template's dir holds it in.
our $JOB_FILE = 'job.yaml';

# The file a cron's dir holds it in.
our $CRON_FILE = 'cron.yaml';

# The largest file read, the YAML file or one it bundles, in bytes.
our $MAX_FILE = 1048576;

# Keys that are booleans, made 1 or 0 by _flag.
our @FLAG_KEYS = qw(group_targets_primary_only needs_reboot stream skip_offline cmdb_env allow_missing_cmdb enabled
	catch_up allow_overlap);

# The same for job details: those in
# %Monitoring::Sneck::DangerNoodle::Jobs::BOOL_KEYS, plus keys matching this,
# the allow_ flags a unit from another distro takes, as
# Monitoring::Sneck::DangerNoodle::Jobs::validate_details takes them.
our $OUTSIDE_FLAG = qr/\Aallow_[a-z0-9_]{1,40}\z/;

# Keys naming files in the same dir, to the job detail they fill in.
our %FILE_KEYS = ( script_file => 'script', yaml_file => 'yaml', files => 'files' );

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::RepoJobs;

    my $repo   = Monitoring::Sneck::DangerNoodle::RepoJobs->new( schema => $schema, config => $config, jobs => $jobs,
        templates => $templates, cron => $cron );
    my $report = $repo->sync( who => 'files-sync' );

    # what to sign for a template, from a checkout, with no server
    my $payload = Monitoring::Sneck::DangerNoodle::RepoJobs::dir_payload('/srv/dn-files/jobs/restart-web');

=head1 DESCRIPTION

Job templates and crons can be kept in C<files_dir>, along with the
static files and Template Toolkit templates of
L<Monitoring::Sneck::DangerNoodle::ManagedFiles>, so they are reviewed
and changed in git, then synced.

    files_dir/
      jobs/restart-web/job.yaml
      jobs/restart-web/restart.sh
      jobs/restart-web/job.yaml.jdoe.sig
      crons/nightly-backup/cron.yaml
      crons/nightly-backup/backup.sh

=head2 Templates

Each dir under C<jobs> is a template, named after the dir and defined
by its C<job.yaml>, see L<Monitoring::Sneck::DangerNoodle::YAML>. It has the same keys as a template in a C<config
export>,
see L<Monitoring::Sneck::DangerNoodle::Templates/clean_values>, such as
C<job_type>, C<job_details>, C<group_targets>, and C<run_timeout>, plus
C<sign_until> and C<min_interval> for signing it, and these for files in
its dir:

- script_file :: The script, for script jobs.

- yaml_file :: The playbook, for ansible jobs.

- files :: List of extra files to add, by name.

    job_type: shell
    group_targets: [ web ]
    group_targets_primary_only: true
    run_timeout: 120
    sign_until: "2027-06-30"
    job_details:
      run: service nginx restart

The steps of a multi template may each have these too, read into that
step's details:

    job_type: multi
    job_details:
      steps:
        - name: backup
          job_type: script
          script_file: backup.sh
        - name: upgrade
          job_type: package_upgrade

Files not named are ignored. Names may not have C</> or start with C<.>,
and symlinks are refused. C<job.yaml> is the whole template: a key left
out takes its default, not what the template had before.

=head2 Crons

Each dir under C<crons> is a cron, named after the dir and defined by
its C<cron.yaml>, with the keys of a cron in a C<config export>, see
L<Monitoring::Sneck::DangerNoodle::Cron/clean_values>, such as
C<schedule>, C<timezone>, and C<template>, the template it uses by name,
plus the file keys above. Repo crons can use repo templates or others.

=head2 Syncing

L</sync> creates, updates, and removes the templates and crons that came
from C<files_dir>, marked as such, and never touches those made with the
CLI. One with the same name as one made with the CLI is an error, and
left alone. One not valid is listed with why and left as it was. A
template whose chain link names one that will not exist after the sync
is listed and left as it was. Templates synced together may link to
each other in any order. One whose dir went away is removed, unless
crons still use it or links name it.

A repo template or cron changed with the CLI since it was synced has
that change put back to what C<files_dir> says, and is listed as
C<overwritten>. With C<files_dir_lock> set in the config, the CLI
refuses to change or delete them at all.

=head2 Signatures

Next to C<job.yaml>, C<job.yaml.USER.sig> files hold USER's signature
of the template, one file per signer, written by C<dangernoodle
template sign --dir>. Each signs the template's payload, see
L<Monitoring::Sneck::DangerNoodle::Templates/SIGNING>, built from the
whole dir, so changing a bundled file needs it signed again.

At sync each is checked. It passes when:

- It verifies for the payload.

- Its key is USER's, by the key table, with C<signing_keys> at C<table>,
or by C<allowed_signers>, one of which must be configured.

- USER has C<template.sign> in the ACL covering every instance the
template targets, with the groups NSS gives USER.

Those that pass are added to the template's signatures, the same as
signing it with the CLI. Those that do not are listed with why.

A template using secrets cannot be signed from a dir, as the hashes of
the secret values are only known to the server, so is signed with the
CLI once synced.

=head1 METHODS

=head2 new

Creates a new object. Nothing is read until L</sync> is called. Dies if
any of these is missing:

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref, for C<files_dir>.

- jobs :: A L<Monitoring::Sneck::DangerNoodle::Jobs>, which checks the
signatures and resolves the targets.

- templates :: A L<Monitoring::Sneck::DangerNoodle::Templates>, which
makes and signs the templates.

- cron :: A L<Monitoring::Sneck::DangerNoodle::Cron>, which makes the
crons.

    my $repo = Monitoring::Sneck::DangerNoodle::RepoJobs->new(
        schema => $schema, config => $dn->config, jobs => $jobs, templates => $templates, cron => $cron );

=cut

sub new {
	my ( $blank, %opts ) = @_;

	foreach my $required (qw(schema config jobs templates cron)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		schema    => $opts{schema},
		config    => $opts{config},
		jobs      => $opts{jobs},
		templates => $opts{templates},
		cron      => $opts{cron},
	};
	bless $self;

	return $self;
} ## end sub new

=head2 sync

Syncs the templates and crons from C<files_dir>, as described under
L</Syncing>. Templates are done first, so crons can use them. Returns a
hash ref of C<templates> and C<crons>, each a hash ref of array refs:

- added, changed, overwritten, removed :: Names.

- errors :: Hash refs of C<name> and C<error>.

- signed :: Templates only. Hash refs of C<name> and C<user>, for
signatures added.

- signature_errors :: Templates only. Hash refs of C<name>, C<user>, and
C<error>.

Does nothing, returning the report empty, if C<files_dir> is not set or
has neither C<jobs> nor C<crons>.

Takes C<dry_run>, if true nothing is changed, and C<who>, for history.

    my $report = $repo->sync( who => 'nss:jdoe' );

=cut

sub sync {
	my ( $self, %opts ) = @_;

	my %template_report;
	foreach my $list (qw(added changed overwritten removed errors signed signature_errors)) {
		$template_report{$list} = [];
	}
	my %cron_report;
	foreach my $list (qw(added changed overwritten removed errors)) {
		$cron_report{$list} = [];
	}
	my %report = (
		templates => \%template_report,
		crons     => \%cron_report,
	);
	my $dir = $self->{config}{files_dir} // '';
	return \%report if $dir eq '';
	my $jobs_dir  = File::Spec->catdir( $dir, 'jobs' );
	my $crons_dir = File::Spec->catdir( $dir, 'crons' );
	if ( !-d $jobs_dir && !-d $crons_dir ) {
		return \%report;
	}

	$self->{schema}->txn_dry_run(
		$opts{who},
		$opts{dry_run},
		sub {
			$self->_sync_templates( $jobs_dir, $report{templates}, $opts{who} );
			$self->_sync_crons( $crons_dir, $report{crons}, $opts{who} );
		}
	);

	return \%report;
} ## end sub sync

=head1 FUNCTIONS

=head2 load_dir

Reads a template or cron dir. Dies listing what is wrong. Returns a
hash ref of:

- name :: From the dir.

- args :: The values for
L<Monitoring::Sneck::DangerNoodle::Templates/clean_values> or
L<Monitoring::Sneck::DangerNoodle::Cron/clean_values>, with each key
given, those not in the file at their defaults.

- sha256 :: Of C<job.yaml> or C<cron.yaml>, plus every file it bundles
and, for a multi template, the files its steps name.

- signatures :: Templates only. A hash ref of user names to their
signatures, from the C<.sig> files.

- dir :: The dir.

- kind :: C<template> or C<cron>.

    my $loaded = load_dir( '/srv/dn-files/jobs/restart-web', 'template' );

=cut

sub load_dir {
	my ( $dir, $kind ) = @_;

	my $file = $JOB_FILE;
	my @keys = (
		@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS,
		@Monitoring::Sneck::DangerNoodle::Templates::SIGN_FIELDS
	);
	if ( $kind eq 'cron' ) {
		$file = $CRON_FILE;
		@keys = (
			'template',
			@Monitoring::Sneck::DangerNoodle::Cron::CRON_FIELDS,
			@Monitoring::Sneck::DangerNoodle::Templates::JOB_FIELDS
		);
	}
	my $name = basename($dir);
	die( 'the name "' . $name . '" is not valid' . "\n" ) if !valid_name($name);

	my $path = File::Spec->catfile( $dir, $file );
	my $raw  = _read( $path, $file );
	my ( $parsed, $error ) = load_yaml($raw);
	if ( !defined($parsed) ) {
		die( $file . ' is not valid YAML, ' . $error . "\n" );
	}

	my %known;
	foreach my $known_key ( @keys, keys(%FILE_KEYS) ) {
		$known{$known_key} = 1;
	}
	my @errors;
	foreach my $key ( sort( keys( %{$parsed} ) ) ) {
		push( @errors, 'unknown key "' . $key . '"' ) if !$known{$key};
	}
	foreach my $key (@FLAG_KEYS) {
		next if !exists( $parsed->{$key} );
		my $flag = _flag( $parsed->{$key} );
		if ( !defined($flag) ) {
			push( @errors, '"' . $key . '" must be true or false' );
		} else {
			$parsed->{$key} = $flag;
		}
	}
	# Link flags, made JSON booleans.
	if ( ref( $parsed->{links} ) eq 'ARRAY' ) {
		foreach my $index ( 0 .. $#{ $parsed->{links} } ) {
			my $link = $parsed->{links}[$index];
			next if ref($link) ne 'HASH';
			foreach my $key (qw(after_reboot barrier only_succeeded delegate)) {
				next if !exists( $link->{$key} );
				my $flag = _flag( $link->{$key} );
				if ( !defined($flag) ) {
					push( @errors, 'link ' . ( $index + 1 ) . ' "' . $key . '" must be true or false' );
				} elsif ($flag) {
					$link->{$key} = JSON::true();
				} else {
					$link->{$key} = JSON::false();
				}
			} ## end foreach my $key (qw(after_reboot barrier only_succeeded delegate))
		} ## end foreach my $index ( 0 .. $#{ $parsed->{links} })
	} ## end if ( ref( $parsed->{links} ) eq 'ARRAY' )
	my $details = $parsed->{job_details} // {};
	if ( ref($details) ne 'HASH' ) {
		push( @errors, '"job_details" must be a mapping' );
		$details = {};
	}
	foreach my $key ( grep { $Monitoring::Sneck::DangerNoodle::Jobs::BOOL_KEYS{$_} || $_ =~ $OUTSIDE_FLAG }
		sort( keys( %{$details} ) ) )
	{
		my $flag = _flag( $details->{$key} );
		if ( !defined($flag) ) {
			push( @errors, 'job_details "' . $key . '" must be true or false' );
		} elsif ($flag) {
			$details->{$key} = JSON::true();
		} else {
			$details->{$key} = JSON::false();
		}
	} ## end foreach my $key ( grep {...})

	# What the sha256 covers: the file, then each file it bundles.
	my $hashed = $raw;
	$hashed .= _bundle( $dir, $parsed, $details, \@errors, '' );
	my $job_type = $parsed->{job_type} // '';
	if ( $job_type eq 'multi' ) {
		$hashed .= _fill_steps( $dir, $details->{steps}, \@errors );
	}
	die( join( ', ', @errors ) . "\n" ) if defined( $errors[0] );

	# Every key starts undef, then gets the defaults for its kind.
	my %args = ( name => $name );
	foreach my $key (@keys) {
		$args{$key} = undef;
	}
	if ( $kind eq 'template' ) {
		foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
			$args{$field} = [];
		}
		$args{var_targets}       = {};
		$args{inventory_targets} = [];
		$args{job_details}       = {};
		$args{canary}            = [];
		$args{sneckary}          = [];
		$args{cmdb_files}        = {};
		$args{links}             = [];

		foreach my $flag (qw(group_targets_primary_only needs_reboot stream skip_offline cmdb_env allow_missing_cmdb)) {
			$args{$flag} = 0;
		}
		$args{min_interval} = 0;
	} else {
		$args{timezone}      = 'UTC';
		$args{enabled}       = 1;
		$args{catch_up}      = 1;
		$args{allow_overlap} = 0;
		$args{min_interval}  = 3600;
	}
	foreach my $key (@keys) {
		$args{$key} = $parsed->{$key} if exists( $parsed->{$key} );
	}
	if ( %{$details} || exists( $parsed->{job_details} ) ) {
		$args{job_details} = $details;
	}
	if ( $kind eq 'template' && defined( $args{sign_until} ) ) {
		$args{sign_until} = Monitoring::Sneck::DangerNoodle::Templates::parse_sign_until( $args{sign_until} );
	}

	my %signatures;
	if ( $kind eq 'template' ) {
		my $opened = opendir( my $dh, $dir );
		if ( !$opened ) {
			die( 'can not read ' . $dir . ': ' . $OS_ERROR . "\n" );
		}
		foreach my $entry ( sort( readdir($dh) ) ) {
			my ($user) = $entry =~ /\A\Q$JOB_FILE\E\.([A-Za-z0-9_][A-Za-z0-9_.\-]*)\.sig\z/;
			next if !defined($user);
			$signatures{$user} = eval { _read( File::Spec->catfile( $dir, $entry ), $entry ) };
		}
		closedir($dh);
	} ## end if ( $kind eq 'template' )

	return { name => $name, args => \%args, sha256 => sha256_hex($hashed), signatures => \%signatures };
} ## end sub load_dir

=head2 dir_payload

Builds the signing payload of a template from its dir, as the server
would for it once synced, so it can be signed before it is, such as in
a pull request. Dies if the dir is not valid, has no C<job_type>, or
uses secrets, as such a template is signed once synced. Uses no
database.

    my $payload = dir_payload('/srv/dn-files/jobs/restart-web');

=cut

sub dir_payload {
	my ($dir) = @_;

	my $loaded = load_dir( $dir, 'template' );
	my $args   = $loaded->{args};
	die( 'template ' . $loaded->{name} . " has no job_type\n" ) if !defined( $args->{job_type} );
	require Monitoring::Sneck::DangerNoodle::Secrets;
	my @secret_names = Monitoring::Sneck::DangerNoodle::Secrets::secret_names( $args->{job_details} // {} );
	if ( defined( $secret_names[0] ) ) {
		die(      'template '
				. $loaded->{name}
				. ' uses secrets, which only the server can hash, so sign it once synced, with dangernoodle template sign '
				. $loaded->{name}
				. "\n" );
	}
	my %values = %{$args};
	my $jobs   = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
	$values{job_details} = $jobs->validate_details( $args->{job_type}, $args->{job_details} // {} );

	return Monitoring::Sneck::DangerNoodle::Templates::signing_payload(
		name         => $loaded->{name},
		values       => \%values,
		not_after    => $args->{sign_until},
		min_interval => $args->{min_interval},
		salt         => '',
	);
} ## end sub dir_payload

=head2 load_steps_file

Reads the steps of a multi job from a file, for C<job create --steps>.
A file ending in C<.json> is JSON, an array of steps or an object with
C<steps>. Anything else is YAML, a mapping with C<steps>, a list of
steps, as in a multi template's C<job.yaml>, see
L<Monitoring::Sneck::DangerNoodle::YAML>. A step may name files in the
same dir via C<script_file>, C<yaml_file>, and C<files>, read into its
details. Dies saying what is wrong.

Returns a hash ref of the job details the file gives, C<steps>, plus
C<confirm>, C<confirm_paths>, and C<confirm_notify> if set at its top,
see L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>. They are checked
when the job is made.

    confirm: 60
    confirm_paths: [ /etc/pf.conf ]
    confirm_notify:
      pf: reload
    steps:
      - name: rules
        job_type: files_deploy

    my $details = Monitoring::Sneck::DangerNoodle::RepoJobs::load_steps_file('pf.yaml');
    # { steps => [ ... ], confirm => '60', confirm_paths => ['/etc/pf.conf'], confirm_notify => { pf => 'reload' } }

=cut

sub load_steps_file {
	my ($path) = @_;

	my $name = basename($path);
	my $raw  = _read( $path, $name );
	my $parsed;
	if ( $path =~ /\.json\z/ ) {
		$parsed = eval { JSON->new->decode($raw) };
		die( $name . " is not valid JSON\n" ) if !defined($parsed);
		$parsed = { steps => $parsed }        if ref($parsed) eq 'ARRAY';
	} else {
		my $error;
		( $parsed, $error ) = load_yaml($raw);
		die( $name . ' is not valid YAML, ' . $error . "\n" ) if !defined($parsed);
	}
	if ( ref($parsed) ne 'HASH' || ref( $parsed->{steps} ) ne 'ARRAY' ) {
		die( $name . " needs steps\n" );
	}

	# What would be hashed for a payload is not needed here.
	my @errors;
	_fill_steps( dirname($path), $parsed->{steps}, \@errors );
	die( join( ', ', @errors ) . "\n" ) if defined( $errors[0] );

	my %details = ( steps => $parsed->{steps} );
	foreach my $confirm_key (@Monitoring::Sneck::DangerNoodle::Jobs::CONFIRM_KEYS) {
		next if !exists( $parsed->{$confirm_key} );
		$details{$confirm_key} = $parsed->{$confirm_key};
	}

	return \%details;
} ## end sub load_steps_file

=head2 user_groups

Returns an array ref of the groups NSS gives a user, the primary one and
those listing the user as a member, sorted, or undef if there is no
such user.

    my $groups = user_groups('jdoe');    # [ 'jdoe', 'ops' ]

=cut

sub user_groups {
	my ($user) = @_;

	my @passwd_entry = getpwnam($user);
	return undef if !defined( $passwd_entry[0] );
	# Field 3 of a passwd entry is the primary gid.
	my $primary_gid = $passwd_entry[3];
	my %groups;
	my $primary = getgrgid($primary_gid);
	$groups{$primary} = 1 if defined($primary);
	setgrent();
	while ( my @group_entry = getgrent() ) {
		# Fields of a group entry: 0 name, 3 space separated members.
		my $group_name = $group_entry[0];
		my $members    = $group_entry[3] // '';
		foreach my $member ( split( ' ', $members ) ) {
			if ( $member eq $user ) {
				$groups{$group_name} = 1;
			}
		}
	} ## end while ( my @group_entry = getgrent() )
	endgrent();

	return [ sort( keys(%groups) ) ];
} ## end sub user_groups

# _sync_templates
#
# Syncs the templates under the jobs dir, then their signatures, for
# sync.
#
# Args...
#   - dir :: The jobs dir, which may not exist.
#   - report :: The templates hash ref of the report, added to.
#   - who :: Who is syncing, for created_by.
#
# Returns nothing. Dies only on database errors, a bad dir being a error
# in the report.
#
# Example...
#   $self->_sync_templates( '/srv/dn-files/jobs', $report{templates}, 'files-sync' );
sub _sync_templates {
	my ( $self, $dir, $report, $who ) = @_;

	my $templates     = $self->{templates};
	my $template_rows = $self->{schema}->resultset('Template');
	my %found;
	my @dirs;
	foreach my $sub_dir ( _sub_dirs($dir) ) {
		my $loaded = eval { load_dir( $sub_dir, 'template' ) };
		my $error  = $EVAL_ERROR;
		push( @dirs, { name => basename($sub_dir), loaded => $loaded, error => $error } );
	}
	my $dangling = $self->_dangling_links( \@dirs );
	foreach my $synced (@dirs) {
		my $loaded = $synced->{loaded};
		my $name   = $synced->{name};
		$found{$name} = 1;
		if ( !defined($loaded) ) {
			push( @{ $report->{errors} }, { name => $name, error => strip_error( $synced->{error} ) } );
			next;
		}
		if ( defined( $dangling->{$name} ) ) {
			push( @{ $report->{errors} }, { name => $name, error => $dangling->{$name} } );
			next;
		}
		my $row = $template_rows->find( { name => $name } );
		if ( defined($row) && $row->source ne 'repo' ) {
			push(
				@{ $report->{errors} },
				{ name => $name, error => 'a template of that name was made with the CLI, so is left alone' }
			);
			next;
		}
		# The row as saved, or as it was if unchanged. Undef if it failed.
		my $saved;
		eval {
			my $values    = $templates->clean_values( $loaded->{args}, $row );
			my $list      = 'added';
			my $unchanged = 0;
			if ( defined($row) ) {
				my $current = Monitoring::Sneck::DangerNoodle::Templates::stored_values($row);
				my %wanted;
				foreach my $key ( keys( %{$current} ) ) {
					$wanted{$key} = $values->{$key};
				}
				if ( _canonical( \%wanted ) eq _canonical($current) ) {
					$unchanged = 1;
				} else {
					$list = 'changed';
					if ( ( $row->source_sha256 // '' ) eq $loaded->{sha256} ) {
						$list = 'overwritten';
					}
					$templates->dependent_crons( $values, $row );
				}
			} ## end if ( defined($row) )
			if ($unchanged) {
				$saved = $row;
			} else {
				my %columns = %{$values};
				$columns{source}        = 'repo';
				$columns{source_sha256} = $loaded->{sha256};
				$saved                  = $templates->save( \%columns, $row, $who );
				push( @{ $report->{$list} }, $name );
			}
		};
		if ( !defined($saved) ) {
			push( @{ $report->{errors} }, { name => $name, error => strip_error($EVAL_ERROR) } );
			next;
		}
		$self->_add_signatures( $saved, $loaded->{signatures}, $report );
	} ## end foreach my $synced (@dirs)

	foreach my $row ( $template_rows->search( { source => 'repo' }, { order_by => 'name' } )->all ) {
		next if $found{ $row->name };
		my $removed = eval { $templates->remove( $row, $who ); 1 };
		if ($removed) {
			push( @{ $report->{removed} }, $row->name );
		} else {
			push( @{ $report->{errors} }, { name => $row->name, error => strip_error($EVAL_ERROR) } );
		}
	}

	return;
} ## end sub _sync_templates

# _dangling_links
#
# Works out which templates being synced have chain links naming a
# template that will not be there once the sync is done, so they can be
# refused and left as they were, rather than saved with links that fail
# the first time a job is made from them. What will be there is every
# CLI template, every repo one still in the dir, and those new in it that
# loaded. A new one refused is then not there either, so this goes round
# until nothing more is refused.
#
# Args...
#   - dirs :: Array ref of hash refs of name, the template's name, loaded,
#     what load_dir returned or undef if it failed, and error.
#
# Returns a hash ref of the names of those refused to why.
#
# Example...
#   my $dangling = $self->_dangling_links( [ { name => 'upgrade', loaded => $loaded, error => '' } ] );
#   # { upgrade => 'a link names template reboot, which will not exist once synced, so it is left as it was' }
sub _dangling_links {
	my ( $self, $dirs ) = @_;

	my $rows = $self->{schema}->resultset('Template');
	my %in_dir;
	foreach my $synced ( @{$dirs} ) {
		$in_dir{ $synced->{name} } = 1;
	}
	my %there;
	foreach my $row ( $rows->search( {}, { columns => [qw(name source)] } )->all ) {
		# A repo one gone from the dir is removed.
		next if $row->source eq 'repo' && !$in_dir{ $row->name };
		$there{ $row->name } = 1;
	}
	foreach my $synced ( @{$dirs} ) {
		$there{ $synced->{name} } = 1 if defined( $synced->{loaded} );
	}

	my %refused;
	my $changed = 1;
	while ($changed) {
		$changed = 0;
		foreach my $synced ( @{$dirs} ) {
			my $name = $synced->{name};
			next if !defined( $synced->{loaded} ) || defined( $refused{$name} );
			my $links = $synced->{loaded}{args}{links};
			next if ref($links) ne 'ARRAY';
			foreach my $link ( @{$links} ) {
				next if ref($link) ne 'HASH' || !defined( $link->{template} ) || ref( $link->{template} );
				next if $there{ $link->{template} };
				$refused{$name}
					= 'a link names template '
					. $link->{template}
					. ', which will not exist once synced, so it is left as it was';
				delete( $there{$name} ) if !defined( $rows->find( { name => $name } ) );
				$changed = 1;
				last;
			} ## end foreach my $link ( @{$links} )
		} ## end foreach my $synced ( @{$dirs} )
	} ## end while ($changed)

	return \%refused;
} ## end sub _dangling_links

# _add_signatures
#
# Checks the .sig files of a template and adds those that pass to its
# signatures, as described under Signatures.
#
# Args...
#   - row :: The Template row, as just synced.
#   - signatures :: Hash ref of user names to signature text, undef for
#     one that could not be read.
#   - report :: The templates hash ref of the report, added to.
#
# Returns nothing.
#
# Example...
#   $self->_add_signatures( $row, { jdoe => "-----BEGIN SSH SIGNATURE-----\n..." }, $report );
sub _add_signatures {
	my ( $self, $row, $signatures, $report ) = @_;

	return if !%{$signatures};
	my $templates = $self->{templates};
	my $payload   = eval { $templates->payload($row) };
	# Signatures already added for what is signed now are left as they are.
	my $stored = $templates->signature_status($row)->{payload};
	my %have;
	if ( defined($stored) && defined($payload) && $stored eq $payload ) {
		foreach my $signing_entry ( @{ $row->signing } ) {
			my $signed_by = $signing_entry->{signed_by} // '';
			$have{$signed_by} = 1;
		}
	}
	foreach my $user ( sort( keys( %{$signatures} ) ) ) {
		my %item = ( name => $row->name, user => $user );
		my $error;
		if ( !defined($payload) ) {
			$error = strip_error($EVAL_ERROR);
		} elsif ( !defined( $signatures->{$user} ) ) {
			$error = 'its .sig file could not be read';
		} else {
			$error = $self->_signature_error( $row, $payload, $user, $signatures->{$user} );
		}
		if ( defined($error) ) {
			push( @{ $report->{signature_errors} }, { %item, error => $error } );
			next;
		}
		next if $have{ 'nss:' . $user };
		my $signed = eval { $templates->sign( $row, $payload, $signatures->{$user}, 'nss:' . $user, $user ); 1 };
		if ($signed) {
			push( @{ $report->{signed} }, \%item );
		} else {
			push( @{ $report->{signature_errors} }, { %item, error => strip_error($EVAL_ERROR) } );
		}
	} ## end foreach my $user ( sort( keys( %{$signatures} )...))

	return;
} ## end sub _add_signatures

# _signature_error
#
# Checks one signature from a .sig file: that it verifies for the
# payload, is by the user's key, and that the user may sign the template.
#
# Args...
#   - row :: The Template row.
#   - payload :: Its payload now.
#   - user :: The user named by the .sig file.
#   - signature :: The signature text.
#
# Returns undef if it passes, else why not.
#
# Example...
#   my $error = $self->_signature_error( $row, $payload, 'jdoe', $signature );
sub _signature_error {
	my ( $self, $row, $payload, $user, $signature ) = @_;

	my $config       = $self->{config};
	my $signing_keys = $config->{signing_keys} // 'any';
	my $table        = 0;
	if ( $signing_keys eq 'table' ) {
		$table = 1;
	}
	my $file = $config->{allowed_signers} // '';
	if ( !$table && $file eq '' ) {
		return 'can not tell whose key made it, which needs signing_keys at table or a allowed_signers file';
	}
	my $entry = eval { $self->{jobs}->signature_entry( $payload, $signature, 'nss:' . $user, $user, [], 'template' ) };
	if ( !defined($entry) ) {
		my $error = strip_error($EVAL_ERROR);
		$error .= ', or it is for a older version of the template' if $error =~ /not valid/;
		return $error;
	}
	if ( !$table ) {
		my $principals   = $entry->{principals} // [];
		my $is_principal = 0;
		foreach my $principal ( @{$principals} ) {
			if ( $principal eq $user ) {
				$is_principal = 1;
			}
		}
		if ( !$is_principal ) {
			return 'its key is not ' . $user . '\'s in allowed_signers';
		}
	} ## end if ( !$table )

	my $groups = user_groups($user);
	return 'there is no user ' . $user . ' here' if !defined($groups);
	require Monitoring::Sneck::DangerNoodle::ACL;
	# Field 2 of a passwd entry is the uid.
	my @passwd_entry = getpwnam($user);
	my $uid          = $passwd_entry[2];
	my $acl          = Monitoring::Sneck::DangerNoodle::ACL->new(
		schema       => $self->{schema},
		user         => $user,
		uid          => $uid,
		groups       => $groups,
		admin_users  => $config->{admin_users},
		admin_groups => $config->{admin_groups},
	);
	return undef                                  if $acl->is_admin;
	return $user . ' does not have template.sign' if !$acl->has_permission('template.sign');
	my $values       = Monitoring::Sneck::DangerNoodle::Templates::template_values($row);
	my %resolve_args = (
		var_targets                => $values->{var_targets},
		inventory_targets          => $values->{inventory_targets},
		group_targets_primary_only => $values->{group_targets_primary_only},
		needs_reboot               => $values->{needs_reboot},
	);

	foreach my $field (@Monitoring::Sneck::DangerNoodle::Target::TARGET_FIELDS) {
		$resolve_args{$field} = $values->{$field};
	}
	my $matched = $self->{jobs}->resolve_targets(%resolve_args);

	if ( !defined( $matched->[0] ) ) {
		return $user . ' does not have template.sign for it' if !$acl->allowed( 'template.sign', {} );
		return undef;
	}
	foreach my $instance ( @{$matched} ) {
		if ( !$acl->allowed( 'template.sign', $instance ) ) {
			return $user . ' does not have template.sign covering ' . $instance->{full_name};
		}
	}

	return undef;
} ## end sub _signature_error

# _sync_crons
#
# Syncs the crons under the crons dir, for sync.
#
# Args...
#   - dir :: The crons dir, which may not exist.
#   - report :: The crons hash ref of the report, added to.
#   - who :: Who is syncing, for created_by.
#
# Returns nothing. Dies only on database errors.
#
# Example...
#   $self->_sync_crons( '/srv/dn-files/crons', $report{crons}, 'files-sync' );
sub _sync_crons {
	my ( $self, $dir, $report, $who ) = @_;

	my $cron      = $self->{cron};
	my $cron_rows = $self->{schema}->resultset('Cron');
	my %found;
	foreach my $sub_dir ( _sub_dirs($dir) ) {
		my $name = basename($sub_dir);
		$found{$name} = 1;
		my $loaded = eval { load_dir( $sub_dir, 'cron' ) };
		if ( !defined($loaded) ) {
			push( @{ $report->{errors} }, { name => $name, error => strip_error($EVAL_ERROR) } );
			next;
		}
		my $row = $cron_rows->find( { name => $name } );
		if ( defined($row) && $row->source ne 'repo' ) {
			push(
				@{ $report->{errors} },
				{ name => $name, error => 'a cron of that name was made with the CLI, so is left alone' }
			);
			next;
		}
		my $saved = eval {
			my $values = $cron->clean_values( $loaded->{args}, $row );
			# Its own links must name templates there now, as synced.
			foreach my $link ( @{ $values->{links} // [] } ) {
				if ( !defined( $self->{schema}->resultset('Template')->find( { name => $link->{template} } ) ) ) {
					die(      'a link names template '
							. $link->{template}
							. ', which does not exist, so it is left as it was' );
				}
			}
			my $list      = 'added';
			my $unchanged = 0;
			if ( defined($row) ) {
				my %current = $row->get_inflated_columns;
				my %have;
				foreach my $column ( keys( %{$values} ) ) {
					$have{$column} = $current{$column};
				}
				if ( _canonical($values) eq _canonical( \%have ) ) {
					$unchanged = 1;
				} else {
					$list = 'changed';
					if ( ( $row->source_sha256 // '' ) eq $loaded->{sha256} ) {
						$list = 'overwritten';
					}
				}
			} ## end if ( defined($row) )
			if ( !$unchanged ) {
				my %columns = %{$values};
				$columns{source}        = 'repo';
				$columns{source_sha256} = $loaded->{sha256};
				$cron->save( \%columns, $row, $who );
				push( @{ $report->{$list} }, $name );
			}
			1;
		};
		if ( !defined($saved) ) {
			push( @{ $report->{errors} }, { name => $name, error => strip_error($EVAL_ERROR) } );
		}
	} ## end foreach my $sub_dir ( _sub_dirs($dir) )

	foreach my $row ( $cron_rows->search( { source => 'repo' }, { order_by => 'name' } )->all ) {
		next if $found{ $row->name };
		my $removed = eval { $cron->remove( $row, $who ); 1 };
		if ($removed) {
			push( @{ $report->{removed} }, $row->name );
		} else {
			push( @{ $report->{errors} }, { name => $row->name, error => strip_error($EVAL_ERROR) } );
		}
	}

	return;
} ## end sub _sync_crons

# _sub_dirs
#
# Lists the dirs in a dir, skipping those starting with . and symlinks.
#
# Args...
#   - dir :: The dir, which may not exist.
#
# Returns a sorted list of their paths.
#
# Example...
#   my @dirs = _sub_dirs('/srv/dn-files/jobs');    # ( '/srv/dn-files/jobs/restart-web' )
sub _sub_dirs {
	my ($dir) = @_;

	return () if !-d $dir;
	my $opened = opendir( my $dh, $dir );
	if ( !$opened ) {
		die( 'can not read ' . $dir . ': ' . $OS_ERROR . "\n" );
	}
	my @dirs;
	foreach my $entry ( sort( readdir($dh) ) ) {
		next if $entry =~ /\A\./;
		my $path = File::Spec->catdir( $dir, $entry );
		next if -l $path;
		next if !-d $path;
		push( @dirs, $path );
	}
	closedir($dh);

	return @dirs;
} ## end sub _sub_dirs

# _bundle
#
# Reads the files a template, cron, or step names via script_file,
# yaml_file, and files from its dir into its job details.
#
# Args...
#   - dir :: The dir the files are in.
#   - holder :: Hash ref that may have the file keys, the parsed YAML or
#     a step.
#   - details :: The job details hash ref they go into.
#   - errors :: Array ref problems are pushed onto.
#   - where :: What to start errors with, such as 'step backup: ', or ''.
#
# Returns...
#   The text to add to what is hashed for the payload, each file read as
#   "\0NAME\0CONTENT". '' if no files were read.
#
# Example...
#   $hashed .= _bundle( $dir, $parsed, $details, \@errors, '' );
sub _bundle {
	my ( $dir, $holder, $details, $errors, $where ) = @_;

	my $hashed = '';
	foreach my $key ( sort( keys(%FILE_KEYS) ) ) {
		next if !exists( $holder->{$key} );
		my $detail = $FILE_KEYS{$key};
		if ( exists( $details->{$detail} ) ) {
			push( @{$errors}, $where . '"' . $key . '" and job_details "' . $detail . '" can not both be given' );
			next;
		}
		my @names = ( $holder->{$key} );
		if ( $key eq 'files' ) {
			if ( ref( $holder->{$key} ) ne 'ARRAY' ) {
				push( @{$errors}, $where . '"files" must be a list of file names' );
				next;
			}
			@names = @{ $holder->{$key} };
		}
		foreach my $bundled (@names) {
			if ( !defined($bundled) || ref($bundled) || $bundled !~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/ ) {
				push(
					@{$errors},
					$where . '"' . $key . '" names a file "' . ( $bundled // '' ) . '" that is not a plain name'
				);
				next;
			}
			my $content = eval { _read( File::Spec->catfile( $dir, $bundled ), $bundled ) };
			if ( !defined($content) ) {
				push( @{$errors}, $where . strip_error($EVAL_ERROR) );
				next;
			}
			$hashed .= "\0" . $bundled . "\0" . $content;
			if ( $key eq 'files' ) {
				$details->{files}{$bundled} = encode_base64( $content, '' );
			} else {
				$details->{$detail} = $content;
			}
		} ## end foreach my $bundled (@names)
	} ## end foreach my $key ( sort( keys(%FILE_KEYS) ) )

	return $hashed;
} ## end sub _bundle

# _fill_steps
#
# Readies the steps of a multi job read from YAML or JSON: turns the
# flags of each step's details into JSON booleans, and reads the files
# each names via script_file, yaml_file, and files into its details,
# taking those keys out of the step.
#
# Args...
#   - dir :: The dir the files are in.
#   - steps :: The steps array ref, changed in place. Anything else is
#     left for the job's own checks to refuse.
#   - errors :: Array ref problems are pushed onto.
#
# Returns...
#   The text to add to what is hashed for the payload, each file read as
#   "\0NAME\0CONTENT", in step order. '' if no files were read.
#
# Example...
#   $hashed .= _fill_steps( $dir, [ { name => 'backup', job_type => 'script', script_file => 'backup.sh' } ],
#       \@errors );
sub _fill_steps {
	my ( $dir, $steps, $errors ) = @_;

	my $hashed = '';
	return $hashed if ref($steps) ne 'ARRAY';
	my $number = 0;
	foreach my $step ( @{$steps} ) {
		$number++;
		next if ref($step) ne 'HASH';
		my $where   = 'step ' . ( $step->{name} // $number ) . ': ';
		my $details = $step->{details} //= {};
		if ( ref($details) ne 'HASH' ) {
			push( @{$errors}, $where . '"details" must be a mapping' );
			next;
		}
		foreach my $key ( grep { $Monitoring::Sneck::DangerNoodle::Jobs::BOOL_KEYS{$_} || $_ =~ $OUTSIDE_FLAG }
			sort( keys( %{$details} ) ) )
		{
			my $flag = _flag( $details->{$key} );
			if ( !defined($flag) ) {
				push( @{$errors}, $where . '"' . $key . '" must be true or false' );
			} elsif ($flag) {
				$details->{$key} = JSON::true();
			} else {
				$details->{$key} = JSON::false();
			}
		} ## end foreach my $key ( grep {...})
		$hashed .= _bundle( $dir, $step, $details, $errors, $where );
		foreach my $file_key ( keys(%FILE_KEYS) ) {
			delete( $step->{$file_key} );
		}
	} ## end foreach my $step ( @{$steps} )

	return $hashed;
} ## end sub _fill_steps

# _read
#
# Reads a file of a template or cron dir, refusing symlinks and files
# over $MAX_FILE.
#
# Args...
#   - path :: The path.
#   - name :: Its name, for errors.
#
# Returns the bytes. Dies saying why it can not be read.
#
# Example...
#   my $raw = _read( '/srv/dn-files/jobs/restart-web/job.yaml', 'job.yaml' );
sub _read {
	my ( $path, $name ) = @_;

	die( $name . " is a symlink\n" )                    if -l $path;
	die( $name . " is not there\n" )                    if !-f $path;
	die( $name . ' is over ' . $MAX_FILE . " bytes\n" ) if -s $path > $MAX_FILE;
	my $content = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	die( $name . " could not be read\n" ) if !defined($content);

	return $content;
} ## end sub _read

# _flag
#
# Turns a boolean from a YAML or JSON file into 1 or 0.
#
# Args...
#   - value :: The value: a JSON::PP::Boolean, as load_yaml and JSON give
#     booleans, or the string true, false, 1, or 0.
#
# Returns 1 or 0, or undef if it is not a boolean.
#
# Example...
#   _flag( JSON::false() );    # 0
#   _flag('true');            # 1
sub _flag {
	my ($value) = @_;

	if ( JSON::is_bool($value) ) {
		return $value ? 1 : 0;
	}
	if ( !defined($value) || ref($value) ) {
		return undef;
	}
	return 1 if $value =~ /\A(?:true|1)\z/;
	return 0 if $value =~ /\A(?:false|0)\z/;
	return undef;
} ## end sub _flag

# _canonical
#
# Encodes a value as canonical JSON, numbers as strings, to compare.
#
# Args...
#   - value :: Anything.
#
# Returns the JSON string.
#
# Example...
#   _canonical( { a => 1 } ) eq _canonical( { a => '1' } );    # true
sub _canonical {
	my ($value) = @_;

	return JSON->new->canonical(1)->allow_nonref(1)->encode( _stringify($value) );
}

# _stringify
#
# Copies a value with every number and boolean made a string, so stored
# and parsed values compare the same, for _canonical.
#
# Args...
#   - value :: Anything.
#
# Returns the copy.
#
# Example...
#   _stringify( [ 1, JSON::true() ] );    # [ '1', '1' ]
sub _stringify {
	my ($value) = @_;

	if ( ref($value) eq 'ARRAY' ) {
		my @copy;
		foreach my $item ( @{$value} ) {
			push( @copy, _stringify($item) );
		}
		return \@copy;
	}
	if ( ref($value) eq 'HASH' ) {
		my %copy;
		foreach my $key ( keys( %{$value} ) ) {
			$copy{$key} = _stringify( $value->{$key} );
		}
		return \%copy;
	}
	return undef if !defined($value);
	if ( JSON::is_bool($value) ) {
		return '1' if $value;
		return '0';
	}

	return '' . $value;
} ## end sub _stringify

1;

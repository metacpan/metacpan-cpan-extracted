package Monitoring::Sneck::DangerNoodle::ManagedFiles;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use Digest::SHA    qw(sha256_hex);
use Encode         qw(decode encode);
use File::Basename qw(basename);
use File::Find     ();
use File::Slurp    qw(read_file);
use File::Spec;
use JSON;
use MIME::Base64 qw(encode_base64);
use Template;
use Template::Constants;
use Template::Parser;

=head1 NAME

Monitoring::Sneck::DangerNoodle::ManagedFiles - files and templates handed out from the CMDB

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The dirs under files_dir, to the kind of source each holds.
our %KINDS = ( files => 'file', templates => 'template' );

# The largest source, in bytes.
our $MAX_SOURCE = 1048576;

# The most all of a instance's files may come to, in bytes, once rendered.
our $MAX_DEPLOY = 16777216;

# What a notify may do to a service.
our %NOTIFY_ACTIONS = map { $_ => 1 } qw(restart reload);

# What the keys of a .files entry may be.
our %ENTRY_KEYS = map { $_ => 1 } qw(source template state owner group mode notify check confirm dir_mode purge);

# The keys only a dir entry, one whose path ends in /, may have.
our %DIR_ONLY_KEYS = map { $_ => 1 } qw(dir_mode purge);

# The most seconds a confirm may be, as for a job's, see
# Monitoring::Sneck::DangerNoodle::Jobs CONFIRM.
our $MAX_CONFIRM = 3600;

# The suffix stripped from templates in a dir, which are rendered, others being copied as they are.
our $TEMPLATE_SUFFIX = '.tt';

# Where templates seem to be, for the provider, see _Provider.
our $TEMPLATE_ROOT = '/dangernoodle-templates';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::ManagedFiles;

    my $files  = Monitoring::Sneck::DangerNoodle::ManagedFiles->new( schema => $schema, config => $dn->config );
    my $report = $files->sync( who => 'nss:jdoe' );

    # what a instance gets
    my $deploy = $files->build_deploy( vars => $system->vars, instance => $files->instance_vars($instance_id) );

=head1 DESCRIPTION

C<files_deploy> jobs hand instances the files their CMDB system's
C<files> var declares, static or rendered from templates.

=head2 The Files Dir

The sources live in C<files_dir>, a dir best kept in git, with two dirs
in it:

- files :: Static files, handed out as they are.

- templates :: L<Template> Toolkit templates, rendered for each instance.

    files_dir/
      files/motd
      files/ssl/ca.pem
      templates/nginx/nginx.conf.tt
      templates/sshd_config.tt

L</sync> reads them into the database, so what is handed out is what was
last synced, not what is in the dir now. Each source is named by its
path under its dir, such as C<nginx/nginx.conf.tt>. Names are made of
letters, digits, and C<_ . @ + = , ->, with no part starting with C<.>.
Files and dirs starting with C<.>, such as C<.git>, are passed over.
Symlinks are refused, as is anything over 1 MiB. Templates must be
UTF-8 and must compile.

=head2 Declaring Files

A system's C<files> var is a hash of absolute paths on the instance to
hashes of:

- source :: A static file, by its name under C<files>.

- template :: A template, by its name under C<templates>.

- state :: C<present>, the default, or C<absent> to delete the file, in
which case neither C<source> nor C<template> may be given.

- owner, group :: A user or group name, or a number. Optional. A new file
gets root and the group of the dir it is in, while an existing one keeps
its own.

- mode :: Octal, as a string, such as C<"0644">, 0 to 0777. Optional. A
new file gets C<0644>, while an existing one keeps its own.

- notify :: A hash of service names to C<restart> or C<reload>, done if
the file changed, once each after every file is written.

- check :: A command to check the new file before it replaces the old
one, with C<%s> where its path goes, such as C<nginx -t -c %s>. Only run
on agents that allow it, see the agent's C<file_checks>.

- confirm :: Seconds, 1 to 3600. If the file changed, the agent must
reach the server within this long after the task, or it puts back every
file the task changed, see L<Monitoring::Sneck::DangerNoodle::Jobs/CONFIRM>.
Meant for files that can cut a host off, such as a firewall's rules or
C<sshd_config>. Optional.

    { "files": {
        "/usr/local/etc/nginx/nginx.conf": {
          "template": "nginx/nginx.conf.tt", "owner": "root", "group": "wheel", "mode": "0644",
          "notify": { "nginx": "reload" }, "check": "nginx -t -c %s" },
        "/etc/motd": { "source": "motd" },
        "/usr/local/etc/old.conf": { "state": "absent" } } }

Paths must be absolute, without C<.> or C<..> parts or doubled slashes.
A path ending in C</> is a dir, see L</Dirs>. Agents only touch paths
their own C<file_paths> allows.

=head2 Dirs

A path ending in C</> fills a dir from a dir of sources, its C<source>
or C<template> being a dir name ending in C</> too. Each source under it
becomes a file under the path, keeping subdirs. From C<templates>, those
ending in C<.tt> are rendered and the C<.tt> dropped, and the rest are
copied as they are, so one dir can mix static files and templates.

    { "files": {
        "/usr/local/etc/nginx/conf.d/": {
          "template": "nginx/conf.d/", "owner": "root", "group": "wheel",
          "mode": "0644", "dir_mode": "0755", "purge": true,
          "notify": { "nginx": "reload" } },
        "/usr/local/etc/nginx/conf.d/local.conf": { "source": "nginx/local.conf" } } }

C<owner>, C<group>, C<mode>, C<notify>, and C<confirm> apply to every
file in it, and C<owner> and C<group> to the dirs too. A file declared
on its own wins over one from a dir, and two dirs giving the same file
is an error, as is a dir with nothing synced under it. Two more keys
are only for dirs:

- dir_mode :: Octal, as a string, such as C<"0755">. Optional. The dir,
and those under it, are made if not there, getting C<0755> unless this
is given, and existing ones keep their own.

- purge :: If true, plain files under the dir, at any depth, that are not
declared are deleted, notifying as for a changed file. Symlinks are left
alone. Default is false.

C<check> is refused, as checking one file of a dir on its own means
little. Dirs may not be C<absent>.

=head2 Templates

Templates are rendered on the server, never on agents, which only ever
get the finished bytes. They get the instance's CMDB vars, plus C<dn>, a
hash of the instance's C<full_name>, C<slug>, C<group>, C<instance>,
C<hostname>, C<os>, C<os_release>, and C<kernel>, those not known being
undef.

    server_name [% dn.hostname %];
    [% FOREACH port IN PORTS %]listen [% port %];
    [% END %]

Template Toolkit is locked down, as anyone who can commit to the files
dir can write templates:

- No Perl, C<EVAL_PERL> being off, so C<PERL> and C<RAWPERL> blocks fail.

- Includes only reach other synced templates. Absolute and relative
paths are refused, and nothing on disk is ever read.

- No plugins, so C<USE> fails.

- The C<stdout> and C<redirect> filters fail.

A var that is not set renders as nothing, as Template Toolkit does by
default, so use C<dangernoodle files render> to look at what an
instance gets.

=head2 Signing

Templates and sources are never signed themselves. When a files_deploy
job is created, each instance's rendered files, handed out in C<config.json>, are pinned
as a salted hash, the same as any CMDB config. So a signed job is
pinned to the exact bytes each instance is handed, and a sync, CMDB
change, or template
change after the job was made errors that instance's task at pickup
rather than handing out something not signed.

=head1 METHODS

=head2 new

Creates a new object. Nothing is read until a method is called. Dies
if either of these is missing:

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>.

- config :: The config hash ref, for C<files_dir>.

    my $files = Monitoring::Sneck::DangerNoodle::ManagedFiles->new( schema => $schema, config => $dn->config );

=cut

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

=head2 sync

Syncs the sources from C<files_dir>. Returns a hash ref of C<added>,
C<changed>, and C<removed>, array refs of names such as
C<templates/nginx/nginx.conf.tt>, and C<errors>, an array ref of hash
refs of C<name> and C<error>, for sources that could not be read or are
not valid, which are left as they were. Dies if C<files_dir> is not set
or has none of C<files>, C<templates>, or the C<jobs> and C<crons> dirs
of L<Monitoring::Sneck::DangerNoodle::RepoJobs>, so a wrong path does
not remove every source.

Takes C<dry_run>, if true nothing is changed, and C<who>, for history.

    my $report = $files->sync( dry_run => 1 );

=cut

sub sync {
	my ( $self, %opts ) = @_;

	my $dir = $self->{config}{files_dir} // '';
	die('"files_dir" is not set in the config') if $dir eq '';
	my @kind_dirs = grep { -d File::Spec->catdir( $dir, $_ ) } sort( keys(%KINDS) );
	# Any of the dirs shows it is the right path, so a missing one is empty.
	my $has_job_dirs = 0;
	foreach my $job_dir (qw(jobs crons)) {
		if ( -d File::Spec->catdir( $dir, $job_dir ) ) {
			$has_job_dirs = 1;
		}
	}
	if ( !defined( $kind_dirs[0] ) && !$has_job_dirs ) {
		die( '"' . $dir . '" has none of a files, templates, jobs, or crons dir' );
	}

	my %report;
	foreach my $report_list (qw(added changed removed errors)) {
		$report{$report_list} = [];
	}
	my %found;
	foreach my $kind_dir (@kind_dirs) {
		my $root = File::Spec->catdir( $dir, $kind_dir );
		File::Find::find(
			{
				no_chdir => 1,
				wanted   => sub {
					my $path = $File::Find::name;
					return if $path eq $root;
					my $relative_native = File::Spec->abs2rel( $path, $root );
					my $relative        = join( '/', File::Spec->splitdir($relative_native) );
					my $name            = $kind_dir . '/' . $relative;
					if ( basename($path) =~ /\A\./ ) {
						$File::Find::prune = 1 if -d $path;
						return;
					}
					if ( -l $path ) {
						push( @{ $report{errors} }, { name => $name, error => 'symlinks are not allowed' } );
						return;
					}
					return if !-f $path;
					my $error = _source_error( $kind_dir, $relative, $path );
					if ( defined($error) ) {
						push( @{ $report{errors} }, { name => $name, error => $error } );
						return;
					}
					$found{$name} = {
						kind    => $KINDS{$kind_dir},
						path    => $relative,
						content => scalar( read_file( $path, binmode => ':raw' ) ),
					};
				},
			},
			$root
		);
	} ## end foreach my $kind_dir (@kind_dirs)

	my $schema = $self->{schema};
	$schema->txn_dry_run(
		$opts{who},
		$opts{dry_run},
		sub {
			my %bad;
			foreach my $bad_source ( @{ $report{errors} } ) {
				$bad{ $bad_source->{name} } = 1;
			}
			my %stored;
			foreach my $row ( $schema->resultset('ManagedSource')->all ) {
				my $name = _dir_of( $row->kind ) . '/' . $row->path;
				if ( !exists( $found{$name} ) && !$bad{$name} ) {
					push( @{ $report{removed} }, $name );
					$row->delete;
					next;
				}
				$stored{$name} = $row;
			}
			foreach my $name ( sort( keys(%found) ) ) {
				my $source  = $found{$name};
				my %columns = (
					%{$source},
					sha256 => sha256_hex( $source->{content} ),
					size   => length( $source->{content} )
				);
				my $row = $stored{$name};
				if ( !defined($row) ) {
					push( @{ $report{added} }, $name );
					$schema->resultset('ManagedSource')->create( \%columns );
				} elsif ( $row->sha256 ne $columns{sha256} ) {
					push( @{ $report{changed} }, $name );
					$row->update( \%columns );
				}
			} ## end foreach my $name ( sort( keys(%found) ) )
		}
	);
	foreach my $list (qw(added changed removed)) {
		$report{$list} = [ sort( @{ $report{$list} } ) ];
	}
	$report{errors} = [ sort { $a->{name} cmp $b->{name} } @{ $report{errors} } ];

	return \%report;
} ## end sub sync

=head2 list

Returns an array ref of the synced sources, sorted by name, as hash refs
of C<name>, such as C<templates/nginx/nginx.conf.tt>, C<kind>, C<file>
or C<template>, C<path>, its name under its dir, C<sha256>, C<size>, and
C<mtime>.

    my $sources = $files->list;

=cut

sub list {
	my ($self) = @_;

	my @sources;
	my $source_rows = $self->{schema}->resultset('ManagedSource')->search( {}, { order_by => [ 'kind', 'path' ] } );
	foreach my $row ( $source_rows->all ) {
		push(
			@sources,
			{
				name   => _dir_of( $row->kind ) . '/' . $row->path,
				kind   => $row->kind,
				path   => $row->path,
				sha256 => $row->sha256,
				size   => $row->size + 0,
				mtime  => $row->get_column('mtime'),
			}
		);
	} ## end foreach my $row ( $source_rows->all )

	return [ sort { $a->{name} cmp $b->{name} } @sources ];
} ## end sub list

=head2 source

Returns the content of a synced source, as bytes, by its kind, C<file>
or C<template>, and path under its dir, or undef if there is none.

    my $content = $files->source( 'template', 'nginx/nginx.conf.tt' );

=cut

sub source {
	my ( $self, $kind, $path ) = @_;

	my $row = $self->{schema}->resultset('ManagedSource')->find( { kind => $kind, path => $path } );
	return undef if !defined($row);

	return $row->content;
}

=head2 instance_vars

Returns the C<dn> hash ref templates get for an instance, see
L</Templates>, by its ID. Dies if there is no such instance.

    my $dn = $files->instance_vars(4);
    # { full_name => 'www:web:web-01', slug => 'www', group => 'web', instance => 'web-01', hostname => 'web-01', ... }

=cut

sub instance_vars {
	my ( $self, $instance_id ) = @_;

	my $instance = $self->{schema}->resultset('Instance')->find( $instance_id, { prefetch => [ 'slug', 'group' ] } );
	die( 'no instance with the ID ' . $instance_id ) if !defined($instance);

	my %instance_vars = (
		full_name  => join( ':', $instance->slug->name, $instance->group->name, $instance->name ),
		slug       => $instance->slug->name,
		group      => $instance->group->name,
		instance   => $instance->name,
		hostname   => $instance->hostname,
		os         => undef,
		os_release => undef,
		kernel     => undef,
	);
	my $system = $self->{schema}->resultset('InvAreaSystem')->search( { instance_id => $instance_id } )->first;
	if ( defined($system) ) {
		foreach my $key (qw(os os_release kernel)) {
			$instance_vars{$key} = $system->get_column($key);
		}
	}

	return \%instance_vars;
} ## end sub instance_vars

=head2 render

Renders a synced template for an instance. Returns the bytes, UTF-8
encoded. Dies saying why if it does not exist or fails to render.

- template :: Its name under C<templates>.

- vars :: The instance's CMDB vars.

- dn :: As from L</instance_vars>.

    my $content = $files->render( template => 'nginx/nginx.conf.tt', vars => $vars, dn => $dn );

=cut

sub render {
	my ( $self, %opts ) = @_;

	my $templates = $self->_templates;
	my $render    = $self->_renderer($templates);

	return $render->( $opts{template}, $opts{vars}, $opts{dn} );
}

=head2 build_deploy

Builds what an instance gets for a files_deploy job, from its CMDB
system's C<files> var, the config of System::Tasks::Type::files_deploy
but for its C<force>. Returns a hash ref of:

- files :: An array ref sorted by path of hash refs of C<path>, C<state>,
and for C<present>, C<content>, base64, C<sha256>, of the content,
C<from>, the source's name with its dir, such as
C<templates/nginx/nginx.conf.tt>, and C<owner>, C<group>, C<mode>,
C<notify>, C<check>, and C<confirm> if given. Dir entries are expanded
into a file each, see L</Dirs>.

- dirs :: An array ref sorted by path of hash refs of C<path>, without a
trailing slash, C<purge>, 1 or 0, C<notify>, and C<mode>, from
C<dir_mode>, C<owner>, C<group>, and C<confirm> if given. One for each
dir entry, and one for each dir under it with files in it. C<confirm>
is set on the declared dir only, not the dirs under it; it covers what
the dir purges too.

Dies listing what is wrong, such as a C<files> var that is not valid, a
source not synced, a template failing to render, a dir entry with
nothing synced under it, two dir entries giving the same path, a path
that is both a file and a dir, or more than 16 MiB in all.

- vars :: The instance's CMDB vars.

- instance :: As from L</instance_vars>.

    my $deploy = $files->build_deploy( vars => $vars, instance => $dn );

=cut

sub build_deploy {
	my ( $self, %opts ) = @_;

	my $declared = $opts{vars}{files} // {};
	my @invalid  = validate_files($declared);
	die( 'the files var is not valid, ' . join( ', ', @invalid ) ) if defined( $invalid[0] );

	my %build = (
		vars     => $opts{vars},
		instance => $opts{instance},
		render   => undef,
		sources  => undef,
		files    => {},
		dirs     => {},
		expanded => {},
	);
	foreach my $path ( sort( keys( %{$declared} ) ) ) {
		next if $path =~ m{/\z};
		my $entry = $declared->{$path};
		my %file  = ( path => $path, state => $entry->{state} // 'present' );
		foreach my $key (qw(owner group mode notify check)) {
			$file{$key} = $entry->{$key} if defined( $entry->{$key} );
		}
		if ( defined( $entry->{confirm} ) ) {
			$file{confirm} = $entry->{confirm} + 0;
		}
		if ( $file{state} ne 'absent' ) {
			if ( defined( $entry->{source} ) ) {
				$file{content} = $self->_content( \%build, $path, 'file', $entry->{source} );
				$file{from}    = 'files/' . $entry->{source};
			} else {
				$file{content} = $self->_content( \%build, $path, 'render', $entry->{template} );
				$file{from}    = 'templates/' . $entry->{template};
			}
		}
		$build{files}{$path} = \%file;
	} ## end foreach my $path ( sort( keys( %{$declared} ) ))
	# Explicit files win over those from dirs.
	my %explicit;
	foreach my $explicit_path ( keys( %{ $build{files} } ) ) {
		$explicit{$explicit_path} = 1;
	}
	foreach my $path ( sort( keys( %{$declared} ) ) ) {
		my $dir_path;
		if ( $path =~ m{\A(.+)/\z} ) {
			$dir_path = $1;
		}
		next if !defined($dir_path);
		$self->_expand_dir( \%build, $dir_path, $declared->{$path}, \%explicit );
	}

	my @files;
	my $total = 0;
	foreach my $path ( sort( keys( %{ $build{files} } ) ) ) {
		die( $path . " is both a file and a dir\n" ) if exists( $build{dirs}{$path} );
		my $file = $build{files}{$path};
		if ( defined( $file->{content} ) ) {
			my $content = $file->{content};
			$total += length($content);
			die( 'the files come to more than ' . $MAX_DEPLOY . " bytes\n" ) if $total > $MAX_DEPLOY;
			$file->{content} = encode_base64( $content, '' );
			$file->{sha256}  = sha256_hex($content);
		}
		push( @files, $file );
	} ## end foreach my $path ( sort( keys( %{ $build{files}...})))
	my @dirs;
	foreach my $path ( sort( keys( %{ $build{dirs} } ) ) ) {
		my $dir = $build{dirs}{$path};
		delete( $dir->{implied} );
		push( @dirs, $dir );
	}

	return { files => \@files, dirs => \@dirs };
} ## end sub build_deploy

# _content
#
# Gets the bytes of one file for build_deploy, a static file, a template
# rendered, or a template's source as it is.
#
# Args...
#   - build :: The build state hash ref from build_deploy, for the vars,
#     instance, and the renderer, made the first time it is needed.
#   - path :: The path it goes to on the instance, for errors.
#   - how :: 'file' for a static file, 'render' to render a template, or
#     'template' for a template's source as it is.
#   - name :: Its name under files or templates.
#
# Returns the bytes. Dies saying why if it is not synced or fails to
# render.
#
# Example...
#   my $content = $self->_content( \%build, '/etc/motd', 'file', 'motd' );    # "welcome\n"
sub _content {
	my ( $self, $build, $path, $how, $name ) = @_;

	if ( $how eq 'render' ) {
		if ( !defined( $build->{render} ) ) {
			my $templates = $self->_templates;
			$build->{render} = $self->_renderer($templates);
		}
		my $content = eval { $build->{render}->( $name, $build->{vars}, $build->{instance} ) };
		die( $path . ': ' . $EVAL_ERROR ) if !defined($content);
		return $content;
	}
	my $content = $self->source( $how, $name );
	die( $path . ': the ' . $how . ' ' . $name . " is not synced\n" ) if !defined($content);

	return $content;
} ## end sub _content

# _expand_dir
#
# Turns a dir entry of the files var into a file for each source under
# its dir, and the dirs they go in, for build_deploy. Templates ending in
# .tt are rendered and the .tt stripped, other templates and static files
# are copied as they are. Subdirs are kept.
#
# Args...
#   - build :: The build state hash ref from build_deploy, its files and
#     dirs filled in.
#   - dir :: The path of the dir on the instance, without the trailing /.
#   - entry :: Its entry from the files var.
#   - explicit :: Hash ref of the paths declared as files themselves,
#     which are left as declared.
#
# Returns nothing. Dies if nothing is synced under it, a file it gives
# is also given by another dir entry, or one fails, as for _content.
#
# Example...
#   $self->_expand_dir( \%build, '/usr/local/etc/nginx/conf.d', { template => 'nginx/conf.d/', purge => 1 }, \%explicit );
#   # $build{files}{'/usr/local/etc/nginx/conf.d/default.conf'} = { from => 'templates/nginx/conf.d/default.conf.tt', ... }
sub _expand_dir {
	my ( $self, $build, $dir, $entry, $explicit ) = @_;

	my $kind = 'file';
	my $name = $entry->{source};
	if ( defined( $entry->{template} ) ) {
		$kind = 'template';
		$name = $entry->{template};
	}
	$build->{sources} //= $self->list;
	my @sources;
	foreach my $source ( @{ $build->{sources} } ) {
		next if $source->{kind} ne $kind;
		next if index( $source->{path}, $name ) != 0;
		push( @sources, $source );
	}
	die( $dir . '/: nothing is synced under ' . _dir_of($kind) . '/' . $name . "\n" ) if !defined( $sources[0] );

	# The dir itself, and those under it, made if not there.
	my %dir_attrs;
	foreach my $key (qw(owner group)) {
		$dir_attrs{$key} = $entry->{$key} if defined( $entry->{$key} );
	}
	if ( defined( $entry->{dir_mode} ) ) {
		$dir_attrs{mode} = $entry->{dir_mode};
	}
	my $purge = 0;
	if ( $entry->{purge} ) {
		$purge = 1;
	}
	$build->{dirs}{$dir} = { %dir_attrs, path => $dir, purge => $purge, notify => $entry->{notify} // {} };
	if ( defined( $entry->{confirm} ) ) {
		$build->{dirs}{$dir}{confirm} = $entry->{confirm} + 0;
	}

	foreach my $source (@sources) {
		my $relative = substr( $source->{path}, length($name) );
		my $how      = $kind;
		if ( $kind eq 'template' ) {
			my $stripped = $relative;
			$stripped =~ s/\Q$TEMPLATE_SUFFIX\E\z//;
			if ( $stripped ne $relative ) {
				$relative = $stripped;
				$how      = 'render';
			}
		}
		my $path = $dir . '/' . $relative;
		next if $explicit->{$path};
		if ( exists( $build->{expanded}{$path} ) ) {
			die(      $path
					. ' comes from both '
					. $build->{expanded}{$path} . ' and '
					. _dir_of($kind) . '/'
					. $source->{path}
					. "\n" );
		}
		$build->{expanded}{$path} = _dir_of($kind) . '/' . $source->{path};
		my %file = ( path => $path, state => 'present', from => _dir_of($kind) . '/' . $source->{path} );
		foreach my $key (qw(owner group mode notify)) {
			$file{$key} = $entry->{$key} if defined( $entry->{$key} );
		}
		if ( defined( $entry->{confirm} ) ) {
			$file{confirm} = $entry->{confirm} + 0;
		}
		$file{content} = $self->_content( $build, $path, $how, $source->{path} );
		$build->{files}{$path} = \%file;

		my @parts = split( m{/}, $relative );
		pop(@parts);
		my $parent_dir = $dir;
		foreach my $part (@parts) {
			$parent_dir .= '/' . $part;
			$build->{dirs}{$parent_dir} //= { %dir_attrs, path => $parent_dir, purge => 0, notify => {}, implied => 1 };
		}
	} ## end foreach my $source (@sources)

	return;
} ## end sub _expand_dir

=head1 FUNCTIONS

=head2 validate_files

Checks a system's C<files> var, as described under L</Declaring Files>.
Returns a list of what is wrong, empty if it is fine. Whether the
sources are synced is only known when handing them out. Agents check it
again.

    my @errors = validate_files( { 'etc/motd' => { source => 'motd' } } );
    # ( 'path "etc/motd" is not absolute ...' )

=cut

sub validate_files {
	my ($files) = @_;

	return ('it is not a hash') if ref($files) ne 'HASH';

	require Monitoring::Sneck::DangerNoodle::Jobs;
	my @errors;
	foreach my $path ( sort( keys( %{$files} ) ) ) {
		# A path ending in / is a dir, filled from a dir of sources.
		my $is_dir = 0;
		my $plain  = $path;
		if ( $path =~ m{\A(.+)/\z} ) {
			$is_dir = 1;
			$plain  = $1;
		}
		if ( !valid_path($plain) ) {
			push( @errors,
				'path "' . $path . '" is not absolute, or has a . or .. part, a doubled slash, or a newline' );
			next;
		}
		if ( $is_dir && exists( $files->{$plain} ) ) {
			push( @errors, $plain . ' is declared as both a file and a dir' );
		}
		my $entry = $files->{$path};
		if ( ref($entry) ne 'HASH' ) {
			push( @errors, $path . ' is not a hash' );
			next;
		}
		foreach my $key ( sort( keys( %{$entry} ) ) ) {
			if ( !$ENTRY_KEYS{$key} ) {
				push( @errors, $path . ' has a unknown key "' . $key . '"' );
			} elsif ( $DIR_ONLY_KEYS{$key} && !$is_dir ) {
				push( @errors, $path . ' is not a dir, its path not ending in /, so may not have ' . $key );
			}
		}
		my $state = $entry->{state} // 'present';
		my @from  = grep { defined( $entry->{$_} ) } qw(source template);
		if ( ref($state) || ( $state ne 'present' && $state ne 'absent' ) ) {
			push( @errors, $path . ' state must be present or absent' );
		} elsif ( $is_dir && $state eq 'absent' ) {
			push( @errors, $path . ' is a dir, so may not be absent' );
		} elsif ( $state eq 'absent' && defined( $from[0] ) ) {
			push( @errors, $path . ' is absent, so may not have a source or template' );
		} elsif ( $state eq 'present' && scalar(@from) != 1 ) {
			push( @errors, $path . ' needs exactly one of source or template' );
		}
		foreach my $from (@from) {
			my $name = $entry->{$from};
			if ($is_dir) {
				my $source_dir;
				if ( defined($name) && !ref($name) && $name =~ m{\A(.+)/\z} ) {
					$source_dir = $1;
				}
				if ( !defined($source_dir) || !valid_source_name($source_dir) ) {
					push( @errors, $path . ' ' . $from . ' must be a dir name ending in /, as the path does' );
				}
			} elsif ( !valid_source_name($name) ) {
				push( @errors, $path . ' ' . $from . ' is not a valid name' );
			}
		} ## end foreach my $from (@from)
		foreach my $key (qw(owner group)) {
			next if !defined( $entry->{$key} );
			if ( ref( $entry->{$key} ) || $entry->{$key} !~ /\A(?:[0-9]+|[A-Za-z_][A-Za-z0-9_.\-]*)\z/ ) {
				push( @errors, $path . ' ' . $key . ' must be a name or a number' );
			}
		}
		foreach my $key (qw(mode dir_mode)) {
			next if !defined( $entry->{$key} );
			if ( ref( $entry->{$key} ) || $entry->{$key} !~ /\A0?[0-7]{3}\z/ ) {
				push( @errors, $path . ' ' . $key . ' must be octal as a string, 0 to 0777, such as "0644"' );
			}
		}
		if ( defined( $entry->{purge} ) ) {
			if ( !JSON::is_bool( $entry->{purge} ) && ( ref( $entry->{purge} ) || $entry->{purge} !~ /\A[01]\z/ ) ) {
				push( @errors, $path . ' purge must be true or false' );
			}
		}
		if ( $is_dir && defined( $entry->{check} ) ) {
			push( @errors, $path . ' is a dir, so may not have a check' );
		}
		if ( defined( $entry->{notify} ) ) {
			if ( ref( $entry->{notify} ) ne 'HASH' ) {
				push( @errors, $path . ' notify must be a hash of services to restart or reload' );
			} else {
				foreach my $service ( sort( keys( %{ $entry->{notify} } ) ) ) {
					if ( !Monitoring::Sneck::DangerNoodle::Jobs::valid_service_name($service) ) {
						push( @errors, $path . ' notify service "' . $service . '" is not valid' );
					} elsif ( !$NOTIFY_ACTIONS{ $entry->{notify}{$service} // '' } ) {
						push( @errors, $path . ' notify of ' . $service . ' must be restart or reload' );
					}
				}
			}
		} ## end if ( defined( $entry->{notify} ) )
		if ( defined( $entry->{check} ) ) {
			if ( ref( $entry->{check} ) || $entry->{check} !~ /%s/ || $entry->{check} =~ /[\n\r\0]/ ) {
				push( @errors, $path . ' check must be a command with %s, on one line' );
			}
		}
		if ( defined( $entry->{confirm} ) ) {
			my $confirm = $entry->{confirm};
			if ( ref($confirm) || $confirm !~ /\A[0-9]{1,4}\z/ || $confirm < 1 || $confirm > $MAX_CONFIRM ) {
				push( @errors, $path . ' confirm must be a whole number of seconds, 1 to ' . $MAX_CONFIRM );
			}
		}
	} ## end foreach my $path ( sort( keys( %{$files} ) ) )

	return @errors;
} ## end sub validate_files

=head2 valid_path

Returns 1 if a path may be managed, absolute, without C<.> or C<..>
parts, doubled or trailing slashes, newlines, or NULs, otherwise 0.

    valid_path('/etc/motd');           # 1
    valid_path('/etc/../root/x');      # 0

=cut

sub valid_path {
	my ($path) = @_;

	if ( !defined($path) || ref($path) ) {
		return 0;
	}
	return 0 if length($path) > 4096;
	return 0 if $path !~ m{\A/[^/]};
	return 0 if $path =~ m{//|/\z|[\n\r\0]};
	foreach my $part ( split( m{/}, substr( $path, 1 ) ) ) {
		if ( $part eq '.' || $part eq '..' ) {
			return 0;
		}
	}

	return 1;
} ## end sub valid_path

=head2 valid_source_name

Returns 1 if a name is allowed for a source, parts of letters, digits,
and C<_ . @ + = , -> joined by C</>, none starting with C<.>, otherwise
0.

    valid_source_name('nginx/nginx.conf.tt');    # 1

=cut

sub valid_source_name {
	my ($name) = @_;

	if ( !defined($name) || ref($name) ) {
		return 0;
	}
	return 0 if length($name) > 1024;
	foreach my $part ( split( m{/}, $name, -1 ) ) {
		return 0 if $part !~ /\A[A-Za-z0-9_@+=,\-][A-Za-z0-9_.@+=,\-]*\z/;
	}

	return 1;
} ## end sub valid_source_name

=head2 file_drift

Compares the files an instance should have with those in its inventory.
Returns an array ref of hash refs, sorted by path, of C<path>,
C<wanted>, C<present> or C<absent>, and C<status>, C<ok>, C<drift>, or
C<unknown>, with C<why> for the last two.

- files :: The C<files> from L</build_deploy>.

- dirs :: The C<dirs> from L</build_deploy>. Any file in the inventory
under a dir with C<purge> that is not in C<files> is listed too, as
wanted C<absent>, as files_deploy would delete it. Optional.

- have :: Array ref of the instance's C<managed_files> inventory, hash
refs of C<path>, C<sha256>, C<mode>, C<owner>, and C<owner_group>. An
owner or group given as a number only matches a file whose owner or
group has no name.

- known :: If false, there is no managed_files inventory for it, such as
an agent with no C<file_paths>, so each is C<unknown>.

- file_paths :: The agent's C<file_paths> globs, as it last reported them,
or undef if not known. A file they do not cover is C<unknown>, as the
agent neither reports nor deploys it. Optional.

The inventory only covers paths the agent's C<file_paths> allows, so
without C<file_paths>, a file outside them shows as missing. Dirs
themselves are not in the inventory, so are not compared.

    my $drift = file_drift( files => $deploy->{files}, dirs => $deploy->{dirs}, have => \@rows, known => 1 );

=cut

sub file_drift {
	my (%opts) = @_;

	my %have;
	foreach my $have_row ( @{ $opts{have} // [] } ) {
		$have{ $have_row->{path} } = $have_row;
	}
	my @drift;
	if ( $opts{known} ) {
		my %declared;
		foreach my $declared_file ( @{ $opts{files} // [] } ) {
			$declared{ $declared_file->{path} } = 1;
		}
		my %purged;
		foreach my $dir ( @{ $opts{dirs} // [] } ) {
			next if !$dir->{purge};
			foreach my $path ( keys(%have) ) {
				next if index( $path, $dir->{path} . '/' ) != 0;
				next if $declared{$path};
				next if $purged{$path};
				$purged{$path} = 1;
				push(
					@drift,
					{
						path   => $path,
						wanted => 'absent',
						status => 'drift',
						why    => 'not declared, so purged from ' . $dir->{path} . '/'
					}
				);
			} ## end foreach my $path ( keys(%have) )
		} ## end foreach my $dir ( @{ $opts{dirs} // [] } )
	} ## end if ( $opts{known} )
	my $allowed = defined( $opts{file_paths} ) ? file_paths_regex( $opts{file_paths} ) // qr/(?!)/ : undef;
	foreach my $file ( @{ $opts{files} // [] } ) {
		my %item = ( path => $file->{path}, wanted => $file->{state}, status => 'ok', why => undef );
		my $row  = $have{ $file->{path} };
		my @why;
		if ( !$opts{known} ) {
			$item{status} = 'unknown';
			$item{why}    = 'no managed files in the inventory';
			push( @drift, \%item );
			next;
		}
		if ( defined($allowed) && $file->{path} !~ $allowed ) {
			$item{status} = 'unknown';
			$item{why}    = 'not in the agent\'s file_paths, so it neither reports nor deploys it';
			push( @drift, \%item );
			next;
		}
		if ( $file->{state} eq 'absent' ) {
			push( @why, 'present' ) if defined($row);
		} elsif ( !defined($row) ) {
			push( @why, 'missing, or not in the agent\'s file_paths' );
		} else {
			my $have_sha256 = $row->{sha256} // '';
			if ( $have_sha256 ne $file->{sha256} ) {
				push( @why, 'contents differ' );
			}
			if ( defined( $file->{mode} ) && oct( $file->{mode} ) != oct( $row->{mode} // '0' ) ) {
				push( @why, 'mode is ' . ( $row->{mode} // 'unknown' ) );
			}
			# The inventory's field for each, group being a SQL keyword.
			my %fields = ( owner => 'owner', group => 'owner_group' );
			foreach my $key (qw(owner group)) {
				next if !defined( $file->{$key} );
				my $have = $row->{ $fields{$key} };
				if ( ( $have // '' ) ne $file->{$key} ) {
					push( @why, $key . ' is ' . ( $have // 'unknown' ) );
				}
			}
		} ## end else [ if ( $file->{state} eq 'absent' ) ]
		if ( defined( $why[0] ) ) {
			$item{status} = 'drift';
			$item{why}    = join( ', ', @why );
		}
		push( @drift, \%item );
	} ## end foreach my $file ( @{ $opts{files} // [] } )

	return [ sort { $a->{path} cmp $b->{path} } @drift ];
} ## end sub file_drift

=head2 file_paths_regex

Turns a agent's C<file_paths> globs into one regexp matching any of
them, the same way the agent does, or undef if there are none. C<*>
matches within a part, C<?> one character within a part, and C<**> any
number of parts.

    file_paths_regex( ['/usr/local/etc/nginx/**'] );    # matches /usr/local/etc/nginx/sites/a.conf

=cut

sub file_paths_regex {
	my ($globs) = @_;

	my @regexes;
	foreach my $glob ( @{ ref($globs) eq 'ARRAY' ? $globs : [] } ) {
		next if !defined($glob) || ref($glob);
		my $regex = '';
		foreach my $piece ( split( /(\*\*|\*|\?)/, $glob ) ) {
			if ( $piece eq '**' ) {
				$regex .= '.*';
			} elsif ( $piece eq '*' ) {
				$regex .= '[^/]*';
			} elsif ( $piece eq '?' ) {
				$regex .= '[^/]';
			} else {
				$regex .= quotemeta($piece);
			}
		} ## end foreach my $piece ( split( /(\*\*|\*|\?)/, $glob...))
		push( @regexes, $regex );
	} ## end foreach my $glob ( @{ ref($globs) eq 'ARRAY' ? ...})
	return undef if !defined( $regexes[0] );

	my $joined = join( '|', @regexes );

	return qr/\A(?:$joined)\z/;
} ## end sub file_paths_regex

=head2 outside_file_paths

Returns the paths of the files a deploy would write or delete that a
agent's C<file_paths> globs do not cover, sorted, so it would refuse
them.

- files :: The C<files> from L</build_deploy>.

- file_paths :: The agent's C<file_paths> globs. None covers nothing.

    outside_file_paths( [ { path => '/etc/motd' }, { path => '/etc/ssh/sshd_config' } ], ['/etc/motd'] );
    # ( '/etc/ssh/sshd_config' )

=cut

sub outside_file_paths {
	my ( $files, $file_paths ) = @_;

	my $allowed = file_paths_regex($file_paths) // qr/(?!)/;
	my %outside = map { $_->{path} => 1 } grep { defined( $_->{path} ) && $_->{path} !~ $allowed } @{ $files // [] };

	return sort( keys(%outside) );
}

# _templates
#
# Loads every synced template, decoded from UTF-8, for a renderer.
#
# Args...
#   None.
#
# Returns a hash ref of names under templates to their text.
#
# Example...
#   my $templates = $self->_templates;    # { 'nginx/nginx.conf.tt' => "server {\n..." }
sub _templates {
	my ($self) = @_;

	my %templates;
	foreach my $row ( $self->{schema}->resultset('ManagedSource')->search( { kind => 'template' } )->all ) {
		$templates{ $row->path } = decode( 'UTF-8', $row->content );
	}

	return \%templates;
} ## end sub _templates

# _renderer
#
# Makes a function rendering templates from a set of them, locked down as
# described under Templates.
#
# Args...
#   - templates :: Hash ref of template names to their text.
#
# Returns a code ref taking the template name, the CMDB vars, and the dn
# hash ref, returning the rendered bytes, UTF-8 encoded. It dies saying
# why if the template is not there or fails.
#
# Example...
#   my $render = $self->_renderer( { 'motd.tt' => 'hello [% dn.instance %]' } );
#   $render->( 'motd.tt', {}, { instance => 'web-01' } );    # 'hello web-01'
sub _renderer {
	my ( $self, $templates ) = @_;

	return sub {
		my ( $name, $vars, $instance_vars ) = @_;
		die( 'the template ' . ( $name // '' ) . " is not synced\n" ) if !exists( $templates->{ $name // '' } );
		my $provider = Monitoring::Sneck::DangerNoodle::ManagedFiles::_Provider->new(
			INCLUDE_PATH => [$TEMPLATE_ROOT],
			ABSOLUTE     => 0,
			RELATIVE     => 0,
			EVAL_PERL    => 0,
			CACHE_SIZE   => 0,
		);
		$provider->{dn_templates} = $templates;
		my $template = Template->new(
			LOAD_TEMPLATES => [$provider],
			LOAD_PLUGINS   => [ Monitoring::Sneck::DangerNoodle::ManagedFiles::_Plugins->new ],
			EVAL_PERL      => 0,
			ABSOLUTE       => 0,
			RELATIVE       => 0,
			FILTERS        => {
				stdout   => sub { die("the stdout filter is not allowed\n") },
				redirect => sub { die("the redirect filter is not allowed\n") },
			},
		);
		my $output = '';
		my %template_vars;
		if ( defined($vars) ) {
			%template_vars = %{$vars};
		}
		$template_vars{dn} = $instance_vars // {};
		if ( !$template->process( $name, \%template_vars, \$output ) ) {
			die( 'the template ' . $name . ' failed, ' . $template->error . "\n" );
		}
		return encode( 'UTF-8', $output );
	}; ## end sub
} ## end sub _renderer

# _dir_of
#
# Gives the dir under files_dir a kind of source is in.
#
# Args...
#   - kind :: 'file' or 'template'.
#
# Returns 'files' or 'templates'.
#
# Example...
#   _dir_of('template');    # 'templates'
sub _dir_of {
	my ($kind) = @_;

	return 'templates' if $kind eq 'template';

	return 'files';
}

# _source_error
#
# Checks a file found under files_dir.
#
# Args...
#   - kind_dir :: 'files' or 'templates'.
#   - name :: Its name under that dir.
#   - path :: Its path on disk.
#
# Returns why it can not be synced, or undef if it can be.
#
# Example...
#   _source_error( 'templates', 'motd.tt', '/srv/files/templates/motd.tt' );    # undef
sub _source_error {
	my ( $kind_dir, $name, $path ) = @_;

	return 'the name is not valid'                if !valid_source_name($name);
	return 'it is over ' . $MAX_SOURCE . ' bytes' if -s $path > $MAX_SOURCE;
	return undef                                  if $kind_dir ne 'templates';

	my $bytes = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	return 'it could not be read' if !defined($bytes);
	my $text = eval { decode( 'UTF-8', $bytes, Encode::FB_CROAK ) };
	return 'it is not UTF-8' if !defined($text);
	my $parser = Template::Parser->new( EVAL_PERL => 0 );
	if ( !$parser->parse($text) ) {
		return 'it does not compile, ' . ( $parser->error // 'for no reason given' );
	}

	return undef;
} ## end sub _source_error

package Monitoring::Sneck::DangerNoodle::ManagedFiles::_Provider;

# A Template::Provider reading templates from those synced, never the
# disk. Paths come in under $TEMPLATE_ROOT, so includes only reach other
# synced templates.

use parent 'Template::Provider';

# _template_modified
#
# Says if a template exists, for Template::Provider.
#
# Args...
#   - path :: The path, under $TEMPLATE_ROOT.
#
# Returns 1 if it is synced, else undef.
#
# Example...
#   $provider->_template_modified('/dangernoodle-templates/motd.tt');    # 1
sub _template_modified {
	my ( $self, $path ) = @_;

	my $name = _name($path);
	return undef if !defined($name);
	return undef if !exists( $self->{dn_templates}{$name} );

	return 1;
}

# _template_content
#
# Gives a template's text, for Template::Provider.
#
# Args...
#   - path :: The path, under $TEMPLATE_ROOT.
#
# Returns a list of the text, a error or undef, and the modified time.
#
# Example...
#   my ( $text, $error, $mtime ) = $provider->_template_content('/dangernoodle-templates/motd.tt');
sub _template_content {
	my ( $self, $path ) = @_;

	my $name = _name($path);
	if ( !defined($name) || !exists( $self->{dn_templates}{$name} ) ) {
		return ( undef, 'template not found: ' . ( $name // $path ), undef );
	}

	return ( $self->{dn_templates}{$name}, undef, 1 );
} ## end sub _template_content

# _name
#
# Turns a provider path into a template name.
#
# Args...
#   - path :: The path, under $TEMPLATE_ROOT.
#
# Returns the name, or undef if it is not under $TEMPLATE_ROOT.
#
# Example...
#   _name('/dangernoodle-templates/nginx/a.tt');    # 'nginx/a.tt'
sub _name {
	my ($path) = @_;

	my $root = $Monitoring::Sneck::DangerNoodle::ManagedFiles::TEMPLATE_ROOT . '/';
	return undef if index( $path // '', $root ) != 0;

	return substr( $path, length($root) );
}

package Monitoring::Sneck::DangerNoodle::ManagedFiles::_Plugins;

# A Template::Plugins allowing no plugins.

use parent 'Template::Plugins';

# fetch
#
# Refuses every plugin, for Template::Plugins.
#
# Args...
#   - name :: The plugin.
#
# Returns a list of the error and Template's error status.
#
# Example...
#   $plugins->fetch('File');    # ( 'plugin File is not allowed', STATUS_ERROR )
sub fetch {
	my ( $self, $name ) = @_;

	return ( 'plugin ' . $name . ' is not allowed', Template::Constants::STATUS_ERROR );
}

1;

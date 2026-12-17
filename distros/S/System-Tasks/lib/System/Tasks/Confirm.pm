package System::Tasks::Confirm;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use Errno          qw(ENOENT);
use File::Basename qw(dirname basename);
use File::Glob     qw(bsd_glob GLOB_NOSORT);
use File::Path     qw(make_path remove_tree);
use File::Slurp    qw(read_file write_file);
use File::Spec;
use JSON;
use System::InvAndConf::Services;
use System::Tasks::Type::files_deploy;

=head1 NAME

System::Tasks::Confirm - backs files up for confirm or roll back

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The longest confirm window a task may ask for, in seconds.
our $MAX_WINDOW = 3600;

# The most confirm_paths a task may give.
our $MAX_PATHS = 100;

=head1 SYNOPSIS

    use System::Tasks::Confirm;

    my $store = System::Tasks::Confirm->new(
        dir     => '/var/db/tasks/rollback',
        task_id => 4,
        window  => 60,
        notify  => { pf => 'reload' },
    );
    $store->backup('/etc/pf.conf');
    ...
    $store->start_window;
    # then either
    $store->discard;
    # or
    my $restored = $store->rollback;

=head1 DESCRIPTION

A task with C<confirm> in its details, or a files_deploy task changing a
file or dir with C<confirm>, must be confirmed within that many seconds of
finishing. Before anything is changed, the files it may change are
copied here, and if it is not confirmed in time, they are put
back. See L<System::Tasks/CONFIRM>.

Each task gets a record, C<DIR/TASK_ID.json>, and its copies go in
C<DIR/TASK_ID/>. The record is saved after every change to it, so if the
program running it dies or the host reboots, it can roll back when it
starts again. It is JSON of...

- version :: 1. L</load> refuses a record of any other.

- task_id :: The task ID.

- window :: Seconds the task has to be confirmed in.

- deadline :: Seconds since the epoch the window ends at, once the task
has finished. Missing until then.

- notify :: Hash of service names to C<restart> or C<reload>, done after a
rollback, from the task's C<confirm_notify>.

- restart :: 1 if the program running the task exits after a rollback, as for one replacing itself
task. Missing otherwise.

- reapply :: Array of commands, each a array of its args, run after a
rollback to put the files back into effect, as network_config's
C<netplan apply>. Empty for none.

- files :: Array of hashes of C<path>, and either C<backup>, the name of
its copy, with C<mode>, C<uid>, and C<gid>, or C<absent>, 1 if it was not
there, or C<made_dir>, 1 for a dir the task made, or C<dir_attrs>, 1
for a dir whose mode or owner the task set, with its C<mode>, C<uid>,
and C<gid> before. A C<backup> or C<absent> one may have C<notify>, as for
a files_deploy file.

Paths are under C<$System::Tasks::Type::files_deploy::ROOT>,
so tests can point it at a fake tree.

=head1 METHODS

=head2 new

Starts a record for a task and saves it. Dies if it can not be saved.

- dir :: Required. The dir records are kept in.

- task_id :: Required. The task ID.

- window :: Seconds the task has to be confirmed in. Default :: 0

- notify :: Hash ref of services to restart or reload after a rollback.

- restart :: If true, the program running the task exits after a
rollback, so init starts what was put back, as for a task replacing that
program.

=cut

sub new {
	my ( $class, %opts ) = @_;

	foreach my $required (qw(dir task_id)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		dir     => $opts{dir},
		task_id => $opts{task_id},
		window  => $opts{window} // 0,
		notify  => { %{ $opts{notify} // {} } },
		files   => [],
		restart => $opts{restart} ? 1 : 0,
		reapply => [],
	};
	bless $self;

	make_path( $self->_backup_dir, { mode => oct('0700') } );
	$self->save;

	return $self;
} ## end sub new

=head2 load

Loads a saved record. Dies if it can not be read or is not valid.

    my $store = System::Tasks::Confirm->load('/var/db/tasks/rollback/4.json');

=cut

sub load {
	my ( $class, $path ) = @_;

	my $json = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($json) ) {
		die( 'could not read ' . $path . ': ' . $OS_ERROR . "\n" );
	}
	my $record = eval { JSON->new->decode($json) };
	my $valid  = 0;
	if (   ref($record) eq 'HASH'
		&& ( $record->{version} // '' ) eq '1'
		&& defined( $record->{task_id} )
		&& ref( $record->{files} ) eq 'ARRAY' )
	{
		$valid = 1;
	}
	if ( !$valid ) {
		die( $path . " is not a valid rollback record\n" );
	}

	my $self = {
		dir      => dirname($path),
		task_id  => $record->{task_id},
		window   => $record->{window} // 0,
		deadline => $record->{deadline},
		notify   => $record->{notify} // {},
		restart  => $record->{restart} ? 1 : 0,
		files    => $record->{files},
		reapply  => $record->{reapply} // [],
	};
	bless $self;

	return $self;
} ## end sub load

=head2 records

Class method. Returns the paths of the records in a dir, oldest task
first.

    my @paths = System::Tasks::Confirm->records('/var/db/tasks/rollback');

=cut

sub records {
	my ( $class, $dir ) = @_;

	return () if !-d $dir;
	opendir( my $dh, $dir ) or return ();
	my @task_ids;
	foreach my $entry ( readdir($dh) ) {
		if ( $entry =~ /\A(?<task_id>[0-9]+)\.json\z/ ) {
			push( @task_ids, $LAST_PAREN_MATCH{task_id} );
		}
	}
	closedir($dh);

	my @paths;
	foreach my $task_id ( sort { $a <=> $b } @task_ids ) {
		push( @paths, File::Spec->catfile( $dir, $task_id . '.json' ) );
	}

	return @paths;
} ## end sub records

=head2 task_id

Returns the task ID.

=head2 window

Returns the seconds the task has to be confirmed in.

=head2 restart

Returns 1 if the program running the task exits after a rollback, see L</new>.

=head2 deadline

Returns the seconds since the epoch the window ends at, or undef before
L</start_window>.

=cut

sub task_id {
	my ($self) = @_;
	return $self->{task_id};
}

sub window {
	my ($self) = @_;
	return $self->{window};
}

sub restart {
	my ($self) = @_;
	return $self->{restart};
}

sub deadline {
	my ($self) = @_;
	return $self->{deadline};
}

=head2 extend

Makes the window at least this many seconds, and saves.

    $store->extend(90);

=cut

sub extend {
	my ( $self, $seconds ) = @_;

	if ( $seconds > $self->{window} ) {
		$self->{window} = $seconds;
		$self->save;
	}

	return;
} ## end sub extend

=head2 backed_up

Returns the number of files and dirs recorded, so 0 if nothing was
backed up.

=cut

sub backed_up {
	my ($self) = @_;

	return scalar( @{ $self->{files} } );
}

=head2 backup

Copies a file, with its mode and owner, before it is changed, or notes
it was not there, so a rollback deletes it. A file already recorded only
has the notify added. Saves the record. Dies if it can not be copied,
is a symlink or not a plain file, or can not be looked at for a reason
but its not being there, such as a part of its path not being a dir.

- path :: The path.

- notify :: Optional hash ref of services to restart or reload if it is
put back.

    $store->backup( '/etc/pf.conf', notify => { pf => 'reload' } );

=cut

sub backup {
	my ( $self, $path, %opts ) = @_;

	my $notify = $opts{notify} // {};
	my $known  = $self->_entry($path);
	if ( defined($known) ) {
		$known->{notify} = _merge_notify( $known->{notify}, $notify );
		$self->save;
		return;
	}

	my $full  = $System::Tasks::Type::files_deploy::ROOT . $path;
	my %entry = ( path => $path, notify => { %{$notify} } );
	my @stat  = lstat($full);
	if ( !defined( $stat[0] ) ) {
		# Only one not there is noted as absent, as a rollback deletes those.
		if ( $OS_ERROR != ENOENT ) {
			die( 'could not look at ' . $path . ' to back it up: ' . $OS_ERROR . "\n" );
		}
		$entry{absent} = 1;
	} else {
		die( $path . " is a symlink, so can not be backed up\n" )        if -l $full;
		die( $path . " is not a plain file, so can not be backed up\n" ) if !-f $full;
		my $content = read_file( $full, binmode => ':raw', err_mode => 'quiet' );
		if ( !defined($content) ) {
			die( 'could not read ' . $path . ' to back it up: ' . $OS_ERROR . "\n" );
		}
		my $backup_name = scalar( @{ $self->{files} } ) . '-' . basename($path);
		my $backup_path = File::Spec->catfile( $self->_backup_dir, $backup_name );
		my $written
			= write_file( $backup_path, { binmode => ':raw', perms => oct('0600'), err_mode => 'quiet' }, $content );
		if ( !$written ) {
			die( 'could not back up ' . $path . ' to ' . $backup_path . ': ' . $OS_ERROR . "\n" );
		}
		# lstat fields 2, 4, and 5 are the mode, uid, and gid.
		$entry{backup} = $backup_name;
		$entry{mode}   = $stat[2] & oct('07777');
		$entry{uid}    = $stat[4];
		$entry{gid}    = $stat[5];
	} ## end else [ if ( !defined( $stat[0] ) ) ]
	push( @{ $self->{files} }, \%entry );
	$self->save;

	return;
} ## end sub backup

=head2 made_dir

Notes a dir the task made, so a rollback removes it if it is empty.
Saves the record.

    $store->made_dir('/usr/local/etc/nginx/conf.d');

=cut

sub made_dir {
	my ( $self, $path ) = @_;

	return if defined( $self->_entry($path) );
	push( @{ $self->{files} }, { path => $path, made_dir => 1 } );
	$self->save;

	return;
}

=head2 dir_attrs

Notes a dir's mode and owner before the task sets them, so a rollback
puts them back. A dir already recorded is left as it is. Saves the
record. Dies if it is a symlink, not a dir, or can not be looked at.

- path :: The path.

    $store->dir_attrs('/usr/local/etc/nginx');

=cut

sub dir_attrs {
	my ( $self, $path ) = @_;

	return if defined( $self->_entry($path) );
	my $full = $System::Tasks::Type::files_deploy::ROOT . $path;
	my @stat = lstat($full);
	die( 'could not look at ' . $path . ' to note its mode and owner: ' . $OS_ERROR . "\n" ) if !defined( $stat[0] );
	die( $path . " is not a dir, so its mode and owner can not be noted\n" )                 if -l $full || !-d $full;
	# lstat fields 2, 4, and 5 are the mode, uid, and gid.
	push(
		@{ $self->{files} },
		{ path => $path, dir_attrs => 1, mode => $stat[2] & oct('07777'), uid => $stat[4], gid => $stat[5] }
	);
	$self->save;

	return;
} ## end sub dir_attrs

=head2 start_window

Starts the window, setting the deadline to now plus the window, and
saves. Returns the deadline.

=cut

sub start_window {
	my ($self) = @_;

	$self->{deadline} = time + $self->{window};
	$self->save;

	return $self->{deadline};
}

=head2 reapply

The commands to run after the files are put back on a rollback, each a
array ref, as a network_config task's plan gives them, so a restored
config is put into effect. Given a array ref, sets and saves them.
Returns the array ref.

    $store->reapply( [ [ 'netplan', 'apply' ] ] );

=cut

sub reapply {
	my ( $self, $commands ) = @_;

	if ( defined($commands) ) {
		$self->{reapply} = [ map { [ @{$_} ] } @{$commands} ];
		$self->save;
	}

	return $self->{reapply};
} ## end sub reapply

=head2 save

Writes the record, via a temp file renamed into place. Dies if it can
not be written.

=cut

sub save {
	my ($self) = @_;

	my %record = (
		version => 1,
		task_id => $self->{task_id},
		window  => $self->{window},
		notify  => $self->{notify},
		files   => $self->{files},
		reapply => $self->{reapply},
	);
	if ( $self->{restart} ) {
		$record{restart} = 1;
	}
	if ( defined( $self->{deadline} ) ) {
		$record{deadline} = $self->{deadline};
	}
	my $path    = $self->_record_path;
	my $temp    = $path . '.tmp';
	my $json    = JSON->new->canonical(1)->encode( \%record );
	my $written = write_file( $temp, { binmode => ':raw', perms => oct('0600'), err_mode => 'quiet' }, $json );
	if ( !$written ) {
		die( 'could not write ' . $temp . ': ' . $OS_ERROR . "\n" );
	}
	if ( !rename( $temp, $path ) ) {
		my $error = 'could not rename ' . $temp . ' to ' . $path . ': ' . $OS_ERROR . "\n";
		unlink($temp);
		die($error);
	}

	return;
} ## end sub save

=head2 rollback

Puts back every file recorded, newest first: copies are written to a
temp file in the same dir, given their mode and owner, and renamed into
place, files that were not there are deleted, dirs the task made are
removed if empty, and dirs it set the mode and owner of get theirs back.
One failing does not stop the rest. Nothing is run.

Returns a hash ref of...

- restored :: The number of files put back or deleted, and dirs given
back their mode and owner. Dirs removed are not counted.

- failed :: The number that could not be.

- lines :: Array ref of lines saying what was done, without newlines.

- errors :: Array ref of lines saying what could not be done, without
newlines.

- notify :: Hash ref of services to restart or reload, those of the
files put back and the record's, a restart winning.

    my $restored = $store->rollback;

=cut

sub rollback {
	my ($self) = @_;

	my $root   = $System::Tasks::Type::files_deploy::ROOT;
	my %result = (
		restored => 0,
		failed   => 0,
		lines    => [],
		errors   => [],
		notify   => { %{ $self->{notify} } },
	);
	foreach my $entry ( reverse( @{ $self->{files} } ) ) {
		my $path = $entry->{path};
		my $full = $root . $path;
		my $error;
		my $done;
		if ( $entry->{made_dir} ) {
			# A dir with something left in it, such as a file not managed, stays.
			if ( rmdir($full) ) {
				push( @{ $result{lines} }, 'removed dir ' . $path . '/' );
			}
			next;
		}
		if ( $entry->{dir_attrs} ) {
			# The owner first, as setting it may clear setuid and setgid bits.
			if ( -l $full || !-d $full ) {
				$error = $path . ' is no longer a dir, so its mode and owner were not put back';
			} elsif ( chown( $entry->{uid}, $entry->{gid}, $full ) && chmod( $entry->{mode}, $full ) ) {
				$done = 'put back the mode and owner of dir ' . $path . '/';
			} else {
				$error = 'could not put back the mode and owner of dir ' . $path . ': ' . $OS_ERROR;
			}
		} elsif ( $entry->{absent} ) {
			if ( !-e $full && !-l $full ) {
				next;
			}
			if ( unlink($full) ) {
				$done = 'deleted ' . $path . ', as it was not there before';
			} else {
				$error = 'could not delete ' . $path . ': ' . $OS_ERROR;
			}
		} else {
			$error = $self->_restore($entry);
			if ( !defined($error) ) {
				$done = 'put back ' . $path;
			}
		}
		if ( defined($error) ) {
			$result{failed}++;
			push( @{ $result{errors} }, $error );
			next;
		}
		$result{restored}++;
		push( @{ $result{lines} }, $done );
		$result{notify} = _merge_notify( $result{notify}, $entry->{notify} );
	} ## end foreach my $entry ( reverse( @{ $self->{files} ...}))

	return \%result;
} ## end sub rollback

=head2 discard

Removes the record and the copies, once the task was confirmed or rolled
back.

=cut

sub discard {
	my ($self) = @_;

	remove_tree( $self->_backup_dir );
	unlink( $self->_record_path );

	return;
}

=head1 FUNCTIONS

=head2 check_details

Checks the confirm keys of a task's details, C<confirm>,
C<confirm_paths>, and C<confirm_notify>. Dies listing what is not valid.
Returns 1 if fine.

    check_details( { confirm => 60, confirm_paths => ['/etc/pf.conf'], confirm_notify => { pf => 'reload' } } );

=cut

sub check_details {
	my ($details) = @_;

	my @errors;
	my $has_confirm = defined( $details->{confirm} );
	if ($has_confirm) {
		my $confirm = $details->{confirm};
		if ( ref($confirm) || $confirm !~ /\A[0-9]{1,4}\z/ || $confirm < 1 || $confirm > $MAX_WINDOW ) {
			push( @errors, '"confirm" must be seconds from 1 to ' . $MAX_WINDOW );
		}
	}
	if ( defined( $details->{confirm_paths} ) ) {
		my $paths = $details->{confirm_paths};
		if ( !$has_confirm ) {
			push( @errors, '"confirm_paths" needs "confirm"' );
		}
		if ( ref($paths) ne 'ARRAY' || !defined( $paths->[0] ) || scalar( @{$paths} ) > $MAX_PATHS ) {
			push( @errors, '"confirm_paths" must be a array of 1 to ' . $MAX_PATHS . ' paths' );
		} else {
			foreach my $path ( @{$paths} ) {
				if ( !_valid_glob($path) ) {
					push( @errors, 'confirm path "' . ( $path // '' ) . '" is not valid' );
				}
			}
		}
	} ## end if ( defined( $details->{confirm_paths} ) )
	if ( defined( $details->{confirm_notify} ) ) {
		my $notify = $details->{confirm_notify};
		if ( !$has_confirm ) {
			push( @errors, '"confirm_notify" needs "confirm"' );
		}
		if ( ref($notify) ne 'HASH' ) {
			push( @errors, '"confirm_notify" must be a hash of services to restart or reload' );
		} else {
			foreach my $service ( sort( keys( %{$notify} ) ) ) {
				my $action          = $notify->{$service} // '';
				my $name_is_valid   = System::InvAndConf::Services::valid_service_name($service);
				my $action_is_valid = $action =~ /\A(?:restart|reload)\z/;
				if ( !$name_is_valid || !$action_is_valid ) {
					push( @errors, 'confirm_notify of ' . $service . ' is not valid' );
				}
			}
		} ## end else [ if ( ref($notify) ne 'HASH' ) ]
	} ## end if ( defined( $details->{confirm_notify} ))
	if ( defined( $errors[0] ) ) {
		die( join( ', ', @errors ) . "\n" );
	}

	return 1;
} ## end sub check_details

=head2 expand_paths

Turns C<confirm_paths> into the paths to back up. A glob, with C<*>,
C<?>, or C<[>, gives the plain files matching it now, and a path without
one is given as is, there or not, though its dir must be. Each must
match C<file_paths>, and not be a dir, a symlink, or under one. Dies
listing those that are not allowed.

- paths :: Array ref of paths and globs.

- file_paths :: Array ref of the C<file_paths> globs.

    my @paths = expand_paths( [ '/etc/pf.conf', '/etc/pf.d/*' ], ['/etc/pf**'] );

=cut

sub expand_paths {
	my ( $paths, $file_paths ) = @_;

	my $root    = $System::Tasks::Type::files_deploy::ROOT;
	my $allowed = System::Tasks::Type::files_deploy::paths_regex($file_paths);
	my @errors;
	my @expanded;
	my %seen;
	foreach my $glob ( @{$paths} ) {
		my @matched;
		if ( $glob =~ /[*?\[]/ ) {
			foreach my $match ( sort( bsd_glob( $root . $glob, GLOB_NOSORT ) ) ) {
				next if !-f $match && !-l $match;
				push( @matched, substr( $match, length($root) ) );
			}
		} else {
			push( @matched, $glob );
		}
		foreach my $path (@matched) {
			next if $seen{$path};
			$seen{$path} = 1;
			if ( !defined($allowed) || $path !~ $allowed ) {
				push( @errors, $path . " is not in file_paths" );
				next;
			}
			my $unsafe = System::Tasks::Type::files_deploy::safe_path($path);
			if ( defined($unsafe) ) {
				push( @errors, $path . ': ' . $unsafe );
				next;
			}
			push( @expanded, $path );
		} ## end foreach my $path (@matched)
	} ## end foreach my $glob ( @{$paths} )
	if ( defined( $errors[0] ) ) {
		die( 'confirm_paths not allowed, ' . join( ', ', @errors ) . "\n" );
	}

	return @expanded;
} ## end sub expand_paths

# _record_path
#
# Gives where the task's record is kept.
#
# Args...
#   None.
#
# Returns the path, DIR/TASK_ID.json.
#
# Example...
#   $self->_record_path;    # '/var/db/tasks/rollback/4.json'
sub _record_path {
	my ($self) = @_;

	return File::Spec->catfile( $self->{dir}, $self->{task_id} . '.json' );
}

# _backup_dir
#
# Gives where the task's copies are kept.
#
# Args...
#   None.
#
# Returns the path, DIR/TASK_ID.
#
# Example...
#   $self->_backup_dir;    # '/var/db/tasks/rollback/4'
sub _backup_dir {
	my ($self) = @_;

	return File::Spec->catdir( $self->{dir}, $self->{task_id} );
}

# _entry
#
# Finds the record's entry for a path.
#
# Args...
#   - path :: The path.
#
# Returns the entry hash ref, or undef if it is not recorded.
#
# Example...
#   my $entry = $self->_entry('/etc/pf.conf');
sub _entry {
	my ( $self, $path ) = @_;

	foreach my $entry ( @{ $self->{files} } ) {
		return $entry if $entry->{path} eq $path;
	}

	return undef;
}

# _restore
#
# Puts one backed up file back: its copy is written to a new temp file in
# the same dir, never through a symlink, given its mode and owner, and
# renamed into place.
#
# Args...
#   - entry :: The file's entry from the record, with backup, mode, uid,
#     and gid.
#
# Returns undef if done, else why not.
#
# Example...
#   my $error = $self->_restore( { path => '/etc/pf.conf', backup => '0-pf.conf', mode => 0600, uid => 0, gid => 0 } );
sub _restore {
	my ( $self, $entry ) = @_;

	my $path    = $entry->{path};
	my $full    = $System::Tasks::Type::files_deploy::ROOT . $path;
	my $copy    = File::Spec->catfile( $self->_backup_dir, $entry->{backup} );
	my $content = read_file( $copy, binmode => ':raw', err_mode => 'quiet' );
	if ( !defined($content) ) {
		return 'could not read the copy of ' . $path . ': ' . $OS_ERROR;
	}
	my $temp = dirname($full) . '/.system-tasks-rollback-' . $PID . '-' . basename($full);
	# One left by a earlier run of this PID.
	unlink($temp);
	my $write_error = System::Tasks::Type::files_deploy::write_new_file( $temp, $content, $entry->{uid}, $entry->{gid},
		$entry->{mode} );
	return $write_error if defined($write_error);
	if ( !rename( $temp, $full ) ) {
		my $error = 'could not rename ' . $temp . ' to ' . $full . ': ' . $OS_ERROR;
		unlink($temp);
		return $error;
	}

	return undef;
} ## end sub _restore

# _merge_notify
#
# Adds one set of services to restart or reload to another, a restart
# winning over a reload.
#
# Args...
#   - into :: Hash ref of service names to restart or reload, may be
#     undef.
#   - from :: Hash ref to add, may be undef.
#
# Returns a new hash ref of both.
#
# Example...
#   _merge_notify( { pf => 'reload' }, { pf => 'restart', sshd => 'reload' } );
#   # { pf => 'restart', sshd => 'reload' }
sub _merge_notify {
	my ( $into, $from ) = @_;

	my %merged = %{ $into // {} };
	foreach my $service ( keys( %{ $from // {} } ) ) {
		next if ( $merged{$service} // '' ) eq 'restart';
		$merged{$service} = $from->{$service};
	}

	return \%merged;
} ## end sub _merge_notify

# _valid_glob
#
# Checks a confirm_paths entry: absolute, at most 1024 characters, without
# . or .. parts, doubled or trailing slashes, newlines, or NULs.
#
# Args...
#   - glob :: The path or glob.
#
# Returns 1 if valid, else 0.
#
# Example...
#   _valid_glob('/etc/pf.d/*.conf');    # 1
sub _valid_glob {
	my ($glob) = @_;

	return 0 if !defined($glob);
	return 0 if ref($glob);
	return 0 if length($glob) > 1024;

	return System::Tasks::Type::files_deploy::valid_path($glob);
}

1;

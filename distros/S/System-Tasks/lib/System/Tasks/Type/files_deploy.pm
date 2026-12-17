package System::Tasks::Type::files_deploy;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use Digest::SHA    qw(sha256_hex);
use Encode         qw(decode);
use Fcntl          qw(O_WRONLY O_CREAT O_EXCL O_RDONLY O_NOFOLLOW O_NONBLOCK);
use File::Basename qw(dirname basename);
use File::Find     ();
use File::Slurp    qw(read_file write_file);
use MIME::Base64   qw(decode_base64);
use System::InvAndConf::Services;
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();
use English                   qw(-no_match_vars);
use File::Path                qw(remove_tree);
use Time::HiRes               qw(time);
use System::Tasks             qw(write_output job_config);

=head1 NAME

System::Tasks::Type::files_deploy - writing and deleting files, then restarting what they notify

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Services never restarted or reloaded, such as that of the program
# running the task. Empty by default, the caller adding its own.
our @REFUSE = ();

# Put in front of every path, so tests can point it at a fake tree.
our $ROOT = '';

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp', file_paths => ['/etc/motd'] );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'files_deploy',
            job_details => { config => { files => [ { path => '/etc/motd', state => 'present', content => $base64, sha256 => $sha256 } ] } },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Writes and deletes the files the C<config> in the job details
declares, already rendered, only where allowed, then restarts or
reloads the services they notify. Templates are never rendered here.

=head2 Config

A hash ref of...

- files :: Array ref of hash refs of...

  - path :: The absolute path.

  - state :: C<present> or C<absent>.

  - content, sha256 :: For present, the base64 of its contents, so it
  may be binary, and the SHA256 of them.

  - mode, owner, group :: Optional. The mode as a octal string of 3 or 4
  digits, such as C<0644> or C<4755>, and a name or ID for each of the
  others. Without a mode, a existing file keeps its whole mode, setuid,
  setgid, and sticky bits included.

  - check :: Optional. A command checking it before it is put in place,
  see below.

  - notify :: Optional. Hash ref of service names to C<restart> or
  C<reload>.

  - confirm :: Optional. Seconds, see below.

- dirs :: Optional. Array ref of hash refs of C<path>, C<mode>,
C<owner>, C<group>, C<purge>, C<notify>, and C<confirm>, see L</Dirs>.

- force :: Optional. Allow restarting or reloading ssh or sshd, see
L<System::InvAndConf::Services/Protected Services>.

=head2 Where It May Write

Only paths matching one of the C<file_paths> globs are touched,
and with none set, which is the default, the task refuses every file.
In a glob, C<*> matches within a part of a path, C<?> one character,
and C<**> any number of parts.

    "file_paths": [ "/usr/local/etc/nginx/**", "/etc/motd" ]

On top of that, a file is refused if any dir on its way is a symlink, or
it is itself a symlink or not a plain file, so a symlink can never lead
a write out of the allowed paths.

=head2 What Is Done

Each file is compared with what is there, by contents, mode, owner, and
group, and skipped if they all match.

- A file whose contents differ, or that is not there, is written to a
temp file in the same dir, given its mode and owner, checked if it has
a C<check>, and renamed into place, so it is never seen half written.

- A file whose contents match but mode or owner differ just has those
set.

- A file declared C<absent> is deleted if there.

A new file gets C<0644>, root, and the group of its dir unless given, a
existing one keeps what it has for anything not given.

A C<check>, such as C<nginx -t -c %s>, is only run if
C<file_checks> is true, otherwise any file with one is refused. It is
split on whitespace and run without a shell, C<%s> being the temp
file's path, and the file is not put in place unless it exits 0.

After every file is done, each service named by the C<notify> of a file
that was written or deleted is restarted or reloaded, once, a restart
winning if both were asked for. Restarting or reloading ssh or sshd,
or the others in L<System::InvAndConf::Services/Protected Services>, needs the
config's C<force>. Services in C<@REFUSE> are never touched. One not
found, masked, or whose status can not be read fails the task.

A file that can not be done does not stop the rest, but the task fails,
and the services it notifies are left alone.

A file or dir with C<confirm>, seconds from 1 to 3600, has the task
confirm or roll back, see L<System::Tasks/CONFIRM>.
A dir's C<confirm> covers the files purged from it.

=head2 Dirs

The config's C<dirs> are each done
before any file, parents first. One not there is made, with C<0755>,
root, and the group of its parent unless given, and one there has its
mode and owner set if given and different. One that is a symlink, not a
dir, or under a symlink is refused, and so are the files in it. Dirs
not listed are never made, so a single file's dir must already be
there.

A dir with C<purge> has every plain file under it, at any depth, not in
C<files> deleted once the files are written, notifying the dir's
C<notify> services. Symlinks are neither followed nor deleted, and the
temp files of a run, C<.system-tasks-*>, are left alone. One that is not
in C<file_paths> is not deleted, and fails the task.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
The task fails if any dir, file, or notify failed, with exit 1, or a
failed restart or reload's own exit. A check or restart that can not be
run, such as one not found, fails as one exiting non-zero does, with
exit undef if it is the first failure. A check, restart, or reload
timing out, being canceled, or being killed by C<stop> stops the rest: no more
files are done, and no services are restarted or reloaded, and the task
ends with that state. Dies if the plan can not be made at all, such as a
config that is not valid, which L<System::Tasks/run> turns into errored.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $start_time = time;
	my $plan       = plan(
		details     => $task->{job_details},
		file_paths  => $tasks->{file_paths},
		file_checks => $tasks->{file_checks},
	);

	my $dir       = $tasks->task_dir($task);
	my $deadline  = $start_time + ( $task->{run_timeout} // 3600 );
	my %step_opts = %{$opts};
	my $spawn     = sub {
		my ( $command, $env ) = @_;
		write_output( $out, 'stdout', '+ ' . join( ' ', @{$command} ) . "\n" );
		my $run_timeout = 1;
		if ( $deadline - time > 1 ) {
			$run_timeout = $deadline - time;
		}
		my %step_task = ( %{$task}, job_details => { env => $env // {} }, run_timeout => $run_timeout );
		my $result    = eval { $tasks->spawn( \%step_task, $dir, $command, $out, \%step_opts ) };
		my $error     = $EVAL_ERROR;
		# Only the first command is the start of the task.
		delete( $step_opts{on_start} );
		# One that could not be run, such as a check not found, fails as one
		# exiting non-zero does, so its file is left out and the rest go on.
		if ($error) {
			$error =~ s/\n+\z//;
			write_output( $out, 'stderr', $error . "\n" );
			return { state => 'failed', exit => undef, not_run => 1 };
		}
		return $result;
	}; ## end $spawn = sub

	# A file or dir with its own confirm gives the task a confirm window, and
	# with one, every change is copied first so it can be rolled back.
	my $confirm_window = 0;
	foreach my $item ( @{ $plan->{dirs} }, @{ $plan->{files} } ) {
		next if !defined( $item->{confirm} );
		next if defined( $item->{error} );
		next if $item->{action} eq 'none';
		if ( $item->{confirm} > $confirm_window ) {
			$confirm_window = $item->{confirm};
		}
	}
	if ( $confirm_window > 0 && !$plan->{dry_run} ) {
		$tasks->confirm_store( $task, $confirm_window );
	}
	my $store = $tasks->{confirm};
	if ( $plan->{dry_run} ) {
		$store = undef;
	}

	# $stopped is the result of a command that timed out or was canceled,
	# after which nothing more is done, and whose state the task ends with.
	my ( $failed, $stopped, %results, %done );
	# Dirs first, parents before what is in them, so files have somewhere to go.
	foreach my $dir ( @{ $plan->{dirs} } ) {
		if ( defined( $dir->{error} ) ) {
			$failed //= { state => 'failed', exit => 1 };
			next;
		}
		next if $plan->{dry_run};
		next if $dir->{action} eq 'none';
		write_output( $out, 'stdout', '+ ' . $dir->{action} . ' ' . $dir->{path} . "/\n" );
		my $error;
		# Its mode and owner are noted first, so a rollback puts them back.
		if ( defined($store) && $dir->{action} eq 'attrs' ) {
			my $noted = eval { $store->dir_attrs( $dir->{path} ); 1 };
			if ( !$noted ) {
				$error = $EVAL_ERROR;
				$error =~ s/\n+\z//;
			}
		}
		$error //= make_dir($dir);
		$results{ $dir->{path} } = $error;
		if ( defined($error) ) {
			write_output( $out, 'stderr', $dir->{path} . '/: ' . $error . "\n" );
			$failed //= { state => 'failed', exit => 1 };
		} else {
			$tasks->note_change;
			if ( defined($store) && $dir->{action} eq 'mkdir' ) {
				$store->made_dir( $dir->{path} );
			}
		}
	} ## end foreach my $dir ( @{ $plan->{dirs} } )
	foreach my $file ( @{ $plan->{files} } ) {
		if ( defined( $file->{error} ) ) {
			$failed //= { state => 'failed', exit => 1 };
			next;
		}
		next if $file->{action} eq 'none';
		if ( defined($stopped) ) {
			$results{ $file->{path} } = 'not done, as the rest were stopped';
			next;
		}
		if ( $plan->{dry_run} ) {
			$done{ $file->{path} } = 1 if $file->{action} ne 'attrs';
			next;
		}
		write_output( $out, 'stdout', '+ ' . $file->{action} . ' ' . $file->{path} . "\n" );
		my $error;
		if ( $file->{action} eq 'write' ) {
			$error = write_temp($file);
			my $check = check_command($file);
			if ( !defined($error) && defined($check) ) {
				my $result = $spawn->( $check, check_env() );
				if ( $result->{not_run} ) {
					$error = 'its check could not be run';
				} elsif ( $result->{state} eq 'failed' ) {
					$error = 'its check failed, exit ' . ( $result->{exit} // 'unknown' );
				} elsif ( $result->{state} ne 'ok' ) {
					$error   = 'its check ' . ( $result->{state} eq 'canceled' ? 'was canceled' : 'did not finish' );
					$stopped = $result;
				}
				unlink( temp_path( $file->{path} ) ) if defined($error);
			} ## end if ( !defined($error) && defined($check) )
		} ## end if ( $file->{action} eq 'write' )
		if ( !defined($error) && defined($store) ) {
			my $copied = eval {
				$store->backup( $file->{path}, notify => $file->{notify} );
				1;
			};
			if ( !$copied ) {
				$error = $EVAL_ERROR;
				$error =~ s/\n+\z//;
				unlink( temp_path( $file->{path} ) );
			}
		} ## end if ( !defined($error) && defined($store) )
		if ( !defined($error) ) {
			$error = finish($file);
		}
		$results{ $file->{path} } = $error;
		if ( defined($error) ) {
			write_output( $out, 'stderr', $file->{path} . ': ' . $error . "\n" );
			$failed //= { state => 'failed', exit => 1 };
		} elsif ( $file->{action} ne 'attrs' ) {
			$done{ $file->{path} } = 1;
		}
		$tasks->note_change if !defined($error);
	} ## end foreach my $file ( @{ $plan->{files} } )

	my $notify;
	if ( defined($stopped) ) {
		write_output( $out, 'stderr', "no services restarted or reloaded, as the rest were stopped\n" );
	} else {
		$notify = notify_plans( $plan, \%done );
	}
NOTIFY: foreach my $item ( @{ $notify // [] } ) {
		if ( defined( $item->{error} ) ) {
			$failed //= { state => 'failed', exit => 1 };
			next;
		}
		# One not found, masked, or whose status could not be read is skipped
		# with fail set, and has no step, so fails the task here.
		if ( System::InvAndConf::Steps::plan_failed( $item->{plan} ) ) {
			$failed //= { state => 'failed', exit => 1 };
		}
		foreach my $step ( @{ $item->{plan}{steps} } ) {
			my $result = $spawn->( $step->{command}, $step->{env} );
			next if $result->{state} eq 'ok';
			$failed //= { state => $result->{state}, exit => $result->{exit} };
			if ( $result->{state} ne 'failed' ) {
				$stopped = $result;
				last NOTIFY;
			}
		}
	} ## end NOTIFY: foreach my $item ( @{ $notify // [] } )
	remove_tree($dir);

	write_output( $out, 'stdout', "\n" . report( $plan, \%results, $notify ) );

	# A timeout or cancel is what the task ends with, over any failure.
	my $result = $stopped // $failed // { state => 'ok', exit => 0 };

	return { %{$result}, start_time => $start_time, end_time => time };
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 plan

Works out what a files_deploy task does. Dies if the config is
not valid, before anything is changed.

- details :: The job details, with C<config> and C<dry_run>.

- file_paths :: Array ref of the globs files may be written under.

- file_checks :: If true, C<check> commands may be run.

Returns a hash ref of...

- dry_run, force :: 1 or 0, from the details and the config.

- missing :: 1 if there was no config.

- dirs :: A array ref, parents first, of hash refs of C<path>,
C<action>, C<mkdir>, C<attrs>, or C<none>, C<error>, why it can not be
done, if so, C<mode>, C<uid>, C<gid>, C<purge>, C<notify>, and C<confirm>.

- files :: A array ref of hash refs of C<path>, C<action>, C<write>,
C<attrs>, C<delete>, or C<none>, C<error>, why it can not be done, if
so, C<notify>, C<confirm>, and for one present, C<content>, the bytes,
C<old>, the bytes there now or undef, C<mode>, C<uid>, C<gid>, and
C<check>. Files purged
from a dir come last, with C<purged> set to 1.

    my $plan = plan( details => $details, file_paths => ['/etc/motd'] );

=cut

sub plan {
	my (%opts) = @_;

	my $details = {};
	if ( ref( $opts{details} ) eq 'HASH' ) {
		$details = $opts{details};
	}
	my %plan = ( dry_run => 0, force => 0, missing => 0, dirs => [], files => [] );
	if ( $details->{dry_run} ) {
		$plan{dry_run} = 1;
	}

	my $deploy = job_config( $details, \&check_deploy );
	if ( !defined($deploy) ) {
		$plan{missing} = 1;
		return \%plan;
	}
	if ( $deploy->{force} ) {
		$plan{force} = 1;
	}

	my $allowed = paths_regex( $opts{file_paths} // [] );
	# Dirs being made, by path, so files going in them are not refused
	# for their dir not being there yet. Parents come first, as sorted.
	my %made;
	foreach my $dir ( sort { $a->{path} cmp $b->{path} } @{ $deploy->{dirs} // [] } ) {
		my %item = (
			path    => $dir->{path},
			action  => 'none',
			error   => undef,
			purge   => 0,
			notify  => $dir->{notify} // {},
			confirm => $dir->{confirm},
		);
		if ( $dir->{purge} ) {
			$item{purge} = 1;
		}
		my $planned = eval {
			_plan_dir( \%item, $dir, $allowed, \%made );
			1;
		};
		if ( !$planned ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			$item{error}  = $error;
			$item{action} = 'none';
		}
		push( @{ $plan{dirs} }, \%item );
	} ## end foreach my $dir ( sort { $a->{path} cmp $b->{path...}})
	foreach my $file ( @{ $deploy->{files} } ) {
		my %item = (
			path    => $file->{path},
			action  => 'none',
			error   => undef,
			notify  => $file->{notify} // {},
			confirm => $file->{confirm},
		);
		my $planned = eval {
			_plan_file( \%item, $file, $allowed, $opts{file_checks}, \%made );
			1;
		};
		if ( !$planned ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			$item{error}  = $error;
			$item{action} = 'none';
		}
		push( @{ $plan{files} }, \%item );
	} ## end foreach my $file ( @{ $deploy->{files} } )
	# Purging comes last, deleting what is under a purged dir but not declared.
	my %declared;
	foreach my $file ( @{ $deploy->{files} } ) {
		$declared{ $file->{path} } = 1;
	}
	# A file under nested purged dirs is deleted once, notifying all of
	# them, a restart winning, with the longest confirm.
	my %purge_item_of;
	foreach my $dir ( @{ $plan{dirs} } ) {
		next if !$dir->{purge};
		next if defined( $dir->{error} );
		next if $dir->{action} eq 'mkdir';
		foreach my $item ( _purge_items( $dir, \%declared, $allowed ) ) {
			my $earlier = $purge_item_of{ $item->{path} };
			if ( !defined($earlier) ) {
				$purge_item_of{ $item->{path} } = $item;
				push( @{ $plan{files} }, $item );
				next;
			}
			foreach my $service ( keys( %{ $item->{notify} } ) ) {
				next if ( $earlier->{notify}{$service} // '' ) eq 'restart';
				$earlier->{notify}{$service} = $item->{notify}{$service};
			}
			if ( defined( $item->{confirm} ) && ( $earlier->{confirm} // 0 ) < $item->{confirm} ) {
				$earlier->{confirm} = $item->{confirm};
			}
		} ## end foreach my $item ( _purge_items( $dir, \%declared...))
	} ## end foreach my $dir ( @{ $plan{dirs} } )

	return \%plan;
} ## end sub plan

=head2 check_deploy

Checks a files_deploy task's config, see L</DESCRIPTION>, for
L<System::Tasks/job_config>. Returns a list of what is not valid,
empty if it is, such as a path that is not absolute or content not
matching its sha256.

    my @errors = check_deploy( { files => [ { path => '/etc/motd', state => 'absent' } ] } );
    # ()

=cut

sub check_deploy {
	my ($deploy) = @_;

	return ('files is not a array') if ref( $deploy->{files} ) ne 'ARRAY';

	my @errors;
	foreach my $file ( @{ $deploy->{files} } ) {
		if ( ref($file) ne 'HASH' || !valid_path( $file->{path} ) ) {
			push( @errors, 'a path is not valid' );
			next;
		}
		my $path  = $file->{path};
		my $state = $file->{state} // '';
		if ( $state ne 'present' && $state ne 'absent' ) {
			push( @errors, $path . ' state is not valid' );
			next;
		}
		push( @errors, _confirm_errors($file) );
		# Checked for absent too, as a delete notifies as a write does.
		push( @errors, _attr_errors($file) );
		next if $state eq 'absent';
		my $content = decode_base64( $file->{content} // '' );
		if ( sha256_hex($content) ne ( $file->{sha256} // '' ) ) {
			push( @errors, $path . ' content does not match its sha256' );
		}
		if ( defined( $file->{check} ) ) {
			my $check_is_ref     = ref( $file->{check} );
			my $check_lacks_path = !$check_is_ref && $file->{check} !~ /%s/;
			my $check_has_breaks = !$check_is_ref && $file->{check} =~ /[\n\r\0]/;
			if ( $check_is_ref || $check_lacks_path || $check_has_breaks ) {
				push( @errors, $path . ' check is not valid' );
			}
		}
	} ## end foreach my $file ( @{ $deploy->{files} } )
	my $dirs = $deploy->{dirs} // [];
	if ( ref($dirs) ne 'ARRAY' ) {
		push( @errors, 'dirs is not a array' );
		$dirs = [];
	}
	foreach my $dir ( @{$dirs} ) {
		if ( ref($dir) ne 'HASH' || !valid_path( $dir->{path} ) ) {
			push( @errors, 'a dir path is not valid' );
			next;
		}
		push( @errors, _attr_errors($dir) );
		push( @errors, _confirm_errors($dir) );
	}
	push( @errors, System::InvAndConf::Util::flag_errors( $deploy, 'force' ) );
	return @errors;
} ## end sub check_deploy

=head2 valid_path

Returns 1 if a path may be managed, absolute, without C<.> or C<..>
parts, doubled or trailing slashes, newlines, carriage returns, or
NULs, and not over 4096 characters, otherwise 0.

    valid_path('/etc/motd');    # 1

=cut

sub valid_path {
	my ($path) = @_;

	return 0 if !defined($path);
	return 0 if ref($path);
	return 0 if length($path) > 4096;
	return 0 if $path !~ m{\A/[^/]};
	return 0 if $path =~ m{//|/\z|[\n\r\0]};
	foreach my $part ( split( m{/}, substr( $path, 1 ) ) ) {
		return 0 if $part eq '.';
		return 0 if $part eq '..';
	}

	return 1;
} ## end sub valid_path

=head2 paths_regex

Turns the C<file_paths> globs into one regexp matching any of them, or
undef if there are none. C<*> matches within a part, C<?> one character
within a part, and C<**> any number of parts.

    paths_regex( ['/usr/local/etc/nginx/**'] );    # matches /usr/local/etc/nginx/sites/a.conf

=cut

sub paths_regex {
	my ($globs) = @_;

	my @regexes;
	foreach my $glob ( @{ $globs // [] } ) {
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
	} ## end foreach my $glob ( @{ $globs // [] } )
	return undef if !defined( $regexes[0] );

	my $joined = join( '|', @regexes );

	return qr/\A(?:$joined)\z/;
} ## end sub paths_regex

=head2 check_file_paths

Checks a C<file_paths> setting, a array ref of absolute globs without
C<.> or C<..> parts. Undef is fine, meaning none. Dies saying what is
wrong.

    check_file_paths( ['/etc/motd'] );

=cut

sub check_file_paths {
	my ($globs) = @_;

	return 1                                                  if !defined($globs);
	die("\"file_paths\" must be a array of absolute globs\n") if ref($globs) ne 'ARRAY';
	foreach my $glob ( @{$globs} ) {
		my $glob_error = 'file_paths glob "' . ( $glob // '' ) . "\" is not absolute, or has a . or .. part\n";
		if ( !defined($glob) || ref($glob) ) {
			die($glob_error);
		}
		# Stand a x in for each run of stars, so the glob can be checked as a path.
		my $glob_as_path = $glob;
		$glob_as_path =~ s/\*+/x/g;
		if ( !valid_path($glob_as_path) ) {
			die($glob_error);
		}
	} ## end foreach my $glob ( @{$globs} )

	return 1;
} ## end sub check_file_paths

=head2 safe_path

Checks nothing on the way to a path is a symlink, every dir on the way
is there or about to be made, and that it is a plain file if there.
Returns undef if so, else why not.

- path :: The path.

- made :: Hash ref of the dirs about to be made, by path. Optional.

    safe_path('/etc/motd');    # undef

=cut

sub safe_path {
	my ( $path, $made ) = @_;

	my $unsafe = _safe_parents( $path, $made );
	return $unsafe if defined($unsafe);
	my $full = $ROOT . $path;
	return 'it is a symlink' if -l $full;
	if ( -e $full && !-f $full ) {
		return 'it is not a plain file';
	}

	return undef;
} ## end sub safe_path

=head2 make_dir

Makes a planned dir, or sets its mode and owner. Returns undef if done,
else why not, a dir it just made being removed if its owner or mode
could not be set.

    my $error = make_dir($dir);

=cut

sub make_dir {
	my ($dir) = @_;

	my $full = $ROOT . $dir->{path};
	if ( $dir->{action} eq 'mkdir' ) {
		my $dir_made = mkdir( $full, oct('0700') );
		if ( !$dir_made ) {
			return 'could not make ' . $full . ': ' . $OS_ERROR;
		}
	}
	# The mode is only set if the owner could be.
	my $owner_set = chown( $dir->{uid}, $dir->{gid}, $full );
	my $mode_set  = 0;
	if ($owner_set) {
		$mode_set = chmod( $dir->{mode}, $full );
	}
	if ( $owner_set && $mode_set ) {
		return undef;
	}
	my $error = 'could not set the owner or mode of ' . $full . ': ' . $OS_ERROR;
	# One just made is empty, so is removed rather than left at 0700.
	rmdir($full) if $dir->{action} eq 'mkdir';

	return $error;
} ## end sub make_dir

=head2 describe_dir

Says what a planned dir would have done to it, for dry runs.

    print describe_dir($dir);    # "would make dir /usr/local/etc/nginx/conf.d/, mode 0755, owner 0:0\n"

=cut

sub describe_dir {
	my ($dir) = @_;

	my $path = $dir->{path} . '/';
	return $path . ': ' . $dir->{error} . "\n" if defined( $dir->{error} );
	return ''                                  if $dir->{action} eq 'none';
	my $attrs = 'mode ' . sprintf( '%04o', $dir->{mode} ) . ', owner ' . $dir->{uid} . ':' . $dir->{gid};
	return 'would make dir ' . $path . ', ' . $attrs . "\n" if $dir->{action} eq 'mkdir';

	return 'would set dir ' . $path . ' to ' . $attrs . "\n";
} ## end sub describe_dir

=head2 describe

Says what a planned file would have done to it, for dry runs: the lines
removed and added for text, the old and new sha256 for anything else,
and mode and owner changes.

    print describe($file);

=cut

sub describe {
	my ($file) = @_;

	my $path = $file->{path};
	return $path . ': ' . $file->{error} . "\n"            if defined( $file->{error} );
	return 'would delete ' . $path . _purged($file) . "\n" if $file->{action} eq 'delete';
	return ''                                              if $file->{action} eq 'none';
	if ( $file->{action} eq 'attrs' ) {
		return
			  'would set '
			. $path
			. ' to mode '
			. sprintf( '%04o', $file->{mode} )
			. ', owner '
			. $file->{uid} . ':'
			. $file->{gid} . "\n";
	} ## end if ( $file->{action} eq 'attrs' )

	my $old_text = _text( $file->{old} );
	my $new_text = _text( $file->{content} );
	my $text
		= 'would write '
		. $path
		. ', mode '
		. sprintf( '%04o', $file->{mode} )
		. ', owner '
		. $file->{uid} . ':'
		. $file->{gid} . "\n";
	my $new_is_binary = !defined($new_text);
	my $old_is_binary = defined( $file->{old} ) && !defined($old_text);
	if ( $new_is_binary || $old_is_binary ) {
		my $old_hash = 'none';
		if ( defined( $file->{old} ) ) {
			$old_hash = sha256_hex( $file->{old} );
		}
		return $text . '  binary, sha256 ' . $old_hash . ' -> ' . sha256_hex( $file->{content} ) . "\n";
	}
	if ( !defined($old_text) ) {
		foreach my $new_line ( split( /\n/, $new_text ) ) {
			$text .= '+' . $new_line . "\n";
		}
		return $text;
	}
	return $text . System::InvAndConf::Steps::line_diff( $old_text, $new_text );
} ## end sub describe

=head2 temp_path

Returns the path a file is written to before being checked and renamed
into place, in its own dir.

    temp_path('/etc/motd');    # '/etc/.system-tasks-1234-motd'

=cut

sub temp_path {
	my ($path) = @_;

	return $ROOT . dirname($path) . '/.system-tasks-' . $PID . '-' . basename($path);
}

=head2 write_temp

Writes a planned file to its temp path, with its mode and owner. Returns
undef if done, else why not, the temp file being removed.

    my $error = write_temp($file);

=cut

sub write_temp {
	my ($file) = @_;

	my $temp = temp_path( $file->{path} );
	# One left by a earlier run of this PID.
	unlink($temp);

	return write_new_file( $temp, $file->{content}, $file->{uid}, $file->{gid}, $file->{mode} );
}

=head2 write_new_file

Writes a file that must not be there yet, such as a temp file, with its
owner, then its mode, never through a symlink put in its place, as it is
made with C<O_EXCL> and its owner and mode set on the handle. Returns
undef if done, else why not, what was written being removed.

- path :: The full path.

- content :: The bytes.

- uid, gid, mode :: Its owner and mode.

    my $error = write_new_file( '/etc/.system-tasks-1234-motd', "hi\n", 0, 0, oct('0644') );

=cut

sub write_new_file {
	my ( $path, $content, $uid, $gid, $mode ) = @_;

	my $handle;
	if ( !sysopen( $handle, $path, O_WRONLY | O_CREAT | O_EXCL, oct('0600') ) ) {
		return 'could not write ' . $path . ': ' . $OS_ERROR;
	}
	binmode($handle);
	my $error;
	if ( !print {$handle} $content ) {
		$error = 'could not write ' . $path . ': ' . $OS_ERROR;
	} elsif ( !chown( $uid, $gid, $handle ) || !chmod( $mode, $handle ) ) {
		# the owner first, as setting it may clear setuid and setgid bits
		$error = 'could not set the owner or mode of ' . $path . ': ' . $OS_ERROR;
	}
	if ( !close($handle) ) {
		$error //= 'could not write ' . $path . ': ' . $OS_ERROR;
	}
	if ( defined($error) ) {
		unlink($path);
		return $error;
	}

	return undef;
} ## end sub write_new_file

=head2 finish

Puts a planned file in place: renames its temp file over it for a
write, sets its mode and owner for attrs, or deletes it. Returns undef
if done, else why not.

    my $error = finish($file);

=cut

sub finish {
	my ($file) = @_;

	my $full = $ROOT . $file->{path};
	if ( $file->{action} eq 'write' ) {
		my $temp = temp_path( $file->{path} );
		if ( !rename( $temp, $full ) ) {
			my $error = 'could not rename ' . $temp . ' to ' . $full . ': ' . $OS_ERROR;
			unlink($temp);
			return $error;
		}
		return undef;
	}
	if ( $file->{action} eq 'attrs' ) {
		# Set on a handle opened without following a symlink, so one put in
		# its place since it was planned is not followed. Non-blocking, so a
		# FIFO put there can not hang it.
		my $handle;
		if ( !sysopen( $handle, $full, O_RDONLY | O_NOFOLLOW | O_NONBLOCK ) ) {
			return 'could not open ' . $full . ' to set its owner and mode: ' . $OS_ERROR;
		}
		my $error;
		if ( !-f $handle ) {
			$error = $full . ' is no longer a plain file';
		} elsif ( !chown( $file->{uid}, $file->{gid}, $handle ) || !chmod( $file->{mode}, $handle ) ) {
			# the owner first, as setting it may clear setuid and setgid bits
			$error = 'could not set the owner or mode of ' . $full . ': ' . $OS_ERROR;
		}
		close($handle);
		return $error;
	} ## end if ( $file->{action} eq 'attrs' )
	if ( $file->{action} eq 'delete' ) {
		my $deleted = unlink($full);
		return undef if $deleted;
		# Already gone counts as deleted.
		return undef if !-e $full;
		return 'could not delete ' . $full . ': ' . $OS_ERROR;
	}

	return undef;
} ## end sub finish

=head2 check_command

Returns the array ref of a file's C<check>, split on whitespace, with
C<%s> made its temp path, or undef if it has none.

    check_command( { path => '/usr/local/etc/nginx/nginx.conf', check => 'nginx -t -c %s' } );
    # [ 'nginx', '-t', '-c', '/usr/local/etc/nginx/.system-tasks-1234-nginx.conf' ]

=cut

sub check_command {
	my ($file) = @_;

	return undef if !defined( $file->{check} );
	my $temp = temp_path( $file->{path} );

	my @command;
	foreach my $check_part ( split( ' ', $file->{check} ) ) {
		$check_part =~ s/%s/$temp/g;
		push( @command, $check_part );
	}

	return \@command;
} ## end sub check_command

=head2 check_env

Returns the env check commands are run with, C<LC_ALL=C> and the PATH
every command gets, which has the sbin dirs, see
L<System::InvAndConf::Steps/command_env>.

    my $env = check_env();    # { LC_ALL => 'C', PATH => '/usr/local/sbin:...' }

=cut

sub check_env {
	return System::InvAndConf::Steps::command_env();
}

=head2 notify_plans

Works out the restarts and reloads after a run, from the files that were
written or deleted. Returns a array ref of hash refs of C<service> and
C<plan>, from L<System::InvAndConf::Services/plan>, or C<error>, why it can not be
done.

- plan :: The plan from L</plan>.

- done :: Hash ref of the paths written or deleted.

    my $notify = notify_plans( $plan, { '/usr/local/etc/nginx/nginx.conf' => 1 } );

=cut

sub notify_plans {
	my ( $plan, $done ) = @_;

	my %actions;
	foreach my $file ( @{ $plan->{files} } ) {
		next if !$done->{ $file->{path} };
		foreach my $service ( keys( %{ $file->{notify} } ) ) {
			next if ( $actions{$service} // '' ) eq 'restart';
			$actions{$service} = $file->{notify}{$service};
		}
	}

	my %protect;
	foreach my $refused (@REFUSE) {
		$protect{$refused} = 'refuse';
	}

	my @notify;
	foreach my $service ( sort( keys(%actions) ) ) {
		my %item = ( service => $service, plan => undef, error => undef );
		$item{plan} = eval {
			System::InvAndConf::Services->plan(
				action   => $actions{$service},
				services => [$service],
				dry_run  => $plan->{dry_run},
				force    => $plan->{force},
				protect  => {%protect},
			);
		};
		if ( !defined( $item{plan} ) ) {
			my $error = $EVAL_ERROR;
			$error =~ s/\n+\z//;
			$item{error} = $error;
		}
		push( @notify, \%item );
	} ## end foreach my $service ( sort( keys(%actions) ) )

	return \@notify;
} ## end sub notify_plans

=head2 report

Says how a files_deploy task went, a line per file changed or that
failed, then the restarts and reloads. For a dry run, what would have
been done, with diffs.

- plan :: The plan from L</plan>.

- results :: Hash ref of paths to why they failed, undef if done. Not
needed for a dry run.

- notify :: The array ref from L</notify_plans>, may be undef.

    print report( $plan, { '/etc/motd' => undef }, $notify );

=cut

sub report {
	my ( $plan, $results, $notify ) = @_;

	return "no files given, nothing to do\n" if $plan->{missing};
	if ( !defined($results) ) {
		$results = {};
	}

	my %done_words = ( write => 'wrote',    attrs => 'set the mode and owner of', delete => 'deleted' );
	my %dir_words  = ( mkdir => 'made dir', attrs => 'set the mode and owner of dir' );
	my $text       = '';
	if ( $plan->{dry_run} ) {
		$text .= 'dry run, nothing was changed' . "\n";
	}
	foreach my $dir ( @{ $plan->{dirs} // [] } ) {
		if ( $plan->{dry_run} || defined( $dir->{error} ) ) {
			$text .= describe_dir($dir);
			next;
		}
		next if $dir->{action} eq 'none';
		my $error = $results->{ $dir->{path} };
		if ( defined($error) ) {
			$text .= $dir->{path} . '/: ' . $error . "\n";
		} else {
			$text .= $dir_words{ $dir->{action} } . ' ' . $dir->{path} . "/\n";
		}
	} ## end foreach my $dir ( @{ $plan->{dirs} // [] } )
	foreach my $file ( @{ $plan->{files} } ) {
		if ( $plan->{dry_run} || defined( $file->{error} ) ) {
			$text .= describe($file);
			next;
		}
		next if $file->{action} eq 'none';
		my $error = $results->{ $file->{path} };
		if ( defined($error) ) {
			$text .= $file->{path} . ': ' . $error . "\n";
		} else {
			$text .= $done_words{ $file->{action} } . ' ' . $file->{path} . _purged($file) . "\n";
		}
	} ## end foreach my $file ( @{ $plan->{files} } )
	foreach my $item ( @{ $notify // [] } ) {
		if ( defined( $item->{error} ) ) {
			$text .= $item->{service} . ': ' . $item->{error} . "\n";
			next;
		}
		$text .= System::InvAndConf::Services->changes( $item->{plan} );
	}
	if ( $text eq '' ) {
		$text = "nothing changed\n";
	}

	return $text;
} ## end sub report

# _plan_file
#
# Works out what to do with one file, filling in its plan item.
#
# Args...
#   - item :: The plan item, changed in place.
#   - file :: Its entry from the config.
#   - allowed :: The regexp from paths_regex, or undef for none.
#   - file_checks :: If true, check commands may be run.
#   - made :: Hash ref of the dirs about to be made, by path, to their
#     plan items. May be undef.
#
# Returns nothing. Dies saying why it can not be done, such as a path
# not allowed or a owner not known here.
#
# Example...
#   _plan_file( \%item, { path => '/etc/motd', state => 'present', content => $base64, sha256 => $hash }, $allowed, 0, {} );
sub _plan_file {
	my ( $item, $file, $allowed, $file_checks, $made ) = @_;

	my $path = $file->{path};
	if ( !defined($allowed) || $path !~ $allowed ) {
		die("not in file_paths\n");
	}
	my $unsafe = safe_path( $path, $made );
	die( $unsafe . "\n" ) if defined($unsafe);
	if ( defined( $file->{check} ) && !$file_checks ) {
		die("its check is not allowed by file_checks\n");
	}

	my $full   = $ROOT . $path;
	my @stat   = lstat($full);
	my $exists = defined( $stat[0] );
	# lstat fields 2, 4, and 5 are the mode, uid, and gid.
	my $current_mode;
	my $current_uid;
	my $current_gid;
	if ($exists) {
		$current_mode = $stat[2] & oct('07777');
		$current_uid  = $stat[4];
		$current_gid  = $stat[5];
	}
	if ( $file->{state} eq 'absent' ) {
		if ($exists) {
			$item->{action} = 'delete';
		}
		return;
	}

	$item->{content} = decode_base64( $file->{content} );
	$item->{check}   = $file->{check};
	if ($exists) {
		$item->{old} = read_file( $full, binmode => ':raw', err_mode => 'quiet' );
		die("it could not be read\n") if !defined( $item->{old} );
		$item->{mode} = $current_mode;
		$item->{uid}  = $current_uid;
		$item->{gid}  = $current_gid;
	} else {
		$item->{mode} = oct('0644');
		$item->{uid}  = 0;
		$item->{gid}  = _parent_gid( $path, $made );
	}
	if ( defined( $file->{mode} ) ) {
		$item->{mode} = oct( $file->{mode} );
	}
	if ( defined( $file->{owner} ) ) {
		$item->{uid} = _id( $file->{owner}, 'owner' );
	}
	if ( defined( $file->{group} ) ) {
		$item->{gid} = _id( $file->{group}, 'group' );
	}

	if ( !$exists || $item->{old} ne $item->{content} ) {
		$item->{action} = 'write';
	} else {
		my $mode_differs  = $item->{mode} != $current_mode;
		my $owner_differs = $item->{uid} != $current_uid;
		my $group_differs = $item->{gid} != $current_gid;
		if ( $mode_differs || $owner_differs || $group_differs ) {
			$item->{action} = 'attrs';
		}
	}

	return;
} ## end sub _plan_file

# _plan_dir
#
# Works out what to do with one dir, filling in its plan item, and adding
# it to those being made if it is not there.
#
# Args...
#   - item :: The plan item, changed in place.
#   - dir :: Its entry from the dirs of the config.
#   - allowed :: The regexp from paths_regex, or undef for none.
#   - made :: Hash ref of the dirs about to be made, by path, to their
#     plan items, added to.
#
# Returns nothing. Dies saying why it can not be done, such as a path not
# allowed, a symlink, or a owner not known here.
#
# Example...
#   _plan_dir( \%item, { path => '/usr/local/etc/nginx/conf.d', mode => '0755' }, $allowed, \%made );
#   # $item{action} is 'mkdir' if it is not there
sub _plan_dir {
	my ( $item, $dir, $allowed, $made ) = @_;

	my $path = $dir->{path};
	if ( !defined($allowed) || $path !~ $allowed ) {
		die("not in file_paths\n");
	}
	my $unsafe = _safe_parents( $path, $made );
	die( $unsafe . "\n" ) if defined($unsafe);

	my $full   = $ROOT . $path;
	my @stat   = lstat($full);
	my $exists = defined( $stat[0] );
	# lstat fields 2, 4, and 5 are the mode, uid, and gid.
	my $current_mode;
	my $current_uid;
	my $current_gid;
	if ($exists) {
		$current_mode = $stat[2] & oct('07777');
		$current_uid  = $stat[4];
		$current_gid  = $stat[5];
	}
	if ($exists) {
		die("it is a symlink\n") if -l $full;
		die("it is not a dir\n") if !-d $full;
	}
	if ($exists) {
		$item->{mode} = $current_mode;
		$item->{uid}  = $current_uid;
		$item->{gid}  = $current_gid;
	} else {
		$item->{mode} = oct('0755');
		$item->{uid}  = 0;
		$item->{gid}  = _parent_gid( $path, $made );
	}
	if ( defined( $dir->{mode} ) ) {
		$item->{mode} = oct( $dir->{mode} );
	}
	if ( defined( $dir->{owner} ) ) {
		$item->{uid} = _id( $dir->{owner}, 'owner' );
	}
	if ( defined( $dir->{group} ) ) {
		$item->{gid} = _id( $dir->{group}, 'group' );
	}

	if ( !$exists ) {
		$item->{action} = 'mkdir';
		$made->{$path} = $item;
	} else {
		my $mode_differs  = $item->{mode} != $current_mode;
		my $owner_differs = $item->{uid} != $current_uid;
		my $group_differs = $item->{gid} != $current_gid;
		if ( $mode_differs || $owner_differs || $group_differs ) {
			$item->{action} = 'attrs';
		}
	}

	return;
} ## end sub _plan_dir

# _safe_parents
#
# Checks the dirs on the way to a path, none being a symlink, and each
# being there or about to be made.
#
# Args...
#   - path :: The path.
#   - made :: Hash ref of the dirs about to be made, by path. May be undef.
#
# Returns undef if fine, else why not.
#
# Example...
#   _safe_parents( '/etc/nginx/conf.d/a.conf', {} );    # undef
sub _safe_parents {
	my ( $path, $made ) = @_;

	my $current_dir = $ROOT;
	my @parts       = split( m{/}, substr( $path, 1 ) );
	pop(@parts);
	foreach my $part (@parts) {
		$current_dir .= '/' . $part;
		my $relative = substr( $current_dir, length($ROOT) );
		return 'the dir ' . $relative . ' is a symlink' if -l $current_dir;
		if ( $made && $made->{$relative} ) {
			next;
		}
		return 'the dir ' . $relative . ' is not there' if !-d $current_dir;
	}

	return undef;
} ## end sub _safe_parents

# _parent_gid
#
# Gives the group a new file or dir gets by default, that of the dir it
# goes in, which may be about to be made.
#
# Args...
#   - path :: The path of the new file or dir.
#   - made :: Hash ref of the dirs about to be made, by path, to their
#     plan items. May be undef.
#
# Returns the group ID.
#
# Example...
#   _parent_gid( '/etc/motd', {} );    # 0
sub _parent_gid {
	my ( $path, $made ) = @_;

	my $parent = dirname($path);
	if ( $made && $made->{$parent} ) {
		return $made->{$parent}{gid};
	}

	my @parent_stat = stat( $ROOT . $parent );
	# stat field 5 is the gid.
	my $parent_gid = $parent_stat[5];

	return $parent_gid;
} ## end sub _parent_gid

# _purge_items
#
# Finds the plain files under a purged dir that were not declared, to be
# deleted. Symlinks are neither followed nor deleted, and temp files of
# a run are left alone.
#
# Args...
#   - dir :: The dir's plan item.
#   - declared :: Hash ref of every path in the files of the config.
#   - allowed :: The regexp from paths_regex, or undef for none.
#
# Returns a list of plan items sorted by path, of C<path>, C<action>,
# delete, or none with C<error> if it may not be deleted, C<purged>, 1,
# and C<notify>, a copy of the dir's, and C<confirm>, the dir's.
#
# Example...
#   my @items = _purge_items( $dir, { '/usr/local/etc/nginx/conf.d/a.conf' => 1 }, $allowed );
#   # ( { path => '/usr/local/etc/nginx/conf.d/old.conf', action => 'delete', purged => 1, ... } )
sub _purge_items {
	my ( $dir, $declared, $allowed ) = @_;

	my @items;
	File::Find::find(
		{
			no_chdir => 1,
			wanted   => sub {
				my $full = $File::Find::name;
				return if -l $full;
				return if !-f $full;
				my $path = substr( $full, length($ROOT) );
				return if $declared->{$path};
				# A temp file of a run.
				return if basename($path) =~ /\A\.system-tasks-/;
				my %item = (
					path    => $path,
					action  => 'delete',
					error   => undef,
					purged  => 1,
					notify  => { %{ $dir->{notify} } },
					confirm => $dir->{confirm},
				);
				if ( !defined($allowed) || $path !~ $allowed ) {
					$item{error} = "not in file_paths, so can not be purged";
				} else {
					$item{error} = safe_path($path);
				}
				if ( defined( $item{error} ) ) {
					$item{action} = 'none';
				}
				push( @items, \%item );
			},
		},
		$ROOT . $dir->{path}
	);

	return sort { $a->{path} cmp $b->{path} } @items;
} ## end sub _purge_items

# _purged
#
# Gives the note added to a file purged for not being declared.
#
# Args...
#   - file :: The file's plan item.
#
# Returns ', not declared' if it was purged, else ''.
#
# Example...
#   _purged( { purged => 1 } );    # ', not declared'
sub _purged {
	my ($file) = @_;

	return ', not declared' if $file->{purged};

	return '';
}

# _attr_errors
#
# Checks the owner, group, mode, and notify of a file or dir from
# the config, for check_deploy.
#
# Args...
#   - item :: The file or dir hash ref, with its path.
#
# Returns a list of what is not valid, empty if all is fine.
#
# Example...
#   _attr_errors( { path => '/etc/motd', mode => '0999' } );    # ( '/etc/motd mode is not valid' )
sub _attr_errors {
	my ($item) = @_;

	my $path = $item->{path};
	my @errors;
	foreach my $key (qw(owner group)) {
		next if !defined( $item->{$key} );
		my $id_is_ref = ref( $item->{$key} );
		my $id_is_bad = !$id_is_ref && $item->{$key} !~ /\A(?:[0-9]+|[A-Za-z_][A-Za-z0-9_.\-]*)\z/;
		if ( $id_is_ref || $id_is_bad ) {
			push( @errors, $path . ' ' . $key . ' is not valid' );
		}
	}
	if ( defined( $item->{mode} ) ) {
		my $mode_is_ref = ref( $item->{mode} );
		my $mode_is_bad = !$mode_is_ref && $item->{mode} !~ /\A[0-7]?[0-7]{3}\z/;
		if ( $mode_is_ref || $mode_is_bad ) {
			push( @errors, $path . ' mode is not valid' );
		}
	}
	if ( defined( $item->{notify} ) ) {
		if ( ref( $item->{notify} ) ne 'HASH' ) {
			push( @errors, $path . ' notify is not a hash' );
		} else {
			foreach my $service ( sort( keys( %{ $item->{notify} } ) ) ) {
				my $notify_action   = $item->{notify}{$service} // '';
				my $name_is_valid   = System::InvAndConf::Services::valid_service_name($service);
				my $action_is_valid = $notify_action =~ /\A(?:restart|reload)\z/;
				if ( !$name_is_valid || !$action_is_valid ) {
					push( @errors, $path . ' notify of ' . $service . ' is not valid' );
				}
			}
		} ## end else [ if ( ref( $item->{notify} ) ne 'HASH' ) ]
	} ## end if ( defined( $item->{notify} ) )

	return @errors;
} ## end sub _attr_errors

# _confirm_errors
#
# Checks the confirm of a file or dir from the config, for
# check_deploy.
#
# Args...
#   - item :: The file or dir hash ref, with its path.
#
# Returns a list of what is not valid, empty if all is fine.
#
# Example...
#   _confirm_errors( { path => '/etc/pf.conf', confirm => 0 } );    # ( '/etc/pf.conf confirm is not valid' )
sub _confirm_errors {
	my ($item) = @_;

	return () if !defined( $item->{confirm} );
	my $confirm = $item->{confirm};
	if ( ref($confirm) || $confirm !~ /\A[0-9]{1,4}\z/ || $confirm < 1 || $confirm > 3600 ) {
		return ( $item->{path} . ' confirm is not valid' );
	}

	return ();
} ## end sub _confirm_errors

# _id
#
# Turns a owner or group, a name or a number, into its ID here.
#
# Args...
#   - name :: The name or number.
#   - kind :: 'owner' or 'group'.
#
# Returns the ID. Dies if the name is not known here.
#
# Example...
#   _id( 'wheel', 'group' );    # 0
sub _id {
	my ( $name, $kind ) = @_;

	return $name + 0 if $name =~ /\A[0-9]+\z/;
	my $id;
	if ( $kind eq 'owner' ) {
		$id = getpwnam($name);
	} else {
		$id = getgrnam($name);
	}
	die( 'the ' . $kind . ' ' . $name . " is not known here\n" ) if !defined($id);

	return $id;
} ## end sub _id

# _text
#
# Gives bytes as text, if they are UTF-8 without NULs.
#
# Args...
#   - bytes :: The bytes, may be undef.
#
# Returns the text, or undef if they are not text or undef.
#
# Example...
#   _text("a\n");    # "a\n"
sub _text {
	my ($bytes) = @_;

	return undef if !defined($bytes);
	return undef if $bytes =~ /\0/;

	return eval { decode( 'UTF-8', $bytes, Encode::FB_CROAK | Encode::LEAVE_SRC ) };
}

1;

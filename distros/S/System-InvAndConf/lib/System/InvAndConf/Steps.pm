package System::InvAndConf::Steps;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Algorithm::Diff          qw();
use English                  qw(-no_match_vars);
use File::Basename           qw(dirname);
use File::Path               qw(make_path);
use File::Slurp              qw(read_file);
use File::Temp               qw(tempfile);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Steps - doing the steps of a plan, shared by the Config modules

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The PATH commands are run with, the sbin dirs included as daemons often
# lack them, and /usr/local first so tools from ports or a newer local
# build win over the base system's. The only PATH for commands, other
# modules' $PATH being this one by another name.
our $PATH = '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin';

# Tokens to the secrets they stand for. A plan names a secret by its
# token, so the secret is never in the plan itself. Kept only in this
# process.
my %SECRETS;
my $SECRET_COUNT = 0;

=head1 SYNOPSIS

    use System::InvAndConf::Steps;

    my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'time', %opts );
    System::InvAndConf::Steps::skip( $plan, 'timezone', 'Mars/Olympus', 'not in the zone database', 1 );
    System::InvAndConf::Steps::add_steps( $plan, @steps );

    my $result = System::InvAndConf::Steps::apply( $plan, timeout => 300 );

=head1 DESCRIPTION

Runs the steps of a plan, for every Config module here and those of
other distros, so each need not do its own. Commands are run by
L</run_step> and files changed by L</apply_file_step>, which L</apply>
does both of in turn.

A plan is a hash ref whose C<steps> are an array ref of steps, each one
of...

- a command :: Has C<command>, an array ref run without a shell, C<env>,
see L</command_env>, and maybe C<stdin> and C<run_as>, see
L</run_step>.

- a file :: Has a C<name> of C<write>, C<edit>, C<delete>, C<mkdir>, or
C<symlink>, C<path>, and what L</apply_file_step> needs for that name,
of C<content>, C<original>, C<mode>, C<target>, and C<no_perms>, plus
C<root> and C<relative> for a file in a jail.

Each also has...

- name :: What it does, such as C<restart>, or for a file what is done
to it.

- kind :: What sort of thing it is for, such as C<timezone>, or C<dir>
for a mkdir.

- item :: What it is for, such as the zone's name.

- summary :: A line saying what it does.

- group, needs :: Optional, see L</apply>. A mount, for example, needs
the group of the fstab it mounts from.


A plan is made by L</start_plan>, its steps put in by L</add_steps>, and
what was left out noted by L</skip>, so every unit's plan has the same
keys...

- dry_run :: 1 if nothing is to be done, else 0.

- steps :: Array ref of the steps to do, empty for a dry run.

- not_run :: Array ref of the steps a dry run would have done.

- skipped :: Array ref of hash refs of C<kind>, C<name>, C<why>, and
C<fail>, true if it fails the plan, for what was left out.

A unit may add keys of its own, such as Boot's C<reboot_needed>.

=head1 FUNCTIONS

=head2 start_plan

Starts the plan of a unit. Checks the config by the unit's
C<check_config>, dying with its errors, gets the facts from its C<facts>
unless given, and dies if not root, unless a dry run. Returns the new
plan and the facts.

- class :: The unit, such as C<System::InvAndConf::Time::Config>.

- what :: What it changes, for the not root error, such as C<time>.

- opts :: The opts given to the unit's C<plan>, of which C<config>,
C<facts>, and C<dry_run> are used here, and all handed to C<facts>.

    my ( $plan, $facts ) = start_plan( $class, 'time', %opts );
    # $plan :: { dry_run => 0, steps => [], not_run => [], skipped => [] }

=cut

sub start_plan {
	my ( $class, $what, %opts ) = @_;

	my @errors = $class->check_config( $opts{config} );
	die( 'the config is not valid, ' . join( ', ', @errors ) . "\n" ) if defined( $errors[0] );
	my $facts   = $opts{facts} // $class->facts(%opts);
	my $dry_run = $opts{dry_run} ? 1 : 0;
	die( $what . " changes need to run as root\n" ) if !$facts->{root} && !$dry_run;

	return ( { dry_run => $dry_run, steps => [], not_run => [], skipped => [] }, $facts );
} ## end sub start_plan

=head2 add_steps

Puts steps in a plan, in C<not_run> for a dry run, else C<steps>. Each
command step without an C<env> gets L</command_env>'s. Dies if a step is
not well formed, see L</step_errors>.

- plan :: The plan, from L</start_plan>.

- steps :: The steps, in the order they are to be done.

    add_steps( $plan, @{ $steps{config} }, @{ $steps{restart} } );

=cut

sub add_steps {
	my ( $plan, @steps ) = @_;

	foreach my $step (@steps) {
		my @errors = step_errors($step);
		die( 'step ' . ( $step->{summary} // '?' ) . ' is not well formed, ' . join( ', ', @errors ) . "\n" )
			if defined( $errors[0] );
		$step->{env} //= command_env() if defined( $step->{command} );
		push( @{ $plan->{ $plan->{dry_run} ? 'not_run' : 'steps' } }, $step );
	}

	return;
} ## end sub add_steps

=head2 step_errors

Returns what is wrong with a step, as a list of strings, empty if
nothing. A step needs a C<name> and C<summary>, and either a C<command>,
an array ref of at least the program, or, for a file step, a C<path> and
a C<name> of C<write>, C<edit>, C<delete>, C<mkdir>, or C<symlink>. A
C<needs> is a group or an array ref of them.

    step_errors( { name => 'restart', summary => 'restart chronyd', command => [ 'service', 'chronyd', 'restart' ] } );    # ()
    step_errors( { name => 'restart', command => [] } );    # ('no summary', 'an empty command')

=cut

sub step_errors {
	my ($step) = @_;

	return ('not a hash ref') if ref($step) ne 'HASH';
	my @errors;
	my $name = ( defined( $step->{name} ) && !ref( $step->{name} ) ) ? $step->{name} : '';
	push( @errors, 'no name' )    if $name eq '';
	push( @errors, 'no summary' ) if !defined( $step->{summary} );
	if ( defined( $step->{command} ) ) {
		push( @errors, 'an empty command' )
			if ref( $step->{command} ) ne 'ARRAY' || !defined( $step->{command}[0] );
	} else {
		push( @errors, 'neither a command nor a path' ) if !defined( $step->{path} );
		push( @errors, 'a file step name of ' . $name )
			if $name ne '' && $name !~ /\A(?:write|edit|delete|mkdir|symlink)\z/;
	}
	push( @errors, 'a needs that is neither a group nor an array ref' )
		if ref( $step->{needs} ) && ref( $step->{needs} ) ne 'ARRAY';

	return @errors;
} ## end sub step_errors

=head2 describe_step

Returns text saying in full what a step does, for showing a dry run: a
command as it would be typed, a write with what it writes, an edit as
the lines it takes out and puts in, see L</line_diff>, or else the
step's name and path, such as for a delete.

    print describe_step($step);
    # edit /etc/conf.d/nginx
    # -NGINX_OPTS="-q"
    # +NGINX_OPTS="-g"

=cut

sub describe_step {
	my ($step) = @_;

	return join( ' ', @{ $step->{command} } ) . "\n" if defined( $step->{command} );
	if ( $step->{name} eq 'write' ) {
		return 'write ' . $step->{path} . "\n" . join( '', map { '  ' . $_ . "\n" } split( /\n/, $step->{content} ) );
	}
	return 'edit ' . $step->{path} . "\n" . line_diff( $step->{original}, $step->{content} ) if $step->{name} eq 'edit';

	return $step->{name} . ' ' . $step->{path} . "\n";
} ## end sub describe_step

=head2 line_diff

Returns the lines one text has that another lacks, C<-> before each,
and those the other has that the one lacks, C<+> before each, in order,
as from L<Algorithm::Diff>.

- old :: The text before, undef for none.

- new :: The text after, undef for none.

    line_diff( "a\nb\n", "a\nc\n" );    # "-b\n+c\n"

=cut

sub line_diff {
	my ( $old, $new ) = @_;

	my @old = split( /\n/, $old // '' );
	my @new = split( /\n/, $new // '' );

	my $text = '';
	foreach my $hunk ( Algorithm::Diff::diff( \@old, \@new ) ) {
		# each change is [ sign, position, line ], the position unused
		$text .= $_->[0] . $_->[2] . "\n" foreach @{$hunk};
	}

	return $text;
} ## end sub line_diff

=head2 plan_failed

Returns 1 if something in a plan's C<skipped> fails it, see L</skip>, as
for a config that can not be done, else 0. Such a plan is never ok once
applied, see L</apply>.

    plan_failed( { skipped => [ { kind => 'module', name => 'if_wg', why => 'not there', fail => 1 } ] } );    # 1

=cut

sub plan_failed {
	my ($plan) = @_;

	return ( grep { $_->{fail} } @{ $plan->{skipped} // [] } ) ? 1 : 0;
}

=head2 skip

Notes in a plan something left out of it.

- plan :: The plan, from L</start_plan>.

- kind :: What sort of thing, such as C<module> or C<interface>.

- name :: Which one.

- why :: Why it was left out.

- fail :: True if it fails the plan, as the config can not be done, not
just already being so.

    skip( $plan, 'module', 'if_wg', 'not available on this kernel', 1 );

=cut

sub skip {
	my ( $plan, $kind, $name, $why, $fail ) = @_;

	push( @{ $plan->{skipped} }, { kind => $kind, name => $name, why => $why, fail => $fail } );

	return;
}

=head2 apply

Does the steps of a plan in turn, commands via L</run_step> and files
via L</apply_file_step>. A step failing does not stop the rest, except
as its keys say...

- group :: Once a step of a group fails, the later steps of that group
are not done, so a mount is not mounted after its fstab failed to be
written. A plan whose steps all build on each other puts them all in one
group, stopping at the first failure. Steps without one are on their
own.

- needs :: A group, or array ref of groups, the step is not done if one
of them failed, such as a daemon's restart needing its config written.

- ok_exits :: Array ref of the exit codes a command is done with.
Default :: [0]

- fail_pattern :: A regexp whose matching the output of a command that
exited fine fails it, for tools that say they failed but exit 0.

- expect :: Array ref of strings that must each start a line of a
command's output, followed by whitespace, else it fails.

- check :: True for a command checking the files of its group, such as
C<testparm>. If it fails, the files of its group written so far are put
back via L</restore_file_step>, latest first, then its C<rerun>, a
command array ref, if any, is run, so what was there goes back into
effect.

Once C<timeout> runs out, the steps left are not done.

- timeout :: Seconds all the steps may take, after which the command
running is killed. Default :: 600

- on_output :: Optional code ref called with each chunk of a command's
output as it comes, and with what this says itself, the output of a file
step, why a command failed by its output, and files put back, with a
second arg, true if it is about something that failed.

- run :: Optional code ref doing a command step in place of
L</run_step>, for a caller with its own way of running them, such as one
streaming the output elsewhere. Called with the step and the seconds
left, it returns a list of the exit code, the output, and true if the
steps left are not to be done, such as when the run was cancelled.

- before :: Optional code ref called with each step just before it is
done.

- after :: Optional code ref called with each step and its result, see
below, once it is done or found not to be.

Returns a hash ref of C<ok>, 1 if every step was done and nothing in
C<skipped> fails the plan, see L</skip>, and C<steps>, an
array ref of hash refs of C<name>, C<item>, C<summary>, C<group>,
C<command> for a command or C<path> for a file, C<state>, C<exit>, and
C<output>. C<state> is C<done>, C<failed>, or C<not_done>, for a step
not done as one it needed failed, it was out of time, or the rest were
stopped. C<exit> is the command's exit code, 0 if a file step was done
else 1, 1 for a command failed by its output, or -1 if it could not be
run, timed out, or was not done.

    my $result = apply( $plan, timeout => 300 );
    # { ok => 0, steps => [ { name => 'edit', group => 'fstab', path => '/etc/fstab', state => 'failed', exit => 1, ... },
    #                       { name => 'mount', state => 'not_done', exit => -1,
    #                         output => "not done, as fstab, which it needs, failed\n", ... } ] }

=cut

sub apply {
	my ( $plan, %opts ) = @_;

	my $deadline = time + ( $opts{timeout} // 600 );
	my $say      = $opts{on_output} // sub { };
	my $run      = $opts{run}       // sub { return run_step( $_[0], $_[1], $opts{on_output} ) };
	my $ok       = 1;
	my @results;
	# groups with a step that failed or was not done
	my %failed;
	# file steps done, by group, for a check failing to put back
	my %written;
	# set once a run says the steps left are not to be done
	my $stopped;
	foreach my $step ( @{ $plan->{steps} // [] } ) {
		my $group = $step->{group};
		my @needs = ref( $step->{needs} ) eq 'ARRAY' ? @{ $step->{needs} } : grep { defined($_) } ( $step->{needs} );
		# the first group it needs that failed, if any
		my ($failed_need) = grep { $failed{$_} } @needs;

		my $left = $deadline - time;

		my ( $exit, $output, $state );
		if ($stopped) {
			( $exit, $output, $state ) = ( -1, "not done, as the steps left were stopped\n", 'not_done' );
		} elsif ( defined($group) && $failed{$group} ) {
			( $exit, $output, $state ) = ( -1, 'not done, as an earlier step of ' . $group . " failed\n", 'not_done' );
		} elsif ( defined($failed_need) ) {
			( $exit, $output, $state )
				= ( -1, 'not done, as ' . $failed_need . ", which it needs, failed\n", 'not_done' );
		} elsif ( $left < 1 ) {
			( $exit, $output, $state ) = ( -1, "not done, out of time\n", 'not_done' );
		} elsif ( !defined( $step->{command} ) ) {
			$opts{before}->($step) if defined( $opts{before} );
			( $exit, $output ) = apply_file_step($step);
			$state = $exit == 0 ? 'done' : 'failed';
			push( @{ $written{ $group // '' } }, $step ) if $state eq 'done';
			$say->( $output, $state ne 'done' );
		} else {
			$opts{before}->($step) if defined( $opts{before} );
			( $exit, $output, $stopped ) = $run->( $step, $left );
			$output //= '';
			$exit   //= -1;
			$state = ( grep { $exit == $_ } @{ $step->{ok_exits} // [0] } ) ? 'done' : 'failed';
			# a command that exited fine may still say it failed
			my $why = $state eq 'done' ? check_output( $step, $output ) : undef;
			if ( defined($why) ) {
				( $exit, $output, $state ) = ( 1, $output . $why, 'failed' );
				$say->( $why, 1 );
			}
			if ( $state eq 'failed' && $step->{check} && !$stopped ) {
				foreach my $written_step ( reverse( @{ $written{ $group // '' } // [] } ) ) {
					my $restored = restore_file_step($written_step);
					$output .= $restored;
					$say->( $restored, 1 );
				}
				if ( defined( $step->{rerun} ) ) {
					my $rerun_left = $deadline - time;
					my ( undef, $rerun_output )
						= $run->( { %{$step}, command => $step->{rerun} }, $rerun_left < 1 ? 1 : $rerun_left );
					$output .= $rerun_output // '';
				}
			} ## end if ( $state eq 'failed' && $step->{check} ...)
		} ## end else [ if ($stopped) ]

		if ( $state ne 'done' ) {
			$ok = 0;
			$failed{$group} = 1 if defined($group);
		}
		my %result = (
			name    => $step->{name},
			item    => $step->{item},
			summary => $step->{summary},
			group   => $group,
			( defined( $step->{command} ) ? ( command => $step->{command} ) : ( path => $step->{path} ) ),
			state  => $state,
			exit   => $exit,
			output => $output
		);
		$opts{after}->( $step, \%result ) if defined( $opts{after} );
		push( @results, \%result );
	} ## end foreach my $step ( @{ $plan->{steps} // [] } )
	# what was skipped as it could not be done fails it too
	$ok = 0 if plan_failed($plan);

	return { ok => $ok, steps => \@results };
} ## end sub apply

=head2 command_env

Returns a new hash ref of the env every command step is run with,
C<LC_ALL> of C<C>, so output parses the same everywhere, and C<PATH> of
C<$PATH>, with a hash ref of more vars, or ones to set otherwise, on
top.

- extra :: Optional hash ref of vars that win over the defaults.

    my $env = command_env();                          # { LC_ALL => 'C', PATH => '/usr/local/sbin:...' }
    my $env = command_env( { DEBIAN_FRONTEND => 'noninteractive' } );

=cut

sub command_env {
	my ($extra) = @_;

	return { LC_ALL => 'C', PATH => $PATH, %{ $extra // {} } };
}

=head2 secret

Keeps a secret, such as a password, in this process and returns a
placeholder for it, C<{secret:TOKEN}>, to put in a step's C<arg_file>
in its place. L</run_step> puts it back when writing the file, so the
secret is never in the plan, which may be shown or sent elsewhere. A
plan applied by another process fails at the step, the secret not
being there.

    my $placeholder = secret('hunter2');    # '{secret:3f9a...}'

=cut

sub secret {
	my ($value) = @_;

	$SECRET_COUNT++;
	my $token = sprintf( '%x%x%08x', $PID, $SECRET_COUNT, int( rand( 2**32 ) ) );
	$SECRETS{$token} = $value;

	return '{secret:' . $token . '}';
}

=head2 run_step

Runs a command step without a shell, in its own process group, with its
env on top of the current one, its stdin or /dev/null, as its run_as
user if it has one, and stderr merged into stdout, killing the process
group if it runs too long, even after it closed its output. Stdin is fed
by a forked writer, so a large one can not block. Returns a list of the
exit code, -1 if it could not be run, timed out, or on_output died, 126
if it could not become its run_as user, 127 if the command could not be
run, 128 plus the signal if it was killed by one, and the output.

- step :: Hash ref of...

=over 4

- command :: Array ref of the command and its args. Required.

- env :: Hash ref of env vars to set. Default :: from L</command_env>

- stdin :: What to feed it on stdin.

- run_as :: The name of the user to run it as, with its HOME, USER,
and LOGNAME, its primary group only, and in C</>. Needs root.

- arg_file :: Contents for a file, mode 0600, whose path is added as
the last arg, and removed after, for what must not be on a command line,
such as passwords for C<ipmitool exec>. A C<{secret:TOKEN}> from L</secret>
is put back to its secret.

=back

- timeout :: Seconds it may run.

- on_output :: Optional code ref called with each chunk of output.

    my ( $exit, $output ) = run_step( { command => [ 'mount', '/srv/nfs' ], env => {} }, 60 );
    my ( $exit, $output ) = run_step( { command => [ 'chpasswd', '-e' ], env => {}, stdin => "jdoe:\$6\$...\n" }, 60 );

=cut

sub run_step {
	my ( $step, $timeout, $on_output ) = @_;

	my @command = @{ $step->{command} };
	# what may not be on a command line goes in a file only its owner can read
	my $arg_path;
	if ( defined( $step->{arg_file} ) ) {
		# secrets put back, any not known to this process failing the step
		my $unknown  = 0;
		my $arg_text = $step->{arg_file};
		$arg_text =~ s{\{secret:([0-9a-f]+)\}}{ $SECRETS{$1} // do { $unknown = 1; '' } }ge;
		return ( -1, "a secret it needs is not known here, plan again in this process\n" ) if $unknown;
		my $arg_fh;
		my $arg_template = System::InvAndConf::Util::tool_name() . '-XXXXXXXX';
		( $arg_fh, $arg_path ) = eval { tempfile( $arg_template, TMPDIR => 1, UNLINK => 0 ) };
		return ( -1, "could not make a temp file\n" ) if !defined($arg_fh);
		chmod( oct('0600'), $arg_path );
		print {$arg_fh} $arg_text;
		close($arg_fh);
		push( @command, $arg_path );
	} ## end if ( defined( $step->{arg_file} ) )
	my ( $exit, $output, $failed ) = System::InvAndConf::Util::run_child(
		command      => \@command,
		timeout      => $timeout,
		env          => $step->{env} // command_env(),
		stdin        => $step->{stdin},
		merge_stderr => 1,
		run_as       => $step->{run_as},
		on_output    => $on_output,
	);
	unlink($arg_path) if defined($arg_path);

	return ( $exit, $output . ( $failed // '' ) );
} ## end sub run_step

=head2 apply_file_step

Does a file step, one of...

- write :: C<content> written, with C<mode>. Default mode :: 0644

- edit :: C<content> written, keeping the file's mode and owner, failing
if it is no longer C<original>, what the plan was made from.

- delete :: The file removed. Done if it is already gone.

- mkdir :: A dir made with its parents, mode 0755. Done if it is
already there.

- symlink :: A symlink to C<target> made, replacing what is there.

Files are written to a temp file in the same dir, given their mode and
owner, and renamed into place, so a symlink there is replaced rather
than written through, the file is never there with looser perms, and a
missing parent dir is made, mode 0755. A jail's path is checked for
symlinks again just before the rename.

The path is C<path> via L<System::InvAndConf::Util/root_path>, or for a
step in a jail, C<relative> under C<root> via
L<System::InvAndConf::Util/under_root>, the step failing if it is then
reached through a symlink inside the jail. Messages name C<path>.

A step with C<no_perms> true is written without setting its mode or
owner, for a filesystem without them, such as a FAT EFI system
partition.

Returns a list of the exit, 0 if done else 1, and the output.

    my ( $exit, $output ) = apply_file_step( { name => 'write', path => '/etc/foo.conf', content => "a=1\n" } );
    # ( 0, "wrote /etc/foo.conf\n" )
    ( $exit, $output ) = apply_file_step( { name => 'mkdir', path => '/srv/nfs' } );

=cut

sub apply_file_step {
	my ($step) = @_;

	my $path = System::InvAndConf::Util::under_root( $step->{root}, $step->{relative} // $step->{path} );
	return ( 1, $step->{path} . " is reached through a symlink inside the jail\n" ) if !defined($path);
	my $name = $step->{name};

	if ( $name eq 'mkdir' ) {
		return ( 0, 'made ' . $step->{path} . "\n" ) if -d $path;
		eval { make_path( $path, { mode => oct('0755') } ) };
		return ( 0, 'made ' . $step->{path} . "\n" ) if -d $path;
		return ( 1, 'could not make ' . $step->{path} . ': ' . ( $EVAL_ERROR || $OS_ERROR ) . "\n" );
	}
	if ( $name eq 'delete' ) {
		unlink($path);
		my $error = $OS_ERROR;
		# a dangling symlink is not -e, but is not gone
		return ( 0, 'deleted ' . $step->{path} . "\n" ) if !-e $path && !-l $path;
		return ( 1, 'could not delete ' . $step->{path} . ': ' . $error . "\n" );
	}
	if ( $name eq 'symlink' ) {
		# made aside and renamed over, so there is never no link there
		my $temp = $path . '.' . System::InvAndConf::Util::tool_name() . '.' . $PROCESS_ID;
		unlink($temp);
		if ( !symlink( $step->{target}, $temp ) || !rename( $temp, $path ) ) {
			my $error = $OS_ERROR;
			unlink($temp);
			return ( 1, 'could not link ' . $step->{path} . ': ' . $error . "\n" );
		}
		return ( 0, 'linked ' . $step->{path} . ' to ' . $step->{target} . "\n" );
	} ## end if ( $name eq 'symlink' )

	my $mode = $step->{mode} // oct('0644');
	my ( $uid, $gid );
	my $done = 'wrote ';
	if ( $name eq 'edit' ) {
		my $current = read_file( $path, binmode => ':raw', err_mode => 'quiet' );
		if ( !defined($current) || $current ne $step->{original} ) {
			return ( 1, $step->{path} . " changed since the plan was made\n" );
		}
		my @file_stat = stat($path);
		( $mode, $uid, $gid ) = ( $file_stat[2] & oct('07777'), $file_stat[4], $file_stat[5] );
		$done = 'edited ';
	} elsif ( $name ne 'write' ) {
		return ( 1, 'unknown step ' . $name . "\n" );
	}

	my $dir = dirname($path);
	eval { make_path( $dir, { mode => oct('0755') } ) } if !-d $dir;
	my $error = _write_atomic(
		$path,
		$step->{content},
		$step->{no_perms} ? undef : { mode => $mode, uid => $uid, gid => $gid },
		sub {
			return
				defined( System::InvAndConf::Util::under_root( $step->{root}, $step->{relative} // $step->{path} ) );
		}
	);
	return ( 1, 'could not write ' . $step->{path} . ': ' . $error . "\n" ) if defined($error);

	return ( 0, $done . $step->{path} . "\n" );
} ## end sub apply_file_step

# _write_atomic
#
# Writes a file via a temp file in the same dir, renamed into place, so a
# symlink at the path is replaced rather than written through and the
# file is never there half written. The mode and owner are set on the
# open temp file before the rename, so the file is never there with
# looser ones, and a symlink swapped in can not redirect the chmod or
# chown.
#
# Args...
#
#   - path :: The full path to write, already through root_path or
#     under_root.
#
#   - content :: The bytes to write, written raw.
#
#   - perms :: Hash ref of...
#       - mode :: The mode, such as oct('0644').
#       - uid :: Optional owner uid. Left as root's if undef.
#       - gid :: Optional group gid, set with uid.
#     Or undef to set neither, for a filesystem without them, such as
#     FAT, where the temp file's 0600 then stands as whatever it allows.
#
#   - still_safe :: Optional code ref called just before the rename, the
#     rename not done if it returns false, for a jail's path to be
#     checked again for symlinks made since.
#
# Returns undef on success, else the error, a string without a newline.
#
#     my $error = _write_atomic( '/etc/foo.conf', "a=1\n", { mode => oct('0644') } );
#     my $error = _write_atomic( $path, $original, { mode => 0600, uid => 0, gid => 5 }, sub { 1 } );
sub _write_atomic {
	my ( $path, $content, $perms, $still_safe ) = @_;

	my $temp_template = '.' . System::InvAndConf::Util::tool_name() . '-XXXXXXXX';
	my ( $temp_fh, $temp_path )
		= eval { tempfile( $temp_template, DIR => dirname($path), UNLINK => 0 ) };
	return 'could not make a temp file: ' . ( $EVAL_ERROR || $OS_ERROR ) if !defined($temp_fh);
	binmode($temp_fh);

	my $error;
	if ( !print {$temp_fh} $content ) {
		$error = $OS_ERROR;
	} elsif ( defined($perms) && !chmod( $perms->{mode}, $temp_fh ) ) {
		$error = 'could not set the mode: ' . $OS_ERROR;
	} elsif ( defined($perms) && defined( $perms->{uid} ) && !chown( $perms->{uid}, $perms->{gid}, $temp_fh ) ) {
		$error = 'could not set the owner: ' . $OS_ERROR;
	}
	if ( !close($temp_fh) ) {
		$error //= $OS_ERROR;
	}
	if ( !defined($error) && defined($still_safe) && !$still_safe->() ) {
		$error = 'it is now reached through a symlink inside the jail';
	}
	if ( !defined($error) && !rename( $temp_path, $path ) ) {
		$error = $OS_ERROR;
	}
	if ( defined($error) ) {
		unlink($temp_path);
		return "$error";
	}

	return undef;
} ## end sub _write_atomic

=head2 check_output

Checks the output of a command step that exited fine against its
C<fail_pattern> and C<expect>, see L</apply>. Returns why it failed, a
line, or undef if it did not.

- step :: The step.

- output :: Its output.

    my $why = check_output( { expect => ['/srv'] }, "Export list for localhost:\n/usr  h\n" );
    # "not in the output: /srv\n"

=cut

sub check_output {
	my ( $step, $output ) = @_;

	$output //= '';
	if ( defined( $step->{fail_pattern} ) && $output =~ $step->{fail_pattern} ) {
		return "the output says it failed\n";
	}
	my @missing = grep { $output !~ /^\Q$_\E\s/m } @{ $step->{expect} // [] };
	return 'not in the output: ' . join( ', ', @missing ) . "\n" if @missing;

	return undef;
} ## end sub check_output

=head2 restore_file_step

Undoes a C<write> or C<edit> step done by L</apply_file_step>, for when
a check after it fails. A write's file is removed, and an edit's put back
to its C<original>, keeping the mode and owner. Other steps are not
undone, saying so. The path is found as for L</apply_file_step>.

Returns the output, saying what was done or why it could not be.

    print restore_file_step($step);    # "put /etc/exports back\n"

=cut

sub restore_file_step {
	my ($step) = @_;

	my $path = System::InvAndConf::Util::under_root( $step->{root}, $step->{relative} // $step->{path} );
	return $step->{path} . " is reached through a symlink inside the jail\n" if !defined($path);
	if ( $step->{name} eq 'write' ) {
		return 'removed ' . $step->{path} . "\n" if unlink($path) || !-e $path;
		return 'could not remove ' . $step->{path} . ': ' . $OS_ERROR . "\n";
	}
	if ( $step->{name} ne 'edit' ) {
		return 'could not put ' . $step->{path} . ' back, the ' . $step->{name} . " step is not undone\n";
	}
	# the edit kept the mode and owner it had, so the file has them now
	my @file_stat = lstat($path);
	my $perms;
	if ( !$step->{no_perms} && @file_stat && -f _ ) {
		$perms = { mode => $file_stat[2] & oct('07777'), uid => $file_stat[4], gid => $file_stat[5] };
	}
	my $error = _write_atomic( $path, $step->{original}, $perms );
	return 'could not put ' . $step->{path} . ' back: ' . $error . "\n" if defined($error);

	return 'put ' . $step->{path} . " back\n";
} ## end sub restore_file_step

=head2 file_step

Works out the step to make a file hold some contents. Returns a
C<write> if it is not there, an C<edit> if it differs, or nothing if it
is already so.

- path :: The file.

- current :: Its contents now, or undef if it is not there.

- content :: What it is to hold.

- item :: Optional, put in the step as its C<item>, see L</apply>.

- delete_empty :: If true, a C<delete> if C<content> is empty and the
file is there, or nothing if it is not.

    my @steps = file_step( path => '/etc/fstab', current => $old, content => $new, item => '/srv/nfs' );

=cut

sub file_step {
	my (%opts) = @_;

	my %step = ( kind => 'file', path => $opts{path} );
	$step{item} = $opts{item} if defined( $opts{item} );
	if ( $opts{delete_empty} && $opts{content} eq '' ) {
		return () if !defined( $opts{current} );
		return ( { %step, name => 'delete', summary => 'delete ' . $opts{path} } );
	}
	if ( !defined( $opts{current} ) ) {
		return ( { %step, name => 'write', content => $opts{content}, summary => 'write ' . $opts{path} } );
	}
	return () if $opts{current} eq $opts{content};

	return (
		{
			%step,
			name     => 'edit',
			content  => $opts{content},
			original => $opts{current},
			summary  => 'edit ' . $opts{path}
		}
	);
} ## end sub file_step

1;

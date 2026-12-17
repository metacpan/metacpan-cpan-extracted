package System::InvAndConf::Util;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use File::Spec;
use File::Slurp qw(read_file);
use IO::Handle  qw();
use POSIX       qw(_exit);

=head1 NAME

System::InvAndConf::Util - running commands and reading files for System::InvAndConf

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Seconds run_command and run_command_status let a command run.
our $TIMEOUT = 120;

# Prefix for the paths backends read, such as /sys, /proc, /var, and
# /run, for tests.
our $ROOT = '';

# The name of the tool managing the system, as used in the names of the
# files it owns and the markers it leaves. See tool_name.
our $TOOL_NAME = 'dangernoodle';

# The same name as people read it, as used in the headers of the files
# it writes. See tool_display_name.
our $TOOL_DISPLAY_NAME = 'DangerNoodle';

=head1 SYNOPSIS

    use System::InvAndConf::Util;

    my $output  = System::InvAndConf::Util::run_command( 'pciconf', '-lv' );
    my $meminfo = System::InvAndConf::Util::read_text( System::InvAndConf::Util::root_path('/proc/meminfo') );

=head1 DESCRIPTION

What every backend uses to look at the system. Commands are run without
a shell, with stdin and stderr on C</dev/null>, and killed, with any
processes they started, after C<$TIMEOUT> seconds, 120 by default.

C<$ROOT> is prepended to the paths backends read, via L</root_path>, so
tests can point them at a fake tree. Backends that would run a command
whose answer depends on the real system, such as C<systemd-detect-virt>,
skip it when C<$ROOT> is set.

C<$TOOL_NAME> and C<$TOOL_DISPLAY_NAME> name the tool managing the
system, C<dangernoodle> and C<DangerNoodle> by default. The first is in
the names of the files it owns and the markers it leaves, the second in
the headers of the files it writes. Both are read when used, so may be
set at any time, such as C<local $System::InvAndConf::Util::TOOL_NAME =
'mytool'> in a test. Set them once for a host and leave them: what was
written under the old name is no longer seen as managed, so is neither
updated nor removed, and the new is written beside it.

Callers use these fully qualified, so tests can replace them with
C<local *System::InvAndConf::Util::find_in_path = sub { ... }>.

=head1 FUNCTIONS

=head2 load_module

Loads a module by name, as C<require> does, so one already loaded is
not loaded again. Takes the module, such as
C<System::InvAndConf::Motd>, then optionally...

- missing_ok :: If true, returns undef if there is no such module,
rather than dying. One that is there but does not compile still dies,
so it is not quietly skipped. Default :: 0

Returns the file it was loaded as, its key in C<%INC>, such as
C<System/InvAndConf/Motd.pm>. Dies as C<require> does.

    my $file = System::InvAndConf::Util::load_module('System::InvAndConf::Motd');
    my $path = $INC{$file};
    System::InvAndConf::Util::load_module( 'System::InvAndConf::Nope', missing_ok => 1 );    # undef

=cut

sub load_module {
	my ( $module, %opts ) = @_;

	( my $file = $module . '.pm' ) =~ s{::}{/}g;
	return $file if eval { require $file; 1 };
	my $error = $EVAL_ERROR;
	return undef if $opts{missing_ok} && $error =~ /\ACan't locate \Q$file\E in \@INC/;

	die($error);
} ## end sub load_module

=head2 root_path

Returns a path with C<$ROOT> prepended.

    my $path = root_path('/proc/meminfo');    # '/proc/meminfo', or '/tmp/x/proc/meminfo' in a test

=cut

sub root_path {
	my ($path) = @_;

	return $ROOT . $path;
}

=head2 tool_name

Returns C<$TOOL_NAME>, the name in the files the tool owns, such as
C</etc/netplan/60-dangernoodle.yaml>, and in the markers it leaves, such
as C<# dangernoodle NAME>.

Dies unless it is a lower case letter followed by lower case letters,
digits, or C<_>, as it goes in paths, regexes, and syslog-ng names.

    my $name = tool_name();    # 'dangernoodle'

=cut

sub tool_name {
	if ( !defined($TOOL_NAME) || $TOOL_NAME !~ /\A[a-z][a-z0-9_]*\z/ ) {
		die(      '$System::InvAndConf::Util::TOOL_NAME, '
				. ( $TOOL_NAME // 'undef' )
				. ", is not a lower case letter followed by lower case letters, digits, or _\n" );
	}

	return $TOOL_NAME;
}

=head2 tool_display_name

Returns C<$TOOL_DISPLAY_NAME>, the name in the headers of the files the
tool writes, such as C<# Managed by DangerNoodle, changes here are
overwritten.>

Dies unless it is letters, digits, C<_>, C<->, C<.>, and spaces,
starting and ending with a letter or digit, as it goes in comments of
many formats and must stay on one line.

    my $name = tool_display_name();    # 'DangerNoodle'

=cut

sub tool_display_name {
	if ( !defined($TOOL_DISPLAY_NAME)
		|| $TOOL_DISPLAY_NAME !~ /\A[A-Za-z0-9](?:[A-Za-z0-9_. -]*[A-Za-z0-9])?\z/ )
	{
		die(      '$System::InvAndConf::Util::TOOL_DISPLAY_NAME, '
				. ( $TOOL_DISPLAY_NAME // 'undef' )
				. ", is not letters, digits, _, -, ., and spaces, starting and ending with a letter or digit\n" );
	}

	return $TOOL_DISPLAY_NAME;
} ## end sub tool_display_name

=head2 managed_header

Returns the line starting the files the tool writes, without a newline.
Takes what starts a comment in the file's format, such as C<#> or
C<//>.

    managed_header('#');     # '# Managed by DangerNoodle, changes here are overwritten.'
    managed_header('//');    # '// Managed by DangerNoodle, changes here are overwritten.'

=cut

sub managed_header {
	my ($comment) = @_;

	return $comment . ' Managed by ' . tool_display_name() . ', changes here are overwritten.';
}

=head2 block_marks

Returns the two lines, without newlines, around a block the tool writes
in a file it shares with others. Takes what the block holds, such as
C<exports>.

    my ( $begin, $end ) = block_marks('exports');
    # '# BEGIN DangerNoodle exports, changes here are overwritten', '# END DangerNoodle exports'

=cut

sub block_marks {
	my ($what) = @_;

	my $name = tool_display_name();

	return ( '# BEGIN ' . $name . ' ' . $what . ', changes here are overwritten', '# END ' . $name . ' ' . $what );
}

=head2 find_in_path

Finds a command in PATH plus the sbin dirs, as those are often not in
PATH for daemons. Returns the full path or undef.

    my $dmidecode = find_in_path('dmidecode');

=cut

sub find_in_path {
	my ($command) = @_;

	my %seen;
	foreach my $dir ( split( /:/, $ENV{PATH} // '' ), qw(/sbin /usr/sbin /usr/local/sbin /bin /usr/bin /usr/local/bin) )
	{
		next if $dir eq '';
		next if $seen{$dir};
		$seen{$dir} = 1;
		my $path = File::Spec->catfile( $dir, $command );
		if ( -f $path && -x $path ) {
			return $path;
		}
	} ## end foreach my $dir ( split( /:/, $ENV{PATH} // '' ...))

	return undef;
} ## end sub find_in_path

=head2 run_command

Runs a command and returns its stdout, or undef if it could not be
found, could not be run, exited non-zero, or timed out.

    my $output = run_command( 'pciconf', '-lv' );

=cut

sub run_command {
	my @status = run_command_status(@_);
	my $output = $status[0];
	my $exit   = $status[1];

	if ( !defined($output) ) {
		return undef;
	}
	if ( $exit != 0 ) {
		return undef;
	}

	return $output;
} ## end sub run_command

=head2 run_command_status

Like L</run_command>, but returns a list of the stdout and the exit
code, for commands that exit non-zero to say what they found, such as
C<zypper needs-rebooting>. The stdout is undef and the exit -1 if it
could not be run, timed out, or was killed by a signal, its output then
maybe cut short. It is run with C<LC_ALL> of C<C>, so output parses the
same whatever the locale.

    my ( $output, $exit ) = run_command_status( 'zypper', '--non-interactive', 'needs-rebooting' );

=cut

sub run_command_status {
	my ( $command, @args ) = @_;

	my $path = $command;
	if ( $command !~ /\// ) {
		$path = find_in_path($command);
	}
	return ( undef, -1 ) if !defined($path);

	my ( $exit, $output, $failed )
		= run_child( command => [ $path, @args ], timeout => $TIMEOUT, env => { LC_ALL => 'C' } );
	return ( undef, -1 ) if defined($failed);

	return ( $output, $exit );
} ## end sub run_command_status

=head2 run_child

Runs a command without a shell, in its own process group, killing the
group if it runs too long, even after it closed its output. What
L</run_command_status> and L<System::InvAndConf::Steps/run_step> are
built on.

- command :: Array ref of the command and its args. The first is run as
C<exec> finds it, a path or a name in PATH. Required.

- timeout :: Seconds it may run. Required.

- env :: Optional hash ref of env vars to set on top of the current env.

- stdin :: Optional, what to feed it on stdin, by a forked writer so a
large one can not block. Default :: C</dev/null>

- merge_stderr :: If true, stderr goes into the output. Else it goes to
C</dev/null>.

- run_as :: Optional name of the user to run it as, with its HOME,
USER, and LOGNAME, its primary group only, and in C</>. Needs root.

- on_output :: Optional code ref called with each chunk of output.

Returns a list of the exit code, the output, and why it did not run to
its end, undef if it did. The exit is 126 if it could not become its
C<run_as> user and 127 if the command could not be run, each with why
on stderr. If it did not run to its end, the exit is -1 and the output
maybe cut short, or for a signal, 128 plus the signal, as a shell gives.

    my ( $exit, $output, $failed ) = run_child( command => [ 'mount', '/srv/nfs' ], timeout => 60 );
    # ( 0, '', undef )
    ( $exit, $output, $failed ) = run_child( command => [ 'sleep', 30 ], timeout => 1 );
    # ( -1, '', "timed out\n" )

=cut

sub run_child {
	my (%opts) = @_;

	my @command = @{ $opts{command} };
	my $pid     = open( my $fh, '-|' );
	return ( -1, '', 'could not fork: ' . $OS_ERROR . "\n" ) if !defined($pid);
	if ( $pid == 0 ) {
		setpgrp( 0, 0 );
		foreach my $env_name ( keys( %{ $opts{env} // {} } ) ) {
			$ENV{$env_name} = $opts{env}{$env_name};
		}
		if ( $opts{merge_stderr} ) {
			open( STDERR, '>&', \*STDOUT );
		} else {
			open( STDERR, '>', '/dev/null' );
		}
		# _exit skips perl's buffer flush, so without this the error printed
		# before each _exit below would be lost
		STDERR->autoflush(1);
		if ( defined( $opts{stdin} ) ) {
			my $reader;
			my $writer;
			if ( !pipe( $reader, $writer ) ) {
				print STDERR 'could not make a pipe: ' . $OS_ERROR . "\n";
				_exit(127);
			}
			my $writer_pid = fork();
			if ( !defined($writer_pid) ) {
				print STDERR 'could not fork: ' . $OS_ERROR . "\n";
				_exit(127);
			}
			if ( $writer_pid == 0 ) {
				close($reader);
				close(STDOUT);
				close(STDERR);
				print {$writer} $opts{stdin};
				close($writer);
				_exit(0);
			}
			close($writer);
			if ( !open( STDIN, '<&', $reader ) ) {
				print STDERR 'could not set stdin: ' . $OS_ERROR . "\n";
				_exit(127);
			}
			close($reader);
		} else {
			open( STDIN, '<', '/dev/null' );
		}
		if ( defined( $opts{run_as} ) ) {
			my @user = getpwnam( $opts{run_as} );
			if ( !defined( $user[0] ) ) {
				print STDERR 'no user ' . $opts{run_as} . "\n";
				_exit(126);
			}
			my $user_name = $user[0];
			my $user_uid  = $user[2];
			my $user_gid  = $user[3];
			$ENV{HOME}    = $user[7];
			$ENV{USER}    = $user_name;
			$ENV{LOGNAME} = $user_name;
			POSIX::setgid($user_gid);
			# "gid gid" sets the effective gid and makes the group list only
			# that gid, dropping root's groups.
			$EGID = $user_gid . ' ' . $user_gid;
			POSIX::setuid($user_uid);
			# $GID and $EGID are the gid then the group list
			my ($real_gid)      = split( / /, $GID );
			my ($effective_gid) = split( / /, $EGID );
			if (   $UID != $user_uid
				|| $EUID != $user_uid
				|| $real_gid != $user_gid
				|| $effective_gid != $user_gid )
			{
				print STDERR 'could not become ' . $opts{run_as} . "\n";
				_exit(126);
			}
			chdir('/');
		} ## end if ( defined( $opts{run_as} ) )
		# The block form of exec never goes through a shell, so args are passed
		# as is. It only returns if it failed, so the lines after it are the
		# error path.
		{
			no warnings 'exec';
			exec { $command[0] } @command;
		}
		print STDERR 'could not run ' . $command[0] . ': ' . $OS_ERROR . "\n";
		_exit(127);
	} ## end if ( $pid == 0 )

	# The close is in the eval as it waits for the command, which may keep
	# running after closing its output, and so must be timed too.
	my $output  = '';
	my $read_ok = eval {
		local $SIG{ALRM} = sub { die("timeout\n") };
		alarm( $opts{timeout} );
		while ( defined( my $chunk = <$fh> ) ) {
			$output .= $chunk;
			$opts{on_output}->($chunk) if defined( $opts{on_output} );
		}
		close($fh);
		alarm(0);
		1;
	};
	# off even if on_output died, else it fires later and kills this process
	alarm(0);
	if ( !$read_ok ) {
		my $error = $EVAL_ERROR;
		kill( 'KILL', -$pid );
		close($fh);
		# close does not wait if it was the one the alarm broke off
		waitpid( $pid, 0 );
		return ( -1, $output, "timed out\n" ) if $error eq "timeout\n";
		return ( -1, $output, 'on_output died: ' . $error );
	}

	# killed by a signal, the exit code a shell would give, so never 0
	my $signal = $CHILD_ERROR & 127;
	return ( 128 + $signal, $output, 'killed by signal ' . $signal . "\n" ) if $signal;

	return ( $CHILD_ERROR >> 8, $output, undef );
} ## end sub run_child

=head2 read_text

Reads a small file, such as one in /sys, and returns it with leading
and trailing whitespace removed, or undef if it can not be read or is
empty. C<$ROOT> is not prepended, see L</root_path>.

    my $vendor = read_text('/sys/class/dmi/id/sys_vendor');

=cut

sub read_text {
	my ($path) = @_;

	my $data = read_file( $path, err_mode => 'quiet' );
	return undef if !defined($data);
	$data =~ s/\s+\z//;
	$data =~ s/\A\s+//;

	return undef if $data eq '';

	return $data;
} ## end sub read_text

=head2 read_root

Shortcut for C<read_text( root_path($path) )>.

    my $meminfo = read_root('/proc/meminfo');

=cut

sub read_root {
	my ($path) = @_;

	return read_text( $ROOT . $path );
}

=head2 read_raw

Reads a whole file as is, such as a config to be edited, or undef if it
can not be read. C<$ROOT> is prepended, and with a root given, the path
is taken as under it, as by L</under_root>, and undef returned if that
is not safe.

- path :: The absolute path, as on a live host.

- root :: Optional root it is under, such as a jail's.

    my $text = read_raw('/etc/fstab');
    my $text = read_raw( '/etc/login.conf', '/jails/www' );

=cut

sub read_raw {
	my ( $path, $root ) = @_;

	return undef if !defined($path);
	my $full_path = under_root( $root, $path );
	return undef if !defined($full_path);

	return scalar( read_file( $full_path, binmode => ':raw', err_mode => 'quiet' ) );
}

=head2 is_bool

Returns 1 if a value is a JSON or YAML boolean, such as C<JSON::true>,
else 0, so a config can tell C<true> from C<1> or C<"yes">.

    is_bool( JSON::true );    # 1
    is_bool(1);                     # 0

=cut

sub is_bool {
	my ($value) = @_;

	return ( ref($value) && ref($value) =~ /Boolean/ ) ? 1 : 0;
}

=head2 is_flag

Returns 1 if a value of a config may be used as a flag, else 0. It may
be undef, a JSON or YAML boolean, 0, 1, or the empty string. Strings
such as C<no> or C<false> are not, as Perl would take them as true.

    is_flag(JSON::false);    # 1
    is_flag('no');           # 0

=cut

sub is_flag {
	my ($value) = @_;

	return 1 if !defined($value) || is_bool($value);
	return 1 if !ref($value) && $value =~ /\A[01]?\z/;
	return 0;
}

=head2 flag_errors

Checks the flags of a config, such as C<force> and C<allow_remove>,
each of which may be left out or be as L</is_flag> takes. Returns what
is wrong, a list, empty if nothing.

    flag_errors( { force => 1, allow_remove => 'yes' }, qw(force allow_remove) );
    # ( 'allow_remove is not true or false' )

=cut

sub flag_errors {
	my ( $config, @names ) = @_;

	return map { $_ . ' is not true or false' } grep { !is_flag( $config->{$_} ) } @names;
}

=head2 process_names

Returns an array ref of the names of the running processes, without
their dirs, per C<ps -A -o comm=>, empty if it could not be run.

    my $names = process_names();    # [ 'init', 'sshd', 'chronyd', ... ]

=cut

sub process_names {
	my $output = run_command( 'ps', '-A', '-o', 'comm=' ) // '';
	my @names;
	foreach my $line ( grep { /\S/ } split( /\n/, $output ) ) {
		$line =~ s{\A.*/}{};
		$line =~ s/\s+\z//;
		push( @names, $line );
	}

	return \@names;
} ## end sub process_names

=head2 libxo_json

Runs a FreeBSD command with C<--libxo json> put right after its name and
returns the decoded hash ref, or undef if it fails or does not give a
JSON object. Used for all FreeBSD commands that have libxo, as their
JSON keeps fields with spaces or missing values from shifting columns.

    my $data = libxo_json( 'jls', 'jid', 'name' );    # runs jls --libxo json jid name
    # { 'jail-information' => { jail => [ { jid => '1', name => 'www' } ] } }

=cut

sub libxo_json {
	my ( $command, @args ) = @_;

	my $output = run_command( $command, '--libxo', 'json', @args );
	return undef if !defined($output);
	require JSON;
	my $data = eval { JSON->new->decode($output) };

	return ref($data) eq 'HASH' ? $data : undef;
}

=head2 freebsd_processes

Lists every process on FreeBSD via C<ps --libxo json -axww>, with only
the C<ps> keywords asked for, such as C<pid>, C<ppid>, C<jid>, C<user>,
C<comm>, and C<flags>. Returns an array ref of hash refs keyed by those
keywords, values as C<ps> gives them, C<flags> being hex, or undef if
C<ps> fails or does not give JSON.

libxo is used as C<ps -o pid=,jid=> does not give two columns. FreeBSD
takes all after the first C<=> as the header of C<pid>.

    my $processes = freebsd_processes(qw(pid jid comm));
    # [ { pid => '0', jid => '0', comm => 'kernel' }, { pid => '1', jid => '0', comm => 'init' }, ... ]

=cut

sub freebsd_processes {
	my (@keywords) = @_;

	# libxo names these differently than the keyword.
	my %libxo_name_of = ( jid => 'jail-id', comm => 'command' );

	my $data = libxo_json( 'ps', '-axww', map { ( '-o', $_ ) } @keywords );
	return undef if !defined($data) || ref( $data->{'process-information'} ) ne 'HASH';
	my $listed = $data->{'process-information'}{process};
	return undef if ref($listed) ne 'ARRAY';

	my @processes;
	foreach my $process ( grep { ref($_) eq 'HASH' } @{$listed} ) {
		my %fields = map { $_ => $process->{ $libxo_name_of{$_} // $_ } } @keywords;
		push( @processes, \%fields );
	}

	return \@processes;
} ## end sub freebsd_processes

=head2 freebsd_jails

Lists the running jails on FreeBSD via C<jls --libxo json jid name path>,
as a hash ref of jids to hash refs of C<name> and C<path>. Empty if
C<jls> fails or there are none.

    my $jails = freebsd_jails();    # { 3 => { name => 'www', path => '/jails/www' } }

=cut

sub freebsd_jails {
	my $data = libxo_json( 'jls', 'jid', 'name', 'path' ) // {};
	my $listed = ref( $data->{'jail-information'} ) eq 'HASH' ? $data->{'jail-information'}{jail} : undef;
	return {} if ref($listed) ne 'ARRAY';

	my %jails;
	foreach my $jail ( grep { ref($_) eq 'HASH' && defined( $_->{jid} ) } @{$listed} ) {
		$jails{ $jail->{jid} } = { name => $jail->{name}, path => $jail->{path} };
	}

	return \%jails;
} ## end sub freebsd_jails

=head2 strip_url_credentials

Returns text with the C<user:password@> of each URL in it taken out, up
to the last C<@> before the host, so a password with a C<@> in it goes
too. Undef is returned as is.

    strip_url_credentials('https://user:p@ss@repo.example.com/debian');    # 'https://repo.example.com/debian'

=cut

sub strip_url_credentials {
	my ($text) = @_;

	return undef if !defined($text);
	# scheme://, then all to the last @ before a / or space, which ends the authority
	$text =~ s{\b([a-z][a-z0-9+.-]*://)[^/\s]*@}{$1}gi;

	return $text;
}

=head2 size_bytes

Turns a size, such as C<16 GB>, C<1.5T>, C<512 KiB>, or C<64 bytes>,
into bytes, or undef if it is not one. The number may have a fraction,
and its unit is C<K>, C<M>, C<G>, C<T>, C<P>, or C<E>, maybe followed by
C<B> or C<iB>, or C<B> or C<bytes> alone, any case. Text after the size
is ignored, such as the C<[0x22cee000 Sectors]> MegaCli puts after one,
unless C<whole> is set.

- size :: The size.

- base :: What each step of K, M, G, and so on is. Default :: 1024

- decimal_b :: If true, a unit ending in C<B> but not C<iB>, such as
C<GB>, is in steps of 1000 whatever C<base> is, as libvirt has it.

- unit :: The unit of a number without one, such as C<B> or C<M>.
Default :: undef, a number without a unit not being a size.

- whole :: If true, undef if there is more than the size, for checking a
config.

    size_bytes('16 GiB');                                  # 17179869184
    size_bytes( '300 GB', base => 1000 );                  # 300000000000
    size_bytes( '2GB', decimal_b => 1 );                   # 2000000000
    size_bytes( '512', unit => 'M' );                      # 536870912
    size_bytes( '278.464 GB [0x22cee000 Sectors]' );       # 298998443278
    size_bytes( '10G of it', unit => 'B', whole => 1 );    # undef

=cut

sub size_bytes {
	my ( $size, %opts ) = @_;

	return undef if !defined($size) || ref($size);
	# bytes before B, else the B of "64 bytes" would be taken as the unit
	return undef if $size !~ /\A\s*([0-9]+(?:\.[0-9]+)?)\s*(bytes|[KMGTPE]i?B?|B)?(.*)\z/is;
	my ( $number, $unit, $rest ) = ( $1, $2 // $opts{unit}, $3 );
	return undef if !defined($unit);
	if ( $opts{whole} ) {
		return undef if $rest =~ /\S/;
	} else {
		# such as the x of "16 GBx", which is not a unit known
		return undef if $rest =~ /\A\w/;
	}

	my %power = ( k => 1, m => 2, g => 3, t => 4, p => 5, e => 6 );
	my $power = $power{ lc( substr( $unit, 0, 1 ) ) } // 0;
	my $base  = $opts{base} // 1024;
	$base = 1000 if $opts{decimal_b} && $unit =~ /\A[KMGTPE]B\z/i;

	return int( $number * $base**$power );
} ## end sub size_bytes

=head2 parse_pci_address

Turns a PCI address as a tool or config words it into C<DDDD:BB:SS.F>,
lower case hex, the form of L<System::InvAndConf::PCI::Inventory::PCI>.
Returns undef for anything else. Takes...

- hex parts :: Split by C<:> or C<.>, domain, bus, device, and
function, or the last three, each maybe ending in C<h>, such as
C<0000:01:00.0>, C<01:00.0>, C<00:03:00:00>, or C<00h:05h:00h:00h>.

- vm-bhyve :: C<bus/slot/function> in decimal, such as C<2/0/0>.

    parse_pci_address('01:00.0');            # '0000:01:00.0'
    parse_pci_address('00h:05h:00h:00h');    # '0000:05:00.0'
    parse_pci_address('2/0/0');              # '0000:02:00.0'

=cut

sub parse_pci_address {
	my ($address) = @_;

	return undef if !defined($address);
	if ( $address =~ /\A\s*([0-9]{1,3})\/([0-9]{1,2})\/([0-7])\s*\z/ ) {
		return sprintf( '%04x:%02x:%02x.%x', 0, $1, $2, $3 );
	}
	my @parts = map { s/h\z//ir } split( /[:.]/, $address );
	return undef if @parts < 3 || @parts > 4 || grep { !/\A\s*[0-9a-f]+\s*\z/i } @parts;
	unshift( @parts, 0 ) if @parts == 3;
	my ( $domain, $bus, $device, $function ) = map { hex($_) } @parts;

	return sprintf( '%04x:%02x:%02x.%x', $domain, $bus, $device, $function );
} ## end sub parse_pci_address

=head2 under_root

Returns the path of a file under another root, such as a jail's, with
C<$ROOT> prepended, or undef if the path is not absolute, has a C<..>
part, or any part of it under that root is a symlink, as one made inside
the jail could point at the host's own files. Parts not there yet are
fine. A root of undef or C<''> is the host's, and the path is returned
as from L</root_path>.

    my $path = under_root( '/jails/www', '/etc/login.conf' );    # '/jails/www/etc/login.conf'

=cut

sub under_root {
	my ( $root, $path ) = @_;

	return root_path($path) if !defined($root) || $root eq '';
	return undef            if $path !~ m{\A/} || $path =~ m{(?:\A|/)\.\.(?:/|\z)};

	my $current = $ROOT . $root;
	foreach my $part ( grep { $_ ne '' } split( m{/}, $path ) ) {
		$current .= '/' . $part;
		return undef if -l $current;
	}

	return $current;
} ## end sub under_root

=head2 resolve_in_root

Returns where a path under C<$ROOT> really is, following symlinks as a
process chrooted there would, absolute targets being under C<$ROOT> too
and C<..> stopping at it, so a symlink made inside a jail can not lead
to the host's files. Returns undef if the path is not absolute, or there
are over 40 symlinks, such as a loop. With no C<$ROOT> the path is
returned as is.

    local $System::InvAndConf::Util::ROOT = '/jails/www';
    # /jails/www/etc/ssl/cert.pem a symlink to /usr/local/etc/ssl/cert.pem
    resolve_in_root('/etc/ssl/cert.pem');    # '/jails/www/usr/local/etc/ssl/cert.pem'

=cut

sub resolve_in_root {
	my ($path) = @_;

	return root_path($path) if $ROOT eq '';
	return undef            if !defined($path) || $path !~ m{\A/};

	my @to_do = split( m{/}, $path );
	my @resolved;
	my $links = 0;
	while (@to_do) {
		my $part = shift(@to_do);
		next if $part eq '' || $part eq '.';
		if ( $part eq '..' ) {
			pop(@resolved);
			next;
		}
		my $current = join( '/', $ROOT, @resolved, $part );
		if ( -l $current ) {
			$links++;
			return undef if $links > 40;
			my $target = readlink($current);
			return undef if !defined($target);
			# an absolute target starts over at the root
			@resolved = () if $target =~ m{\A/};
			unshift( @to_do, split( m{/}, $target ) );
			next;
		} ## end if ( -l $current )
		push( @resolved, $part );
	} ## end while (@to_do)

	return join( '/', $ROOT, @resolved );
} ## end sub resolve_in_root

=head2 valid_jail_name

Returns 1 if a jail name or ID, or a systemd machine name, is safe to
hand to C<jexec>, C<pkg -j>, C<service -j>, or C<systemctl -M>, else 0.
Letters, digits, and C<_ . -> are allowed, not starting with C<.> or
C<->, up to 200 long.

    valid_jail_name('www');    # 1
    valid_jail_name('-x');     # 0

=cut

sub valid_jail_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 200;

	return 1 if $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_.\-]*\z/;
	return 0;
} ## end sub valid_jail_name

=head2 unknown_keys

Returns an error for each key of a hash not known, sorted, each saying
which are, for a C<check_config>. Empty if there are none.

- hash :: The hash ref to check.

- where :: What the hash is, such as C<dataset tank/srv>, or undef for
the top of the config.

- known :: The keys known, in the order to list them.

    unknown_keys( { datasets => {}, pools => {} }, undef, 'datasets' );
    # ( 'unknown key "pools", only datasets' )
    unknown_keys( { set => {}, flag => 1 }, 'loader', qw(set absent) );
    # ( 'loader has an unknown key "flag", only set and absent' )

=cut

sub unknown_keys {
	my ( $hash, $where, @known ) = @_;

	my %known = map { $_ => 1 } @known;
	my $only  = @known < 3 ? join( ' and ', @known ) : join( ', ', @known[ 0 .. $#known - 1 ] ) . ', and ' . $known[-1];
	my $start = defined($where) ? $where . ' has an unknown key "' : 'unknown key "';

	return map { $start . $_ . '", only ' . $only } grep { !$known{$_} } sort( keys( %{$hash} ) );
}

1;

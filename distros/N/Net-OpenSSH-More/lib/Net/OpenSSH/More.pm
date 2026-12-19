package Net::OpenSSH::More 1.08;

#ABSTRACT: A subclass of Net::OpenSSH with many useful features

use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aaxs';
no autovivification;

use parent 'Net::OpenSSH';

# Expect loads IO::Pty, and IO::Pty loads IO::Stty, which the persistent shell
# needs for the stty methods of the pty.
use Data::UUID         ();
use Expect             ();
use File::HomeDir      ();
use File::Temp         ();
use Fcntl              ();
use IO::Socket::INET   ();
use IO::Socket::INET6  ();
use List::Util         qw{first};
use Net::DNS::Resolver ();
use Net::IP            ();
use Time::HiRes        ();
use Term::ANSIColor    ();


my %defaults = (
    'user'                  => $ENV{'USER'} || getpwuid($>),
    'port'                  => 22,
    'use_persistent_shell'  => 0,
    'output_prefix'         => '',
    'home'                  => File::HomeDir->my_home,
    'retry_interval'        => 6,
    'retry_max'             => 10,
    'retry_on_auth_failure' => 0,
);

our %cache;
our $disable_destructor = 0;

###################
# PRIVATE METHODS #
###################

my $die_no_trace = sub {
    my ( $full_msg, $summary ) = @_;
    $summary ||= 'FATAL';
    my $carp = $INC{'Carp/Always.pm'} ? '' : ' - Use Carp::Always for full trace.';
    die "[$summary] ${full_msg}${carp}";
};

# The bits that ssh refuses: write by group or other on ~/.ssh and its config,
# and any access by group or other on a private key.
my $writable_by_others = Fcntl::S_IWGRP() | Fcntl::S_IWOTH();
my $usable_by_others   = Fcntl::S_IRWXG() | Fcntl::S_IRWXO();

my $check_local_perms = sub {
    my ( $path, $forbidden_bits, $is_dir ) = @_;
    $is_dir //= 0;
    my @stat = stat($path);

    # Judged by the mode that stat gave, and readability by opening the thing,
    # because the access bits cannot see an ACL or a read-only mount.
    $die_no_trace->(qq{"$path" must be a directory that exists}) if $is_dir  && !( @stat && Fcntl::S_ISDIR( $stat[2] ) );
    $die_no_trace->(qq{"$path" must be a file that exists})      if !$is_dir && !( @stat && Fcntl::S_ISREG( $stat[2] ) );
    my $readable = 0;
    my $handle;
    if ($is_dir) {
        $readable = opendir( $handle, $path ) && closedir($handle);
    }
    else {
        $readable = open( $handle, '<', $path ) && close($handle);
    }
    $die_no_trace->(qq{"$path" could not be read}) if !$readable;

    my $actual_mode = Fcntl::S_IMODE( $stat[2] );
    my $bad_bits    = $actual_mode & $forbidden_bits;
    $die_no_trace->( sprintf( q{Permissions on "%s" are too open: mode is %04o, and its bits %04o are not allowed (ssh refuses any bit of %04o)}, $path, $actual_mode, $bad_bits, $forbidden_bits ) ) if $bad_bits;
    return 1;
};

sub _resolve_login_method {
    my ($opts) = @_;

    my $chosen = first { $opts->{$_} } qw{key_path password};
    $chosen //= '';
    undef $chosen          if $chosen eq 'key_path' && !$check_local_perms->( $opts->{'key_path'}, $usable_by_others );
    return $chosen         if $chosen;
    return 'SSH_AUTH_SOCK' if $ENV{'SSH_AUTH_SOCK'};
    my $fallback_path = "$opts->{'home'}/.ssh/id";
    my $key_type      = first { -s "${fallback_path}_$_" } qw{ed25519 ecdsa rsa dsa};
    $opts->{'key_path'} = "${fallback_path}_${key_type}" if defined $key_type;

    $die_no_trace->('No key_path or password specified and no active SSH agent; cannot connect') if !$opts->{'key_path'};
    $check_local_perms->( $opts->{'key_path'}, $usable_by_others )                               if $opts->{'key_path'};

    return $opts->{'key_path'};
}

sub _get_dns_record_from_hostname {
    my ( $hostname, $record_type ) = @_;
    $record_type ||= 'A';

    my $reply = Net::DNS::Resolver->new()->search( $hostname, $record_type );
    return unless $reply;
    my %addresses;
    foreach my $record ( $reply->answer() ) {
        next if $record->type() ne $record_type;
        $addresses{ $record->type() } = $record->address();
    }
    return %addresses ? \%addresses : undef;
}

# Knock on the server till it responds, or doesn't. Try both ipv4 and ipv6.
sub _ping {
    my ($opts) = @_;

    my $timeout = 30;
    my ( $ip, $r_type );
    if ( my $ip_obj = Net::IP->new( $opts->{'host'} ) ) {
        $r_type = $ip_obj->ip_is_ipv4 ? 'A' : 'AAAA';
        $ip     = $opts->{'host'};
    }
    else {
        my $host_info;
        foreach my $type (qw{A AAAA}) {
            $host_info = _get_dns_record_from_hostname( $opts->{'host'}, $type );
            last if $host_info;
        }
        $die_no_trace->("$opts->{'host'} does not resolve: DNS has no A or AAAA record for it") if !$host_info;
        ($r_type) = keys(%$host_info);
        $ip = $host_info->{$r_type};
    }

    my $start = Time::HiRes::time();

    while ( ( Time::HiRes::time() - $start ) <= $timeout ) {
        my @connect = (
            'PeerAddr' => $ip,
            'PeerPort' => $opts->{'port'},
            'Proto'    => 'tcp',
            'Timeout'  => $timeout,
        );

        # Each class is named in full, so that the use lines above can be seen
        # to use it.
        my $socket = $r_type eq 'A' ? IO::Socket::INET->new(@connect) : IO::Socket::INET6->new(@connect);
        return 1                                                                                         if $socket;
        diag( { '_opts' => $opts }, "[DEBUG] Waiting for response on $ip:$opts->{'port'} ($r_type)..." ) if $opts->{'debug'};
        Time::HiRes::sleep(0.5);    # there's no need to try more than 2 times per second
    }
    return 0;
}

# Runs the code with the destructor switched off, and puts the switch back as it
# was afterwards, also when the code dies.  That is what a local of the variable
# did, but a local on a package variable is something the profile prohibits.
sub _without_destructor {
    my ($code) = @_;

    my $was = $disable_destructor;
    $disable_destructor = 1;
    my @result;
    my $finished = eval { @result = $code->(); 1 };
    my $error    = $@;
    $disable_destructor = $was;
    die $error if !$finished;
    return wantarray ? @result : $result[0];
}

# Whether the machine on the other end is still there, which check_master alone
# cannot answer: it asks the local master process, and that stays up and happy
# when the far end has been rebuilt, rebooted or destroyed underneath it. The
# only thing that settles it is asking the far end to do something.
#
# Costs a round trip, so it belongs where a connection is being adopted rather
# than on the path of every command.
my $far_end_answers = sub {
    my ($self) = @_;

    return 0 if !$self->check_master;

    local $@;
    my $answered = eval { $self->test('true') };
    return $answered ? 1 : 0;
};

# Declared before it is assigned because it calls itself: a connection adopted
# from the environment is only found to be stale once there is an object to ask,
# and the way back from that is to start over without it.
my $init_ssh;
$init_ssh = sub {
    my ( $class, $opts ) = @_;

    # Always clear the cache if possible when we get here.
    if ( $opts->{'_cache_index'} ) {
        _without_destructor( sub { undef $cache{ $opts->{'_cache_index'} } } );
    }

    # Try not to have disallowed ENV chars. For now just transliterate . into _
    # XXX TODO This will be bad with some usernames/domains.
    # Maybe need to run host through punycode decoder, etc.?
    if ( !$opts->{'_host_sock_key'} ) {
        $opts->{'_host_sock_key'} = "NET_OPENSSH_MASTER_$opts->{'host'}_$opts->{'user'}";
        $opts->{'_host_sock_key'} =~ tr/./_/;
    }

    # Make temp dir go out of scope with this object for ctl paths, etc.
    # Leave no trace!
    $opts->{'_tmp_obj'} = File::Temp->newdir() if !$opts->{'_tmp_obj'};
    my $tmp_dir = $opts->{'_tmp_obj'}->dirname();
    diag( { '_opts' => $opts }, "Temp dir: $tmp_dir" ) if $opts->{'debug'};
    my $temp_fh;

    # Use an existing connection if possible, otherwise make one
    if ( $ENV{ $opts->{'_host_sock_key'} } && -e $ENV{ $opts->{'_host_sock_key'} } ) {
        $opts->{'external_master'} = 1;
        $opts->{'ctl_path'}        = $ENV{ $opts->{'_host_sock_key'} };
    }
    else {
        if ( !$opts->{'debug'} ) {

            # +> rather than >, because the retry loop reads this back to find
            # out what ssh said. A write-only handle answers readline with a
            # warning and undef, so the read was never going to work whatever
            # else was fixed around it.
            # It stays open on purpose: the master process writes to it for as
            # long as the connection lives, so there is no point to close it at.
            ## no critic (InputOutput::RequireBriefOpen)
            open( $temp_fh, "+>", "$tmp_dir/STDERR" ) or $die_no_trace->("Can't open $tmp_dir/STDERR for reading and writing: $!");
            $opts->{'master_stderr_fh'} = $temp_fh;
        }
        $opts->{'strict_mode'} = 0;

        # The caller's options go first, because ssh keeps the first value
        # that it reads for an option.  So a caller can check host keys.
        $opts->{'master_opts'} = [
            @{ $opts->{'_caller_master_opts'} },
            '-o' => 'StrictHostKeyChecking=no',
            '-o' => 'GSSAPIAuthentication=no',
            '-o' => 'UserKnownHostsFile=/dev/null',
            '-o' => 'ConnectTimeout=180',
            '-o' => 'TCPKeepAlive=no',
        ];
        push @{ $opts->{'master_opts'} }, '-v' if $opts->{'debug'};
        if ( $opts->{'key_path'} ) {
            push @{ $opts->{'master_opts'} }, '-o', 'IdentityAgent=none';
        }

        # Attempt to use the SSH agent if possible. This won't hurt if you use -k or -P.
        # Even if your sock doesn't work to get you in, you may want it to do something on the remote host.
        # Of course, you may want to disable this with no_agent if your system is stupidly configured
        # with lockout after 3 tries and you have 4 keys in agent.

        # Anyways, don't just kill the sock for your bash session, restore it in DESTROY
        $opts->{'_restore_auth_sock'} = delete $ENV{'SSH_AUTH_SOCK'} if $opts->{'no_agent'};
        $opts->{'forward_agent'}      = 1                            if $ENV{'SSH_AUTH_SOCK'};
    }

    my $status = 0;
    my $self;

    # What the last failed attempt said.  Each attempt fails for a reason, and
    # the reason is what tells a key that is refused from a host that is not
    # there yet, so it is said when it changes, and again when this gives up.
    my $last_said = q{};
    my $said      = sub {
        my ( $why, $attempt ) = @_;
        $why =~ s/\s+/ /g;
        $why =~ s/\A[ ]|[ ]\z//g;
        diag( { '_opts' => $opts }, "Attempt $attempt of $opts->{'retry_max'} to reach $opts->{'host'} failed: $why" ) if $why ne $last_said;
        $last_said = $why;
        return;
    };
    foreach my $attempt ( 1 .. $opts->{'retry_max'} ) {

        # Have to wait here: the `next` statements further down short-circuit
        # past the foot of the loop.
        Time::HiRes::sleep( $opts->{'retry_interval'} ) if $attempt > 1;

        local $@;
        my $up = _ping($opts);
        if ( !$up ) {
            $die_no_trace->("$opts->{'host'} is down!") if $opts->{die_on_drop};
            $last_said = "nothing answered on port " . ( $opts->{'port'} // 22 );
            diag( { '_opts' => $opts }, "Waiting for host to bring up sshd, attempt $attempt..." );
            next;
        }

        # A short name for each attempt, because a socket path holds 108 bytes.
        $opts->{'ctl_path'} = "$tmp_dir/$attempt" if !$opts->{'external_master'};

        # Now, per the POD of Net::OpenSSH, new will NEVER DIE, so just trust it.
        my @base_module_opts =
          qw{host user port password passphrase key_path gateway proxy_command batch_mode ctl_dir ctl_path ssh_cmd scp_cmd rsync_cmd remote_shell timeout kill_ssh_on_timeout strict_mode async connect master_opts default_ssh_opts forward_agent forward_X11 default_stdin_fh default_stdout_fh default_stderr_fh default_stdin_file default_stdout_file default_stderr_file master_stdout_fh master_stderr_fh master_stdout_discard master_stderr_discard expand_vars vars external_master default_encoding default_stream_encoding default_argument_encoding password_prompt login_handler master_setpgrp master_pty_force};
        my $class4super = "Net::OpenSSH::More";

        # Throw away what the last attempt's master wrote, so the checks below
        # judge this attempt rather than the one before it.
        if ($temp_fh) {
            truncate( $temp_fh, 0 );
            seek( $temp_fh, 0, Fcntl::SEEK_SET );
        }

        # Subclassing here is a bit tricky, especially *after* you have gone down more than one layer.
        # Ultimately we only ever want the constructor for Net::OpenSSH, so start there and then
        # Re-bless into subclass if that's relevant.
        # Defined, not true: a 0, such as strict_mode above, is a choice.
        $self = $class4super->SUPER::new( map { $_ => $opts->{$_} } grep { defined $opts->{$_} } @base_module_opts );
        my $ssh_error = $self->error;
        my $error     = $ssh_error;

        # What ssh said has to be in hand before anything decides to retry.
        # Net::OpenSSH sets error whenever the master will not come up, which is
        # exactly what a refused credential looks like, so reading this only
        # afterwards meant the checks below never saw a word of it.
        if ( $temp_fh && -s $temp_fh ) {
            seek( $temp_fh, 0, Fcntl::SEEK_SET );
            local $/;
            $error .= " " . ( readline($temp_fh) // q{} );
        }

        # Only these checks read the combined text.  A connection that works
        # writes to the same file -- the host key warning, at least -- so
        # deciding whether to retry on it would retry every connection ever
        # made.  That is what $ssh_error is kept separate for.
        if ( $error && !$opts->{'retry_on_auth_failure'} ) {
            $die_no_trace->("Bad password passed, will not retry SSH connection: $error.") if ( index( $error, 'bad password' ) != -1                       && $opts->{'password'} );
            $die_no_trace->("Bad key, will not retry SSH connection: $error.")             if ( index( $error, 'master process exited unexpectedly' ) != -1 && $opts->{'key_path'} );
            $die_no_trace->("Bad credentials, will not retry SSH connection: $error.")     if ( index( $error, 'Permission denied' ) != -1 );
        }

        if ( ref $self ne 'Net::OpenSSH::More' || $ssh_error ) {
            $said->( $error || 'the master connection would not start', $attempt );
            next;
        }
        bless $self, $class if ref $self ne $class;

        if ( $status = $self->check_master() ) {
            diag( { '_opts' => $opts }, "Successfully established connection to $opts->{'host'} on attempt #$attempt." ) if $attempt > 1;
            last;
        }
        $said->( 'the master connection did not answer a check', $attempt );
    }
    $die_no_trace->("Failed to establish SSH connection after $opts->{'retry_max'} attempts.  The last attempt said: $last_said.  Stopping here.") if ( !$status );

    # An adopted master is somebody else's, and all we knew when we took it was
    # that a socket file existed at that path.  That says nothing about the
    # machine at the far end, which may have gone away since whoever published
    # it last spoke to it.  Drop the stale entry and build our own instead.
    # Deleting it first is what stops this going round again: the block that
    # adopts one cannot fire with the variable gone.
    if ( $opts->{'external_master'} && !$far_end_answers->($self) ) {
        delete $ENV{ $opts->{'_host_sock_key'} };
        delete $opts->{'external_master'};
        delete $opts->{'ctl_path'};

        return _without_destructor( sub { $init_ssh->( $class, $opts ) } );
    }

    # Publish this master's socket if nobody has yet.  _host_sock_key is given a
    # value a few lines above unconditionally, so testing it here -- rather than
    # what it names in the environment -- meant this never ran once, and it
    # would have used an empty string as the variable name if it had.
    #
    # disown_master hands the master process over: Net::OpenSSH stops counting
    # it as ours, so it is not torn down with this object and outlives the
    # program that made it. That is what makes the socket worth publishing, and
    # it is also why this only happens when caching was asked for.
    if ( !$opts->{'no_cache'} && !$ENV{ $opts->{'_host_sock_key'} } ) {
        $self->{'master_pid'} = $self->disown_master();

        # Not localized, because publishing the socket to whatever this program
        # starts next is what this is for.
        ## no critic (Variables::RequireLocalizedPunctuationVars)
        $ENV{ $opts->{'_host_sock_key'} } = $self->get_ctl_path();
    }

    #Allow the user to unlink the host sock if we need to pop the cache for some reason
    $self->{'host_sock'} = $ENV{ $opts->{'_host_sock_key'} };

    return $self;
};

# Reconnects in place.  The caller holds $self and retries on it, so the new
# master has to end up inside that object: assigning to $self here rebinds only
# this sub's copy, and the retry then runs on the dead connection.
sub _reconnect {
    my ($self) = @_;

    local $@;
    my $fresh = eval { $init_ssh->( ref $self, $self->{'_opts'} ) };
    return 0 if !$fresh;

    # What belongs to the caller rather than to the connection.  The shell ran
    # over the old master, so it goes with it.
    my %kept = map { $_ => $self->{$_} } grep { exists $self->{$_} } qw{_opts file_backups};
    $self->{'persistent_shell'}->close() if $self->{'persistent_shell'};
    %$self = ( %$fresh, %kept );

    # Emptied, so that its destructor finds nothing to tear down, least of all
    # the master that $self now holds.
    %$fresh = ();
    $cache{ $self->{'_opts'}{'_cache_index'} } = $self if !$self->{'_opts'}{'no_cache'};
    return 1;
}

my $connection_check = sub {
    my ($self) = @_;
    return 1 if $self->check_master;
    return _without_destructor( sub { _reconnect($self) } );
};

# Try calling the function.
# If it fails, then call $connection_check to reconnect if needed.
#
# The goal is to avoid calling $connection_check
# unless something goes wrong since it adds about
# 450ms to each ssh command.
#
# If the control socket has gone away, call
# $connection_check ahead of time to reconnect it.
my $call_ssh_reinit_if_check_fails = sub {
    my ( $self, $func, @args ) = @_;

    $connection_check->($self) if !-S $self->{'_ctl_path'};

    local $@;
    my @ret       = eval { $self->$func(@args) };
    my $ssh_error = $@ || $self->error;
    warn "[WARN] $ssh_error" if $ssh_error;
    return @ret              if !$ssh_error;

    $connection_check->($self);
    return ( $self->$func(@args) );
};

my $trim = sub {
    my ($string) = @_;
    $string //= q{};
    $string =~ s/\A\s+//;
    $string =~ s/\s+\z//;
    return $string;
};

my $send = sub {
    my ( $self, $line_reader, @command ) = @_;

    $self->diag( "[DEBUG][$self->{'_opts'}{'host'}] EXEC " . join( " ", @command ) ) if $self->{'_opts'}{'debug'};

    my ( $pty, $err, $pid ) = $call_ssh_reinit_if_check_fails->( $self, 'open3pty', @command );
    $die_no_trace->("Net::OpenSSH::open3pty failed: $err") if ( !defined $pid || $self->error() );

    $self->{'_out'} = "";
    $line_reader = sub {
        my ( $self, $out, $stash_param ) = @_;
        $out =~ s/[\r\n]{1,2}\z//;
        $self->{$stash_param} .= "$out\n";
        return;
      }
      if ref $line_reader ne 'CODE';

    # TODO make this async so you can stream STDERR *in order*
    # with STDOUT as well
    # That said, most only care about error if command fails, so...
    my $out;
    $line_reader->( $self, $out, '_out' ) while $out = $pty->getline;
    $pty->close;

    # only populate error if there's an error #
    $self->{'_err'} = '';
    $line_reader->( $self, $out, '_err' ) while $out = $err->getline;
    $err->close;

    waitpid( $pid, 0 );
    return $? >> 8;
};

my $TERMINATOR          = "\r\n";
my $send_persistent_cmd = sub {
    my ( $self, $command, $uuid ) = @_;

    $uuid //= Data::UUID->new()->create_str();
    $command = join( ' ', @$command );
    my $actual_cmd = "UUID='$uuid'; echo \"BEGIN \$UUID\"; $command; echo \"___\$?___\"; echo; echo \"EOF \$UUID\"";
    $self->diag("[DEBUG][$self->{'_opts'}{'host'}] EXEC $actual_cmd") if $self->{'_opts'}{'debug'};

    #Use command on bash to ignore stuff like aliases so that we have a minimum level of PEBKAC errors due to aliasing cp to cp -i, etc.
    $self->{'expect'}->print("${actual_cmd}${TERMINATOR}");

    # Rather than take the approach of cPanel, which commands then polls async,
    # it is more straightforward to echo unique strings before and after the command.
    # This made getting the return code somewhat more complicated, as you can see below.
    # That said, it also makes you not have to worry about doing things asynchronously.
    $self->{'expect'}->expect( $self->{'_opts'}{'expect_timeout'}, '-re', qr/BEGIN[ ]$uuid/m );
    $self->{'expect'}->expect( $self->{'_opts'}{'expect_timeout'}, '-re', qr/EOF[ ]$uuid/m );     # If nothing is printed in timeout, give up

    # Get the actual output, remove terminal grunk
    my $message = $trim->( $self->{'expect'}->before() );
    $message =~ s/[\r\n]{1,2}\z//;                                                                # Remove 'secret newline' control chars
    $message =~ s/\x{d}//g;                                                                       # More control chars
    $message = Term::ANSIColor::colorstrip($message);                                             # Strip colors

    # Find the exit code
    my ($code) = $message =~ m/___(\d*)___\z/;
    unless ( defined $code ) {

        # Tell the user if they've made a boo-boo
        my $possible_err = $trim->( $self->{'expect'}->before() );
        $possible_err =~ s/\s//g;
        $die_no_trace->("Runaway multi-line string detected.  Please adjust the command passed.") if index( $possible_err, '>' ) != -1;

        $die_no_trace->(
            "Could not determine exit code!
            It timed out (went $self->{'_opts'}{'expect_timeout'}s without printing anything).
            Run command outside of the persistent terminal please."
        );
    }
    $message =~ s/___(\d*)___\z//;

    return ( $message, $code );
};

sub _do_persistent_command {
    my ( $self, $command, $no_stderr ) = @_;

    if ( !$self->{'persistent_shell'} ) {
        my ( $pty, $pid ) = $call_ssh_reinit_if_check_fails->( $self, 'open2pty', $self->{'_remote_shell'} );
        die "Got no pty back from open2pty: " . $self->error if !$pty;

        # You might think that the below settings are important.
        # In most cases, they are not.
        $pty->set_raw();
        $pty->stty(qw{raw icrnl -echo});
        $pty->slave->stty(qw{raw icrnl -echo});

        #Hook in expect
        $self->diag("[DEBUG][$self->{'_opts'}{'host'}] INIT expect on for PTY with pid $pid") if $self->{'_opts'}{'debug'};
        $self->{'expect'} = Expect->init($pty);
        $self->{'expect'}->restart_timeout_upon_receive(1);    #Logabandon by default

        # XXX WARNING bashisms. That said, I'm not sure how to better do this yet portably.
        my $expect_env_cmd = "export PS1=''; export TERM='dumb'; unset HISTFILE; export FOE='configured'; stty raw icrnl -echo; unalias -a; echo \"EOF=\$FOE\"";
        $self->diag("[DEBUG][$self->{'_opts'}{'host'}] EXEC $expect_env_cmd") if $self->{'_opts'}{'debug'};
        $self->{'expect'}->print("${expect_env_cmd}${TERMINATOR}");
        $self->{'expect'}->expect( $self->{'_opts'}{'expect_timeout'}, '-re', qr/EOF=configured/ );
        $self->{'expect'}->clear_accum();

        #cache
        $self->{'persistent_shell'} = $pty;
        $self->{'persistent_pid'}   = $pid;
    }

    #execute the command
    my $uuid = Data::UUID->new()->create_str();
    push @$command, '2>', "/tmp/stderr_$uuid.out" unless $no_stderr;
    my ( $oot, $code ) = $send_persistent_cmd->( $self, $command, $uuid );
    $self->{'_out'} = $oot;

    unless ($no_stderr) {

        #Grab stderr
        ( $self->{'_err'} ) = $send_persistent_cmd->( $self, [ '/usr/bin/cat', "/tmp/stderr_$uuid.out" ] );

        #Clean up
        $send_persistent_cmd->( $self, [ '/usr/bin/rm', '-f', "/tmp/stderr_$uuid.out" ] );
    }

    return int($code);
}

#######################
# END PRIVATE METHODS #
#######################


sub new {
    my ( $class, %opts ) = @_;
    $opts{'host'} = '127.0.0.1' if !$opts{'host'} || $opts{'host'} eq 'localhost';
    $opts{'remote_shell'} ||= 'bash';    # prevent stupid defaults
    $opts{'expect_timeout'} //= 30;      # If your program goes over 30s without printing...

    # Set defaults, check if we can return early
    %opts = ( %defaults, %opts );

    # Kept apart, because each attempt to connect builds master_opts again.
    $opts{'_caller_master_opts'} = delete( $opts{'master_opts'} ) // [];
    $opts{'_cache_index'}        = "$opts{'user'}_$opts{'host'}_$opts{'port'}";

    # A cached object is only worth having if it still reaches the machine it
    # was built for. Rebuild a host at the same address -- which is an ordinary
    # thing to do to a VM -- and the cached object here is pointed at something
    # that no longer exists, while its local master sits there looking healthy.
    # Handing that back means the caller's first command dies on a broken pipe
    # rather than the login failing, which is a long way from the cause.
    if ( !$opts{'no_cache'} && $cache{ $opts{'_cache_index'} } ) {
        my $cached = $cache{ $opts{'_cache_index'} };
        return $cached if $far_end_answers->($cached);

        _without_destructor( sub { delete $cache{ $opts{'_cache_index'} } } );
    }

    # Figure out how we're gonna login
    $opts{'_login_method'} = _resolve_login_method( \%opts );

    # check permissions on base files if we got here
    $check_local_perms->( "$opts{'home'}/.ssh", $writable_by_others, 1 ) if -e "$opts{'home'}/.ssh";
    $check_local_perms->( "$opts{'home'}/.ssh/config", $writable_by_others ) if -e "$opts{'home'}/.ssh/config";

    # Make the connection
    my $self = $init_ssh->( $class, \%opts );
    $cache{ $opts{'_cache_index'} } = $self unless $opts{'no_cache'};

    # Stash opts for later
    $self->{'_opts'} = \%opts;

    # Start with no persistent shell, so that the first command makes one.
    $self->{'persistent_shell'}->close() if $self->{'persistent_shell'};
    undef $self->{'persistent_shell'};

    return $self;
}


sub use_persistent_shell {
    my ( $self, $use_shell ) = @_;
    return $self->{'_opts'}{'use_persistent_shell'} if !defined($use_shell);
    return $self->{'_opts'}{'use_persistent_shell'} = $use_shell;
}


sub copy {
    die "Unimplemented, use a subclass of this perhaps?";
}


sub backup_files {
    my ( $self, @files ) = @_;

    # For each file passed in
    foreach my $file (@files) {

        # If the file hasn't already been backed up
        if ( !defined $self->{'file_backups'}{$file} ) {

            # and the file exists
            if ( $self->sftp->test_e($file) ) {

                # then back it up
                $self->{'file_backups'}{$file} = int( Time::HiRes::time() );
                my $bkup = $file . '.' . $self->{'file_backups'}{$file};
                $self->diag("[INFO] Backing up '$file' to '$bkup'");
                $self->copy( $file, $bkup );    # XXX Probably not that portable, maybe move to Linux.pm somehow?

                # otherwise if the file to be backed up doesn't exist
            }
            else {
                # then just note that a file may need to be deleted later
                $self->{'file_backups'}{$file} = '';
            }
        }
    }
    return;
}


sub restore_files {
    my ( $self, @files ) = @_;

    # If no files were passed in then grab all files that have been backed up
    @files = keys( %{ $self->{'file_backups'} } ) if !@files;

    # foreach file
    foreach my $file (@files) {

        # that has been marked as modified
        if ( defined $self->{'file_backups'}{$file} ) {

            # if a backup exists
            if ( $self->{'file_backups'}{$file} ) {

                # then restore the backup
                my $bkup = $file . '.' . $self->{'file_backups'}{$file};
                if ( $self->sftp->test_e($bkup) ) {
                    $self->diag("[INFO] Restoring backup '$file' from '$bkup'");
                    $self->sftp->rename( $bkup, $file, 'overwrite' => 1 );
                }

                # otherwise no backup exists we just need to delete the modified file
            }
            else {
                $self->diag("[INFO] Deleting '$file' to restore system state (beforehand the file didn't exist)");
                $self->sftp->remove($file);
            }
        }
        delete $self->{'file_backups'}{$file};
    }
    return;
}


sub DESTROY {
    my ($self) = @_;
    return if !$self->{'_perl_pid'} || $$ != $self->{'_perl_pid'} || $disable_destructor;
    $self->restore_files();

    # Not localized: this puts back what new took out of the environment.
    ## no critic (Variables::RequireLocalizedPunctuationVars)
    $ENV{'SSH_AUTH_SOCK'} = $self->{'_opts'}{'_restore_auth_sock'} if $self->{'_opts'}{'_restore_auth_sock'};
    $self->{'persistent_shell'}->close()                           if $self->{'persistent_shell'};

    return $self->SUPER::DESTROY();
}


sub diag {
    my ( $self, @msgs ) = @_;
    print {*STDOUT} "$self->{'_opts'}{'output_prefix'}$_\n" for @msgs;
    return;
}


sub cmd {
    my ( $self, @args ) = @_;
    my $opts    = ref $args[0] eq 'HASH' ? shift @args : {};
    my @command = @args;

    $die_no_trace->( 'No command specified', 'PEBCAK' ) if !@command;

    my $ret;
    $opts->{'use_persistent_shell'} = $self->{'_opts'}{'use_persistent_shell'} if !exists $opts->{'use_persistent_shell'};
    if ( $opts->{'use_persistent_shell'} ) {
        $ret = _do_persistent_command( $self, \@command, $opts->{'no_stderr'} );
    }
    else {
        $ret = $send->( $self, undef, @command );
    }
    chomp( my $out = $self->{'_out'} );
    my $err = $self->error || '';

    $self->{'last_exit_code'} = $ret;
    return ( $out, $err, $ret );
}


sub cmd_exit_code {
    my ( $self, @args ) = @_;
    return ( $self->cmd(@args) )[2];
}


sub sftp {
    my ($self) = @_;

    unless ( defined $self->{'_sftp'} ) {
        $self->{'_sftp'} = $self->SUPER::sftp();
        die 'Unable to establish SFTP connection to remote host: ' . $self->error() unless defined $self->{'_sftp'};
    }
    return $self->{'_sftp'};
}


sub write {    ## no critic (Subroutines::ProhibitBuiltinHomonyms, Subroutines::ProhibitManyArgs)
    my ( $self, $file, $content, $mode, $owner, $group ) = @_;

    die '[PARAMETER] No file specified'          if !defined $file;
    die '[PARAMETER] File content not specified' if !defined $content;

    my %opts;
    $opts{'perm'} = $mode if $mode;
    my $ret = $self->sftp()->put_content( $content, $file, %opts );
    warn "[WARN] Write failed: " . $self->sftp()->error() if !$ret;

    if ( defined $owner || defined $group ) {
        $owner //= $self->{'_opts'}{'user'};
        $group //= $owner;

        # SFTP's chown takes only numeric ids, so a name needs the remote's own lookup.
        # Not the persistent shell, because it joins the arguments without quoting them.
        my ( $out, $err, $code ) = $self->cmd( { 'use_persistent_shell' => 0 }, 'chown', '--', "$owner:$group", $file );
        $ret = $code == 0;
        warn "[WARN] Couldn't chown $file: " . ( $out || $err || "chown exited $code" ) if !$ret;
    }

    return $ret;
}


sub eval_full {
    my ( $self, %options ) = @_;
    my $code = $options{code};
    my $args = $options{args} // [];
    my $exe  = $options{exe} || '/usr/bin/perl';

    # Storable, not JSON: a coderef has to cross over, and only Storable can
    # deparse and recreate one.
    require Storable;    ## no critic (PreferredModules)
                         # Only this line names the variable, and a warning is fatal here.
    no warnings 'once';
    local $Storable::Deparse = 1;

    my ( $in_fh, $out_fh, undef, $pid ) = $call_ssh_reinit_if_check_fails->(
        $self,
        'open_ex',
        { stdin_pipe => 1, stdout_pipe => 1, stderr_to_stdout => 1 },
        q{export PERLCODE='use Storable;$Storable::Eval=1;my $input;while ($input .= <STDIN>) { if ($input =~ /\d+START_STORABLE(.*)STOP_STORABLE\d+/) { my @result = eval { my $in_hr = Storable::thaw(pack("H*", $1)); if ( ref $in_hr->{code} ) { return $in_hr->{wantarray} ? $in_hr->{code}->(@{$in_hr->{args}}) : scalar $in_hr->{code}->(@{$in_hr->{args}});} return $in_hr->{wantarray} ? eval $in_hr->{code} : scalar eval $in_hr->{code};};  print $$ . "START_STORABLE" . unpack("H*", Storable::freeze( { data => \@result, error => "$@" })) . "STOP_STORABLE" . $$ . "\n";exit;}}'; }
          . $exe
          . q{ -e "$PERLCODE";}
    );

    die "Failed to connect: $!" unless ($pid);
    print {$in_fh} $$ . "START_STORABLE" . unpack( "H*", Storable::freeze( { code => $code, args => $args, wantarray => wantarray() } ) ) . "STOP_STORABLE" . $$ . "\n";
    close($in_fh) or die "Failed to close the input of the remote perl: $!";

    my $output = '';
    while ( $out_fh->sysread( $output, 4096, length($output) ) > 0 ) {
        1;
    }
    close($out_fh) or die "Failed to close the output of the remote perl: $!";
    waitpid( $pid, 0 );

    my $result = { error => "Unable to deserialize output from remote_eval: $output" };
    if ( $output =~ /\d+START_STORABLE(.*)STOP_STORABLE\d+/ ) {
        $result = Storable::thaw( pack( "H*", $1 ) );
    }

    die $result->{error} if ( $result->{error} );

    return wantarray ? @{ $result->{data} } : $result->{data}[0];
}


sub cmd_stream {
    my ( $self, @cmd ) = @_;
    return $send->(
        $self,
        sub {
            my ( $self, $out, $stash_param ) = @_;
            $out =~ s/[\r\n]{1,2}\z//;
            $self->diag($out);
            $self->{$stash_param} .= "$out\n";

            return;
        },
        @cmd
    );
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::OpenSSH::More - A subclass of Net::OpenSSH with many useful features

=head1 VERSION

version 1.08

=head1 SYNOPSIS

    use Net::OpenSSH::More;
    my $ssh = Net::OpenSSH::More->new(
        'host'     => 'some.host.test',
        'port'     => 69420,
        'user'     => 'azurediamond',
        'password' => 'hunter2',
    );
    ...

=head1 DESCRIPTION

A subclass of Net::OpenSSH that contains many methods that were
otherwise left "as an exercise to the reader" in the parent module.

Highlights:

=over 4

=item

Persistent terminal via expect for very fast execution, less forking.

=item

Usage of File::Temp and auto-cleanup to prevent lingering ctl_path cruft.

=item

Ability to manipulate incoming text while streaming the output of commands.

=item

Run perl subroutine refs you write locally but execute remotely.

=item

Many shortcut methods for common system administration tasks

=item

Registration method for commands to run upon DESTROY/before disconnect.

=item

Automatic reconnection ability upon connection loss

=back

=head1 NAME

Net::OpenSSH::More

=head1 METHODS

=head2 new

Instantiate the object, establish the connection. Note here that I'm not allowing
a connection string like the parent module, and instead exploding these out into
opts to pass to the constructor. This is because we want to index certain things
under the hood by user, etc. and I *do not* want to use a regexp to pick out
your username, host, port, etc. when this problem is solved much more easily
by forcing that separation on the caller's end.

ACCEPTS:

=over 4

=item

%opts - <HASH> A hash of key value pairs corresponding to the what you would normally pass in to Net::OpenSSH,
along with the following keys:

=over 4

=item

use_persistent_shell - Whether or not to setup Expect to watch a persistent TTY. Less stable, but faster.

=item

expect_timeout - When the above is active, how long should we wait before your program prints something
before bailing out?

=item

no_agent - Pass in a truthy value to disable the SSH agent. By default the agent is enabled.

=item

die_on_drop - If, for some reason, the connection drops, just die instead of attempting reconnection.

=item

output_prefix - If given, is what we will tack onto the beginning of any output via diag method.
useful for streaming output to say, a TAP consumer (test) via passing in '# ' as prefix.

=item

debug - Pass in a truthy value to enable certain diag statements I've added in the module and pass -v to ssh.

=item

home - STRING corresponding to an absolute path to something that "looks like" a homedir. Defaults to the user's homedir.
useful in cases where you say, want to load SSH keys from a different path without changing assumptions about where
keys exist in a homedir on your average OpenSSH using system.

=item

no_cache - Pass in a truthy value to disable caching the connection and object, indexed by host string.
useful if for some reason you need many separate connections to test something. Make sure your MAX_SESSIONS is set sanely
in sshd_config if you use this extensively.

Two things about that cache are worth knowing. Asking for the same user, host and
port hands you back the object somebody else got, rather than a new connection.
And a machine can be rebuilt or rebooted at an address between one call and the
next, so a cached object is checked against its far end before you get it, and
quietly replaced if the machine it was built for is no longer answering.

Leaving the cache on also publishes this connection's control socket into the
environment as NET_OPENSSH_MASTER_<host>_<user>, so that anything this program
starts reuses the connection rather than opening one of its own. Sharing a master
is the point of the arrangement rather than a consequence of it: against a host
you are about to run thousands of ssh-based tests on, a connection per test costs
a handshake, a key exchange and an authentication per test, and puts enough of
them in flight at once to run sshd out of the session limit the paragraph above
warns about. Shared, every connection after the first is a channel on the one
already open.

That is what disowning the master buys, and why it outlives the object that
opened it: the things reusing the socket outlive that object too. Nothing reaps
it for you afterwards, so pass no_cache when what you want is a connection that
goes away with the program.

=item

retry_interval - In the case that sshd is not up on the remote host, how long to wait while before reattempting connection.
defaults to 6s. We retry $RETRY_MAX times, so this means waiting a little over a minute for SSH to come up by default.
your situation requires longer intervals, pass in something longer.

=item

retry_max - Number of times to retry when a connection fails. Defaults to 10.

=item

retry_on_auth_failure - Pass in a truthy value to retry when the far end refuses
the credential, rather than giving up on the first refusal. Off by default,
which is what you want nearly always: ssh offers every key in your agent on each
attempt, so retrying a refusal presents the far end with retry_max failures
times however many keys you are carrying, and a host running fail2ban or cPHulkd
will ban you for it. Turn it on when a refusal is expected to be temporary --
waiting for a machine that is still being built, whose authorized_keys is
written well after sshd starts answering -- and lower retry_max, or pass
no_agent, if that machine is also likely to be counting.

=item

master_opts - An ARRAYREF of options for the ssh of the master, as Net::OpenSSH
takes them.  They go before the options of this module, and ssh keeps the first
value that it reads for an option.  So they win.  By default this module checks
no host key.  To check host keys against a file of known hosts, pass this:

    master_opts => [
        -o => 'StrictHostKeyChecking=yes',
        -o => "UserKnownHostsFile=$known_hosts",
    ],

They apply only to a master that this object starts.  A connection from the
cache, or a master that the environment names, keeps the options that it was
opened with.  So pass no_cache with them, and do not set
NET_OPENSSH_MASTER_<host>_<user>.

=back

=back

RETURNS a Net::OpenSSH::More object.

    my $ssh = Net::OpenSSH::More->new( host => 'host.test', user => 'tester', retry_max => 3 );

=head3 A note on Authentication order

We attempt to authenticate using the following details, and in this order:
1) Use supplied key_path.
2) Use supplied password.
3) Use existing SSH agent (SSH_AUTH_SOCK environment variable)
4) Use keys that may exist in $HOME/.ssh - id_ed25519, id_ecdsa, id_rsa and id_dsa (in that order).

If all methods therein fail, we will die, as nothing will likely work at that point.
It is important to be aware of this if your remove host has something like fail2ban or cPHulkd
enabled which monitors and blocks access based on failed login attempts. If this is you,
ensure that you have not configured things in a way as to accidentally lock yourself out
of the remote host just because you mistyped a connection detail in the constructor.

=head3 A note on file permissions

Before it connects, new() checks the permissions of the files that ssh will read.
It uses the same rule as ssh, so a mode that ssh accepts is accepted here too.
It dies, and names the file, its mode and the bits that are not allowed, if:

1) The .ssh directory in the home directory can be written by the group or by others (mode & 022).
2) The .ssh/config file can be written by the group or by others (mode & 022).
3) The private key can be read, written or run by the group or by others (mode & 077).

So a .ssh directory of 0700, 0710, 0750 or 0755 is accepted, and so is a config of 0644.
A key must be 0600, 0400 or stricter.

=head2 use_persistent_shell($use_shell)

Pass "defined but falsy/truthy" to this to enable using the persistent shell or deactivate its' use.

=over 4

=item use_shell - Bool - optional: true to use the persistent shell, false not to

=back

Returns Bool: the value you just set, or the value it last had if C<use_shell> is not defined.

    $ssh->use_persistent_shell(0);

=head2 copy($source, $dest)

Copies $SOURCE file on the remote machine to $DEST on the remote machine.
If you want to sync/copy files from remote to local or vice/versa, use
the sftp accessor (Net::SFTP::Foreign) instead.

=over 4

=item source - Str - the path of the file to copy, on the remote machine

=item dest - Str - the path of the copy, on the remote machine

=back

Dies in this module, as this varies on different platforms (GNU/LINUX, Windows, etc.)
A subclass such as L<Net::OpenSSH::More::Linux> implements it.

    $ssh->copy( '/etc/hosts', '/etc/hosts.orig' );

=head2 backup_files(@files)

Backs up files which you wish to later restore to their original state. If the file does
not currently exist then the method will still store a reference for later file deletion.
This may seem strange at first, but think of it in the context of preserving 'state' before
a test or scripted action is run. If no file existed prior to action, the way to restore
that state would be to delete the added file(s).

NOTE: Since copying files on the remote system to another location on the remote system
is in fact not something implemented by Net::SFTP::Foreign, this is necessarily going
to be a "non-portable" method -- use the Linux.pm subclass of this if you want to be able
to actually backup files without dying, or subclass your own for Windows, however they
choose to implement `copy` with their newfangled(?) SSH daemon.

=over 4

=item @files - Str - the path of each file to back up

=back

Returns nothing.  Dies when the SFTP connection cannot be made, and, in this
module, when a file exists, because C<copy> dies here.

    my $file = '/path/to/file.txt';
    $ssh->backup_files($file);

    my @files = ( '/path/to/file.txt', '/path/to/file2.txt' );
    $ssh->backup_files(@files);

=head2 restore_files(@files)

Restores specific file(s) backed up using backup_files(), or all the backup files if none
are specified, to their previous state.

If the file in question DID NOT exist when backup_files was last invoked for the file,
then the file will instead be deleted, as that was the state of the file previous to
actions taken in your test or script.

=over 4

=item @files - Str - optional: the path of each file to restore, or every file that was backed up when there is none

=back

Returns nothing.  Dies when the SFTP connection cannot be made.

    my $file = '/path/to/file.txt';
    $ssh->backup_files($file);
    $ssh->restore_files();

=head2 DESTROY

Noted in POD only because of some behavior differences between the
parent module and this. The following actions are taken *before*
the parent's destructor kicks in:
* Return early if you aren't the PID which created the object.
* Restore any files backed up with backup_files earlier.

=head2 diag(@msgs)

Print a diagnostic message to STDOUT.
Optionally prefixed by what you passed in as $opts{'output_prefix'} in the constructor.
I use this in several places when $opts{'debug'} is passed to the constructor.

=over 4

=item @msgs - Str - each message, which gets a line of its own

=back

Returns nothing.

    $ssh->diag('Connected');

=head2 cmd

Execute specified command via SSH. If first arg is HASHREF, then it uses that as options.
Command is specified as a LIST, as that's the easiest way to ensure escaping is done correctly.

$opts HASHREF:
C<no_stderr> - Boolean - Whether or not to discard STDERR.
C<use_operistent_shell> - Boolean - Whether or not to use the persistent shell.

C<command> - LIST of components combined together to make a shell command.

Returns a list of Str or Int: STDOUT, STDERR, and the exit code of the command.

    my ($out,$err,$ret) = $ssh->cmd(qw{ip addr show});

If use_persistent_shell was truthy in the constructor (or you override via opts HR),
then commands are executed in a persistent Expect session to cut down on forks,
and in general be more efficient.

However, some things can hang this up.
A heredoc or a string that does not end, for instance.
Also, long running commands that emit no output will time out.
Also, be careful with changing directory;
this can cause unexpected side-effects in your code.
Changing shell with chsh will also be ignored;
the persistent shell is what you started with no matter what.
In those cases, use_persistent_shell should be called to disable that before calling this.
Also note that persistent mode basically *requires* you to use bash.
I am not yet aware of how to make this better yet.

If the 'debug' opt to the constructor is set, every command executed hereby will be printed.

If no_stderr is passed, stderr will not be gathered (it takes writing/reading to a file, which is additional time cost).

BUGS:

In no_persist mode, stderr and stdout are merged, making the $err parameter returned less than useful.

=head2 cmd_exit_code(@args)

Same thing as cmd but only returns the exit code.

=over 4

=item @args - the arguments of C<cmd>: an optional HASHREF of options, and the command

=back

Returns Int, the exit code of the command.  Dies when no command is given, as C<cmd> does.

    my $code = $ssh->cmd_exit_code(qw{test -d /tmp});

=head2 sftp

The L<Net::SFTP::Foreign> object of the connection.  It is made on the first
call, and the same object is returned after that.

Returns a Net::SFTP::Foreign object.  Dies when the SFTP connection cannot be
made, with the error of the connection.

    my $content = $ssh->sftp->get_content('/etc/hostname');

=head2 write($file, $content, $mode, $owner, $group)

Write a file.

=over 4

=item file - Str - the absolute path of the file

=item content - Str - what to write to the file

=item mode - Str - optional: the mode of the file

=item owner - Str - optional: the owner of the file, as a name or a number.  Defaults to the user you connected as, when C<group> is given.

=item group - Str - optional: the group of the file, as a name or a number.  Defaults to C<owner>.

=back

The file is written over SFTP.  When C<owner> or C<group> is given, the
remote C<chown> command then changes the owner and the group of the file.
This command runs outside the persistent shell.

Returns true when the last step succeeded: the chown when C<owner> or
C<group> is given, and the write when they are not.
Warns when the write or the chown fails, and says why.  Dies when C<file> or
C<content> is not defined, or when the SFTP connection cannot be made.

    $ssh->write($filename,$content,'600','root');

=head2 eval_full(%options)

Run Perl code on the remote system and return the results.
interpreter defaults to /usr/bin/perl.

B<Input>

Input options are supplied as a hash with the following keys:

    code - A coderef or string to execute on the remote system.
    args - An optional arrayref of arguments to the code.
    exe  - Path to perl executable. Optional.

B<Output>

The output from eval_full() is based on the return value of the input
coderef. Return context is preserved for the coderef.

Returns a list of Any: what the code returns in list context, and the first value in
scalar context.

All error states will generate exceptions: it dies when the remote perl cannot
be started or its pipes cannot be closed, and with the error of the code when
the code dies.

B<Caveats>

A coderef supplied to this function will be serialized by B::Deparse
and recreated on the remote server. This method of moving the code does
not support closing over variables, and any needed modules must
be loaded inside the coderef with C<require>.

B<Example>

    my $greeting_message = $ssh->eval_full( code => sub { return "Hello $_[0]";}, args => [$name] );

=head2 cmd_stream(@cmd)

Pretty much the same as running cmd() with one important caveat --
all output is formatted with the configured prefix and *streams* to STDOUT.
Useful for remote test harness building.

=over 4

=item @cmd - Str - the components of the command

=back

Returns Int, the exit code of the command, as in this context that should be all you care about.

    my $code = $ssh->cmd_stream(qw{prove -lv t/});

You may be asking, "well then why not use system?" That does not support
the prefixing I'm doing here. Essentially we provide a custom line reader
to 'send' which sends the output to STDOUT via 'diag' as well as doing
the "default" behavior (append the line to the relevant output vars).

NOTE: This uses send() exclusively, and will never invoke the persistent shell,
so if you want that, don't use this.

=head1 SPECIAL THANKS

cPanel, L.L.C. - in particularly the QA department (which the authors once were in).
Many of the ideas for this module originated out of lessons learned from our time
writing a ssh based remote test suite for testing cPanel & WHM.

Chris Eades - For the original module this evolved from at cPanel over the years.

bdraco (Nick Koston) - For optimization ideas and the general process needed for expect & persistent shell.

J.D. Lightsey - For the somewhat crazy looking but nonetheless very useful eval_full subroutine used
to execute subroutine references from the orchestrating server on the remote host's perl.

Brian M. Carlson - For the highly useful sftp shortcut method that caches Net::SFTP::Foreign.

Rikus Goodell - For shell escaping expertise

=head1 IN MEMORY OF

Paul Trost
Dan Stewart

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<Net::OpenSSH|Net::OpenSSH>

=item *

L<Net::OpenSSH::More::Linux|Net::OpenSSH::More::Linux>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-Net-Openssh-More/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <teodesian@gmail.com>

=back

=head1 CONTRIBUTORS

=for stopwords Andy Baugh Troglodyne LLC Crash test Dummy L.L.C. LLM Bot

=over 4

=item *

Andy Baugh <andy@troglodyne.net>

=item *

Troglodyne LLC Crash test Dummy <trogbot@troglodyne.net>

=item *

Troglodyne L.L.C. LLM Bot <morpheus@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2024 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut

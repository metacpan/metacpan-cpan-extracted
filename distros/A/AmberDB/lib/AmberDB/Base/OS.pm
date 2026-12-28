package AmberDB::Base::OS;

use 5.016;
use warnings;
use Carp qw(croak);
use Errno qw(EINTR EAGAIN EWOULDBLOCK EPERM EACCES EEXIST EXDEV EISDIR EINVAL);
use Fcntl qw(:DEFAULT :flock);
use File::Spec ();
use IO::Handle;
use POSIX ();
use Scalar::Util qw(blessed);
use Time::HiRes ();

our $VERSION = '5.26.8';
my  $CREATED = '2026-12-12';

use constant {
    IS_WIN32 => ( $^O eq 'MSWin32' ) ? 1 : 0,
    IS_MSYS  => ( $^O =~ /\A(?:cygwin|msys)\z/i ) ? 1 : 0,
};

use constant {
    IS_WIN_SHELL => ( IS_WIN32 || IS_MSYS ) ? 1 : 0,
    IS_UNIX      => ( !IS_WIN32 && !IS_MSYS ) ? 1 : 0,
};

sub _arg0 {
    if ( @_ && defined $_[0] ) {
        if ( blessed( $_[0] ) ) {
            shift @_ if $_[0]->isa(__PACKAGE__);
        }
        elsif ( !ref( $_[0] ) && ( $_[0] eq __PACKAGE__ || $_[0] eq 'AmberDB' ) ) {
            shift @_;
        }
    }
    return @_;
}

# ============================================================================
# PLATFORM DETECTION
# ============================================================================

sub os_is_win32     { return IS_WIN32 }
sub os_is_msys      { return IS_MSYS }
sub os_is_win_shell { return IS_WIN_SHELL }
sub os_is_unix      { return IS_UNIX }

sub os_platform {
    return 'windows' if IS_WIN32 || IS_MSYS;
    return 'macos'   if $^O eq 'darwin';
    return 'linux';
}

# ============================================================================
# FILESYSTEM DURABILITY
# ============================================================================

sub os_sync_handle {
    my ($fh) = _arg0(@_);
    return 0 unless $fh;
    defined( $fh->flush() ) or return 0;
    my $ok = eval { IO::Handle::sync($fh) };
    if ( !defined $ok && IS_WIN32 ) {
        return 1 if $! == EINVAL || ( defined(&Errno::ENOTSUP) && $! == Errno::ENOTSUP() ) || $@ =~ /not implemented|unimplemented/i;
        return 1;
    }
    return defined($ok) ? 1 : 0;
}

sub os_sync_dir {
    my ($dir) = _arg0(@_);
    return 0 unless defined $dir && length $dir && -d $dir;

    my $dfh;
    if ( !sysopen( $dfh, $dir, O_RDONLY ) ) {
        return 1 if IS_WIN32 && ( $! == EACCES || $! == EISDIR );
        return 0;
    }

    my $ok  = 1;
    my $res = eval { IO::Handle::sync($dfh) };
    if ( !defined $res ) {
        $ok = 0 unless ( $! == EINVAL || ( defined(&Errno::ENOTSUP) && $! == Errno::ENOTSUP() ) );
    }
    close($dfh) or $ok = 0;
    return $ok;
}

sub os_atomic_rename {
    my ( $src, $dst ) = _arg0(@_);
    return 0 unless defined $src && length($src) && defined $dst && length($dst);

    my $retries  = IS_WIN_SHELL ? 5 : 0;
    my $last_err = 0;

    for my $attempt ( 0 .. $retries ) {
        return 1 if rename( $src, $dst );
        $last_err = 0 + $!;
        last if $last_err == EXDEV;
        last unless IS_WIN_SHELL && $attempt < $retries;
        my $ext = 0 + $^E;
        last unless $last_err == EACCES || $last_err == EEXIST || $last_err == EPERM || $ext == 5 || $ext == 32;
        Time::HiRes::sleep(0.02);
    }

    $! = $last_err if $last_err;
    return 0;
}

# ============================================================================
# PID LOCKS & PROCESS CONTROL
# ============================================================================

sub _set_cloexec {
    my ($fh) = @_;
    return 0 if IS_WIN32 || !$fh;
    my $flags = fcntl( $fh, Fcntl::F_GETFD(), 0 );
    return 0 unless defined $flags;
    my $res = fcntl( $fh, Fcntl::F_SETFD(), $flags | Fcntl::FD_CLOEXEC() );
    return defined($res) ? 1 : 0;
}

sub _write_all {
    my ( $fh, $buf ) = @_;
    my $off = 0;
    my $len = length($buf);
    while ( $off < $len ) {
        my $w = syswrite( $fh, $buf, $len - $off, $off );
        if ( !defined $w ) {
            next if $! == EINTR;
            return 0;
        }
        return 0 if $w == 0;
        $off += $w;
    }
    return 1;
}

sub os_acquire_pid_lock {
    my ( $path, $label ) = _arg0(@_);
    return unless defined $path && length $path;
    $label //= 'AmberDB';

    my $abs_path = File::Spec->rel2abs($path);
    my ( $fh, @st );

    for my $attempt ( 0 .. 4 ) {
        sysopen( $fh, $abs_path, O_RDWR | O_CREAT, 0644 )
          or croak "Cannot open pid_file '$abs_path': $!";

        if ( !flock( $fh, LOCK_EX | LOCK_NB ) ) {
            my $err  = 0 + $!;
            my $ext  = IS_WIN32 ? ( 0 + $^E ) : 0;
            my $busy = ( $err == EAGAIN || $err == EWOULDBLOCK || ( IS_WIN32 && ( $err == EACCES || $ext == 33 ) ) );
            my $existing = '';
            if ($busy) {
                eval {
                    seek( $fh, 0, 0 );
                    $existing = do { local $/; <$fh> } // '';
                    chomp($existing);
                };
            }
            close $fh;
            if ($busy) {
                croak "$label already running (pid_file '$abs_path' locked"
                  . ( length($existing) ? " by pid $existing" : '' ) . ')';
            }
            $! = $err;
            croak "Cannot lock pid_file '$abs_path': $!";
        }

        @st = stat($fh);
        last if IS_WIN32;
        my @st_path = stat($abs_path);
        last if @st && @st_path && $st[0] == $st_path[0] && $st[1] == $st_path[1];

        eval { flock( $fh, LOCK_UN ) };
        close $fh;
        $fh = undef;
        croak "Cannot stabilize pid_file lock on '$abs_path'" if $attempt == 4;
    }

    seek( $fh, 0, 0 ) or croak "Cannot seek pid_file '$abs_path': $!";
    truncate( $fh, 0 ) or croak "Cannot truncate pid_file '$abs_path': $!";
    $fh->autoflush(1);
    print {$fh} "$$\n" or croak "Cannot write pid_file '$abs_path': $!";
    _set_cloexec($fh);

    ${*$fh}{_amberdb_pid_lock} = {
        path  => $abs_path,
        owner => $$,
        dev   => $st[0],
        ino   => $st[1],
    };

    return $fh;
}

sub os_release_pid_lock {
    my ( $path, $fh ) = _arg0(@_);
    my $meta = ( defined($fh) && ref($fh) ) ? delete ${*$fh}{_amberdb_pid_lock} : undef;

    if ( $meta && $$ != $meta->{owner} ) {
        eval { close $fh } if $fh;
        return 0;
    }

    my $target = $meta ? $meta->{path} : ( defined $path && length $path ? File::Spec->rel2abs($path) : undef );
    my $ok     = 1;

    if ($fh) {
        if (IS_WIN32) {
            eval { flock( $fh, LOCK_UN ) };
            close($fh) or $ok = 0;
            if ( defined $target && -f $target ) {
                unlink($target) or $ok = 0;
            }
            return $ok;
        }

        if ( defined $target && -f $target ) {
            my $can_unlink = 1;
            if ( $meta && defined $meta->{ino} ) {
                my @cur = stat($target);
                $can_unlink = 0 if !@cur || $cur[0] != $meta->{dev} || $cur[1] != $meta->{ino};
            }
            if ($can_unlink) {
                unlink($target) or $ok = 0;
            }
        }
        eval { flock( $fh, LOCK_UN ) };
        close($fh) or $ok = 0;
        return $ok;
    }

    if ( defined $target && -f $target ) {
        if ( sysopen( my $chk, $target, O_RDWR ) ) {
            if ( flock( $chk, LOCK_EX | LOCK_NB ) ) {
                if (IS_WIN32) {
                    flock( $chk, LOCK_UN );
                    close($chk);
                    unlink($target) or $ok = 0;
                }
                else {
                    unlink($target) or $ok = 0;
                    flock( $chk, LOCK_UN );
                    close($chk);
                }
            }
            else {
                close($chk);
                $ok = 0;
            }
        }
        else {
            $ok = 0;
        }
    }

    return $ok;
}

sub os_is_pid_locked {
    my ($path) = _arg0(@_);
    return 0 unless defined $path && length $path && -e $path;

    my $fh;
    return 0 unless sysopen( $fh, $path, O_RDWR );
    if ( !flock( $fh, LOCK_EX | LOCK_NB ) ) {
        my $err  = 0 + $!;
        my $ext  = IS_WIN32 ? ( 0 + $^E ) : 0;
        my $busy = ( $err == EAGAIN || $err == EWOULDBLOCK || ( IS_WIN32 && ( $err == EACCES || $ext == 33 ) ) );
        close $fh;
        return $busy ? 1 : 0;
    }

    flock( $fh, LOCK_UN );
    close $fh;
    return 0;
}

sub _parse_tasklist_csv {
    my ( $output, $pid ) = @_;
    return 0 unless defined $output && length $output;
    for my $line ( split /\r?\n/, $output ) {
        return 1 if $line =~ /\A"[^"]*","([0-9]+)"/ && $1 == $pid;
    }
    return 0;
}

sub os_is_pid_alive {
    my ($pid) = _arg0(@_);
    return 0 unless defined $pid && $pid =~ /\A[1-9][0-9]*\z/;

    if (IS_WIN32) {
        my $output = `tasklist /FI "PID eq $pid" /FO CSV /NH 2>NUL`;
        return _parse_tasklist_csv( $output, $pid ) if $? == 0;
        local $! = 0;
        return ( kill( 0, $pid ) || $! == EPERM ) ? 1 : 0;
    }

    local $! = 0;
    return ( kill( 0, $pid ) || $! == EPERM ) ? 1 : 0;
}

sub os_spawn_process {
    my ( $cmd_ref, %opts ) = _arg0(@_);
    croak 'os_spawn_process requires non-empty ARRAYREF cmd'
      unless ref($cmd_ref) eq 'ARRAY' && @$cmd_ref;

    if (IS_WIN32) {
        my $orig_cwd;
        if ( defined $opts{cwd} && length $opts{cwd} ) {
            require Cwd;
            $orig_cwd = Cwd::getcwd();
            chdir( $opts{cwd} ) or croak "os_spawn_process failed to chdir($opts{cwd}): $!";
        }
        local %ENV = %ENV;
        if ( $opts{env} && ref( $opts{env} ) eq 'HASH' ) {
            @ENV{ keys %{ $opts{env} } } = values %{ $opts{env} };
        }

        my ( $save_in, $save_out, $save_err );
        my $redir_err = '';
        if ( defined $opts{stdin} ) {
            open( $save_in, '<&', \*STDIN ) or $redir_err ||= "save stdin: $!";
            open( STDIN, '<&', $opts{stdin} ) or $redir_err ||= "dup stdin: $!" if !$redir_err;
        }
        if ( !$redir_err && defined $opts{stdout} ) {
            open( $save_out, '>&', \*STDOUT ) or $redir_err ||= "save stdout: $!";
            open( STDOUT, '>&', $opts{stdout} ) or $redir_err ||= "dup stdout: $!" if !$redir_err;
        }
        if ( !$redir_err && defined $opts{stderr} ) {
            open( $save_err, '>&', \*STDERR ) or $redir_err ||= "save stderr: $!";
            open( STDERR, '>&', $opts{stderr} ) or $redir_err ||= "dup stderr: $!" if !$redir_err;
        }

        my ( $pid, $err );
        if ( !$redir_err ) {
            $pid = system( 1, @$cmd_ref );
            $err = 0 + $!;
        }

        my @restore_errs;
        if ($save_in)  { open( STDIN,  '<&', $save_in )  or push @restore_errs, "restore stdin: $!";  close $save_in; }
        if ($save_out) { open( STDOUT, '>&', $save_out ) or push @restore_errs, "restore stdout: $!"; close $save_out; }
        if ($save_err) { open( STDERR, '>&', $save_err ) or push @restore_errs, "restore stderr: $!"; close $save_err; }
        if ( defined $orig_cwd ) {
            chdir($orig_cwd) or push @restore_errs, "restore cwd($orig_cwd): $!";
        }
        croak 'os_spawn_process failed restoring Win32 state: ' . join( '; ', @restore_errs ) if @restore_errs;
        croak "os_spawn_process failed on Win32: $redir_err" if $redir_err;
        if ( !defined $pid || $pid <= 0 ) {
            $! = $err;
            croak "os_spawn_process failed on Win32: $!";
        }
        return $pid;
    }

    pipe( my $err_r, my $err_w ) or croak "os_spawn_process pipe() failed: $!";
    _set_cloexec($err_r);
    _set_cloexec($err_w);

    my $pid = fork();
    if ( !defined $pid ) {
        my $err = $!;
        close $err_r;
        close $err_w;
        $! = $err;
        croak "os_spawn_process fork() failed: $!";
    }

    if ( $pid == 0 ) {
        close $err_r;
        $SIG{PIPE} = 'DEFAULT' if exists $SIG{PIPE};

        if ( $opts{env} && ref( $opts{env} ) eq 'HASH' ) {
            @ENV{ keys %{ $opts{env} } } = values %{ $opts{env} };
        }
        if ( defined $opts{cwd} && length $opts{cwd} ) {
            if ( !chdir( $opts{cwd} ) ) {
                _write_all( $err_w, "chdir($opts{cwd}): $!" );
                close $err_w;
                POSIX::_exit(126);
            }
        }
        if ( defined $opts{stdin} && !open( STDIN, '<&', $opts{stdin} ) ) {
            _write_all( $err_w, "stdin dup: $!" );
            close $err_w;
            POSIX::_exit(126);
        }
        if ( defined $opts{stdout} && !open( STDOUT, '>&', $opts{stdout} ) ) {
            _write_all( $err_w, "stdout dup: $!" );
            close $err_w;
            POSIX::_exit(126);
        }
        if ( defined $opts{stderr} && !open( STDERR, '>&', $opts{stderr} ) ) {
            _write_all( $err_w, "stderr dup: $!" );
            close $err_w;
            POSIX::_exit(126);
        }

        { exec { $cmd_ref->[0] } @$cmd_ref; }
        _write_all( $err_w, "exec($cmd_ref->[0]): $!" );
        close $err_w;
        POSIX::_exit(127);
    }

    close $err_w;
    my $err_msg  = '';
    my $read_err = '';
    while (1) {
        my $chunk = '';
        my $r     = sysread( $err_r, $chunk, 1024 );
        if ( !defined $r ) {
            next if $! == EINTR;
            $read_err = "$!";
            last;
        }
        last if $r == 0;
        $err_msg .= $chunk;
        last if length($err_msg) >= 1024;
    }
    close $err_r;

    if ( length $err_msg ) {
        local $?;
        waitpid( $pid, 0 );
        croak "os_spawn_process failed: $err_msg";
    }
    croak "os_spawn_process failed reading error pipe: $read_err" if length $read_err;

    return $pid;
}

sub os_stop_process {
    my ( $pid, %opts ) = _arg0(@_);
    return 'already_dead' unless defined $pid && $pid =~ /\A[1-9][0-9]*\z/;
    croak "os_stop_process refusing to signal self ($pid)" if $pid == $$ || $pid == 1;

    my $timeout  = $opts{timeout}  // 5;
    my $interval = $opts{interval} // 0.03;

    my $_reaped_or_dead = sub {
        local $?;
        my $got;
        while (1) {
            $got = waitpid( $pid, POSIX::WNOHANG() );
            last if $got >= 0 || $! != EINTR;
        }
        return 1 if $got == $pid;
        return os_is_pid_alive($pid) ? 0 : 1;
    };

    return 'already_dead' unless os_is_pid_alive($pid);

    my $sent_term = kill( 'TERM', $pid );
    if ( !$sent_term && !os_is_pid_alive($pid) ) {
        return 'already_dead';
    }
    if ($sent_term) {
        my $deadline = Time::HiRes::time() + $timeout;
        while ( Time::HiRes::time() < $deadline ) {
            return 'exited' if $_reaped_or_dead->();
            Time::HiRes::sleep($interval);
        }
    }

    my $sent_kill = kill( 9, $pid );
    if ( !$sent_kill && !os_is_pid_alive($pid) ) {
        return 'killed';
    }

    my $kill_deadline = Time::HiRes::time() + 1.0;
    while ( Time::HiRes::time() < $kill_deadline ) {
        return 'killed' if $_reaped_or_dead->();
        Time::HiRes::sleep($interval);
    }

    return $_reaped_or_dead->() ? 'killed' : 0;
}

1;

package MCPClient;
use v5.36;
use Cpanel::JSON::XS ();
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);
use IO::Select;
use POSIX ();
use Scalar::Util ();
use Time::HiRes ();
use TempNats ();

my $JSON = Cpanel::JSON::XS->new->utf8->canonical;
my %LIVE;

sub spawn ($class, $env, @cmd) {
    pipe my ($in_r, $in_w) or die "pipe: $!";
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        my @other = map { my $c = $_; grep { defined } @$c{qw(in out err)} } grep { defined } values %LIVE;
        close $_ for $in_w, $out_r, $err_r, @other;
        open STDIN, '<&', $in_r or POSIX::_exit(127);
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        close $_ for $in_r, $out_w, $err_w;
        %ENV = (%$env, PATH => $ENV{PATH} // '/usr/bin:/bin',
            (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ())) if $env;
        if (ref $cmd[0] eq 'CODE') {
            my $rc = eval { $cmd[0]->() };
            print STDERR "MCPClient: child died: $@" unless defined $rc;
            POSIX::_exit($rc // 255);
        }
        TempNats::_close_inherited();
        { no warnings 'exec'; exec { $cmd[0] } @cmd; }
        print STDERR "MCPClient: cannot run $cmd[0]: $!\n";
        POSIX::_exit(127);
    }
    close $_ for $in_r, $out_w, $err_w;
    return $class->wrap(pid => $pid, in => $in_w, out => $out_r, err => $err_r);
}

sub wrap ($class, %h) {
    my $self = bless {
        pid => $h{pid}, in => $h{in}, out => $h{out}, err => $h{err},
        rbuf => '', ebuf => '', owner => $$,
    }, $class;
    binmode $_ for grep { defined } @h{qw(in out err)};
    if ($self->{in}) {
        my $fl = fcntl $self->{in}, F_GETFL, 0;
        fcntl $self->{in}, F_SETFL, $fl | O_NONBLOCK if defined $fl;
    }
    Scalar::Util::weaken($LIVE{ Scalar::Util::refaddr($self) } = $self);
    $self->_keep_status if $self->{pid};
    return $self;
}

# EV's default loop reaps any exited child on SIGCHLD; keep the status it took.
sub _keep_status ($self) {
    return unless defined &EV::child;
    my $st = \$self->{reaped};
    $self->{reaper} = EV::child($self->{pid}, 0, sub ($w, @) { $$st = $w->rstatus });
    $self->{reaper}->keepalive(0);
}

sub pid ($self)    { $self->{pid} }
sub in_fh ($self)  { $self->{in} }
sub out_fh ($self) { $self->{out} }

sub send ($self, $msg) { $self->send_raw($JSON->encode($msg) . "\n") }

sub send_raw ($self, $bytes, $secs = 30) {
    local $SIG{PIPE} = 'IGNORE';
    my $fh = $self->{in} or return 0;
    my $sel = IO::Select->new($fh);
    my $t = Time::HiRes::time() + $secs;
    my $off = 0;
    while ($off < length $bytes) {
        return 0 if Time::HiRes::time() > $t;
        $self->stderr;
        next unless $sel->can_write(0.2);
        my $n = syswrite $fh, $bytes, length($bytes) - $off, $off;
        if (defined $n) { $off += $n }
        elsif (!$!{EAGAIN} && !$!{EINTR}) { return 0 }
    }
    return 1;
}

sub _read ($self, $key, $secs) {
    my $fh = $self->{$key} or return 0;
    return -1 unless IO::Select->new($fh)->can_read($secs);
    my $n = sysread $fh, my $chunk, 65536;
    return -1 if !defined $n && ($!{EAGAIN} || $!{EINTR});
    if (!$n) {
        close delete $self->{$key};
        return 0;
    }
    $self->{ $key eq 'out' ? 'rbuf' : 'ebuf' } .= $chunk;
    return 1;
}

sub recv_line ($self, $timeout = 10) {
    my $t = Time::HiRes::time() + $timeout;
    while (1) {
        my $i = index $self->{rbuf}, "\n";
        if ($i >= 0) {
            my $line = substr $self->{rbuf}, 0, $i + 1, '';
            chop $line;
            return $line;
        }
        my $left = $t - Time::HiRes::time();
        return undef if $left <= 0;
        $self->stderr;
        return undef unless $self->_read(out => $left > 0.2 ? 0.2 : $left);
    }
}

sub recv ($self, $timeout = 10) {
    my $line = $self->recv_line($timeout) // return undef;
    my $msg = eval { $JSON->decode($line) };
    die "MCPClient: not JSON: $line\n" unless ref $msg eq 'HASH';
    return $msg;
}

sub close_in ($self) {
    close delete $self->{in} if $self->{in};
}

sub close_out ($self) {
    close delete $self->{out} if $self->{out};
}

sub stderr ($self) {
    1 while $self->_read(err => 0) > 0;
    return $self->{ebuf};
}

sub wait_stderr ($self, $re, $secs = 10) {
    my $t = Time::HiRes::time() + $secs;
    until ($self->stderr =~ $re) {
        return 0 if !$self->{err} || Time::HiRes::time() > $t;
        $self->_read(err => 0.1);
    }
    return 1;
}

sub kill ($self, $sig) { CORE::kill $sig, $self->{pid} }

sub _exit_of ($st) { $st & 127 ? 128 + ($st & 127) : $st >> 8 }

sub wait ($self, $secs = undef) {
    my $pid = $self->{pid} // return undef;
    return $self->{exit} if exists $self->{exit};
    my $deadline = defined $secs ? Time::HiRes::time() + $secs : undef;
    my $expired = sub { defined $deadline && Time::HiRes::time() > $deadline };
    while (my @fh = grep { defined } @$self{qw(out err)}) {
        return $self->_kill if $expired->();
        for my $fh (IO::Select->new(@fh)->can_read(0.2)) {
            $self->_read(($self->{out} && $fh == $self->{out}) ? 'out' : 'err', 0);
        }
    }
    my $got;
    until ($got = waitpid $pid, POSIX::WNOHANG()) {
        return $self->_kill if $expired->();
        Time::HiRes::sleep(0.02);
    }
    my $st = $got == -1 && defined $self->{reaped} ? $self->{reaped} : $?;
    delete $self->{reaper};
    return $self->{exit} = _exit_of($st);
}

sub _kill ($self) {
    CORE::kill 'KILL', $self->{pid};
    waitpid $self->{pid}, 0;
    $self->{exit} = undef;
    return undef;
}

sub DESTROY ($self) {
    delete $LIVE{ Scalar::Util::refaddr($self) };
    return unless ($self->{owner} // 0) == $$ && $self->{pid} && !exists $self->{exit};
    CORE::kill 'KILL', $self->{pid};
    waitpid $self->{pid}, 0;
}

1;
__END__

=head1 NAME

MCPClient - scripted duplex client for testing MCP stdio servers

=head1 SYNOPSIS

    my $c = MCPClient->spawn($env, $^X, '-Ilib', 'bin/teai', 'mcp');
    my $c = MCPClient->spawn(undef, sub { App::teai::MCP->new(...)->run });
    $c->send({ jsonrpc => '2.0', id => 1, method => 'ping' });
    my $msg = $c->recv(5);
    $c->close_in;
    my $exit = $c->wait(10);

=head1 DESCRIPTION

C<spawn> runs a command, or a code ref in a forked child (its return
value is the exit code), with stdin, stdout and stderr on separate pipes;
C<$env>, when defined, replaces the environment (PATH and PERL5LIB
kept). C<wrap> takes C<in>, C<out>, C<err> and C<pid> instead. The child
is killed on destruction unless C<wait> reaped it.

C<send> writes one compact JSON line, C<send_raw> raw bytes (false on
error or after 30 seconds). C<recv> and C<recv_line> return the next
line, decoded or raw, or undef on timeout or EOF. C<send_raw>, C<recv>
and C<recv_line> read stderr while they wait, so a chatty child never
blocks on it. C<stderr> returns all stderr read so far; C<wait_stderr>
waits until it matches. C<wait>
drains both outputs and returns the exit status (128 plus the signal
number when killed), or undef when the deadline passes (the child is
then killed).

=cut

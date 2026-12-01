package App::teai::Exec;
use v5.36;
use EV;
use Encode ();
use Config ();
use Fcntl qw(F_DUPFD F_GETFL F_SETFL O_NONBLOCK);
use POSIX ();
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Config ();
use App::teai::Wire ();
use App::teai::Presence ();

our $VERSION = '0.08';

my $TAIL = 4096;
my $CHUNK = 65536;
my $MAX_FD = 65536;
my $REPLY_PERSIST = 60;
my $TIMEOUT = 3600;
my $KILL_GRACE = 5;
my $PIPE_GRACE = 2;
my $OUT_KEEP = App::teai::Wire::MAX_PAYLOAD + 4;
my $BAD_UTF8 = 'input was not valid UTF-8; invalid bytes replaced';
my %SIGNAL_EXIT = (INT => [130, 'interrupted'], TERM => [143, 'terminated'], HUP => [129, 'hangup']);
my $ACK_TIMEOUT_MS = 5000;
my $PR_SET_PDEATHSIG = 1;
my $PRCTL = _prctl($Config::Config{archname});

sub _knob ($name, $default) {
    my $v = $ENV{$name} // '';
    return $v =~ /\A\d+(?:\.\d+)?\z/ && $v > 0 ? $v : $default;
}

sub _msg ($e) {
    return App::teai::Err::msg($e) if ref $e && eval { $e->isa('App::teai::Err') };
    return $e =~ s/\s+at \S+ line \d+\.?\s*\z//r =~ s/\s+\z//r;
}

sub _prctl ($arch) {
    return 157 if $arch =~ /\Ax86_64-/;
    return 167 if $arch =~ /\A(?:aarch64|riscv64)-/;
    return 172 if $arch =~ /\A(?:i[3-6]86|arm)/;
    return undef;
}

sub run (%a) {
    my $presence = App::teai::Presence->new(kind => "exec", session => $a{session}, bus => sub { $a{bus} });
    my $r = eval { _run(%a) };
    my $e = $@;
    $presence->stop;
    die $e if ref $e || length $e;
    return $r;
}

sub _run (%a) {
    local $SIG{PIPE} = 'IGNORE';
    my ($bus, $session, $cmd, $seq) = @a{qw(bus session cmd seq)};
    my @watch = grep { $_ ne 'HUP' || ($SIG{HUP} // '') ne 'IGNORE' } sort keys %SIGNAL_EXIT;
    my $deadline = App::teai::Bus::_now() + ($a{wait} // 600);
    _brief_for($bus, $session, $seq, $deadline) if defined $seq;
    my $lock = _lock($bus, $session, $deadline)
        or App::teai::Err::fail(4, "session $session is being read by another process");
    my $rec = _take($bus, $session, $deadline, $seq)
        or App::teai::Err::fail(1, "no message for $session");
    my ($caught, $stop, %sig);
    for my $name (@watch) {
        $sig{$name} = EV::signal $name, sub {
            $caught //= $name;
            $stop->($SIGNAL_EXIT{$name}[1]) if $stop;
        };
    }
    _intake($bus, $rec);
    _test_pause($bus, $ENV{TEAI_TEST_PAUSE_SPAWN}, \$caught) if defined $ENV{TEAI_TEST_PAUSE_SPAWN};
    my $reply;
    if ($caught) {
        $reply = _answer($session, $rec, '', { stopped => $SIGNAL_EXIT{$caught}[1] });
    }
    else {
        my $input = Encode::encode('UTF-8', $rec->{body} // '');
        my $res = $bus->await(sub ($done) { $stop = _spawn($cmd, $input, $a{timeout} // $TIMEOUT, \@watch, $done) });
        undef $stop;
        $reply = _reply($session, $rec, $res);
    }
    my $to = App::teai::Wire::session_subject($rec->{from}, $session);
    $bus->persist($REPLY_PERSIST);
    my $sent = eval { $bus->await(sub ($done) { $bus->publish($to, $reply, $done) }); 1 };
    my $why = $@;
    %sig = ();
    App::teai::Err::fail(3, "reply for #$rec->{seq} not sent: " . _msg($why) . '; outcome unknown to the asker')
        unless $sent;
    App::teai::Err::fail(@{ $SIGNAL_EXIT{$caught} }) if $caught;
    return 0;
}

sub _lock ($bus, $session, $deadline) {
    my $poll;
    return $bus->await(sub ($done) { $poll = $bus->lock_wait($session, $deadline, $done) });
}

sub _brief_for ($bus, $session, $seq, $deadline) {
    my $m = $bus->await(sub ($done) { $bus->lookup($seq, $deadline, $done) });
    App::teai::Err::fail(2, "#$seq is not a brief for $session")
        unless ($m->{kind} eq 'ask' || $m->{kind} eq 'msg') && $m->{to} eq $session;
}

sub _test_pause ($bus, $path, $caught) {
    if (open my $fh, '>', "$path.ready") { close $fh }
    my $poll;
    $bus->await(sub ($done) { $poll = EV::timer 0, 0.05, sub { $done->(1) if $$caught || -e "$path.go" } });
}

sub _take ($bus, $session, $deadline, $seq = undef) {
    return $bus->await(sub ($done) {
        my ($next, $up);
        my $end = sub (@r) { undef $next; undef $up; $done->(@r) };
        my $take = sub {
            my $o = App::teai::Bus::slice($deadline);
            $bus->fetch($session, $o, sub ($r, $e = undef) {
                return App::teai::Bus::lost($e) ? $next->() : $end->(undef, $e) if defined $e;
                return $o->{no_wait} ? $end->(undef) : $next->() unless $r;
                if ($r->{kind} eq 'ask' || $r->{kind} eq 'msg') {
                    return $end->($r) if !defined $seq || $r->{seq} == $seq;
                    if ($r->{seq} > $seq) {
                        return _confirm($bus, $deadline, 'nak', $r, sub ($ok, $e = undef) {
                            $end->(undef, $ok
                                ? App::teai::Bus::_err(1, "brief #$seq is not in ${session}'s inbox (next is #$r->{seq})")
                                : App::teai::Bus::_err(3, "nak for #$r->{seq} not confirmed: " . _msg($e)));
                        });
                    }
                    return _confirm($bus, $deadline, 'ack', $r, sub ($ok, $e = undef) {
                        return $end->(undef, App::teai::Bus::_err(3, "ack for #$r->{seq} not confirmed: " . _msg($e)))
                            unless $ok;
                        print STDERR "teai: skipped stale brief #$r->{seq}\n";
                        $next->();
                    });
                }
                if (!print STDERR Encode::encode('UTF-8', App::teai::Wire::format_human($r))) {
                    $bus->nak($r);
                    return $bus->flush(sub (@) { $end->(undef, 'output failed') });
                }
                $bus->ack($r) or return $end->(undef, $@);
                $next->();
            });
        };
        $next = sub {
            my $t = $bus->when_up($deadline, $take, sub ($e) { $end->(undef, $e) });
            $up = $t if $t;
        };
        $next->();
    });
}

sub _confirm ($bus, $deadline, $verb, $rec, $cb) {
    my ($try, $up);
    my $end = sub (@r) { undef $try; undef $up; $cb->(@r) };
    $try = sub {
        $bus->$verb($rec) or return $end->(undef, $@);
        $bus->flush(sub ($ok, $e = undef) {
            return $end->(1) if $ok;
            return $end->(undef, $e) unless App::teai::Bus::lost($e);
            my $t = $bus->when_up($deadline, $try, sub ($f) { $end->(undef, $f) });
            $up = $t if $t;
        });
    };
    $try->();
}

sub _intake ($bus, $rec) {
    my $ok = eval {
        $bus->await(sub ($done) {
            $bus->nats->request($rec->{reply}, '+ACK', sub ($body, $e = undef, $head = undef, @) {
                return $done->(undef, $e) if defined $e;
                my ($status) = ($head // '') =~ m{\ANATS/1\.0[ \t]+([45]\d\d[^\r\n]*)};
                return $done->(undef, $status) if defined $status;
                $body //= '';
                return $done->(1) if $body eq '' || $body eq '+OK';
                $done->(undef, 'unexpected reply: ' . substr($body, 0, 80));
            }, _knob('TEAI_TEST_ACK_TIMEOUT_MS', $ACK_TIMEOUT_MS));
        });
        1;
    };
    App::teai::Err::fail(3, "intake ack for #$rec->{seq} not confirmed: " . _msg($@)) unless $ok;
}

sub _nonblock ($fh) {
    my $flags = fcntl $fh, F_GETFL, 0;
    fcntl $fh, F_SETFL, $flags | O_NONBLOCK if defined $flags;
}

sub _pdeathsig () { defined $PRCTL ? syscall($PRCTL, $PR_SET_PDEATHSIG, POSIX::SIGKILL()) : 0 }

sub _child ($cmd, $mask, $reset, $parent, @std) {
    eval {
        my $pdeath = _pdeathsig();
        my $why = "$!";
        POSIX::_exit(1) if getppid() != $parent;
        $SIG{$_} = 'DEFAULT' for 'PIPE', @$reset;
        POSIX::setpgid(0, 0);
        $mask->delset($_) for POSIX::SIGINT(), POSIX::SIGTERM(), POSIX::SIGHUP(), POSIX::SIGCHLD();
        POSIX::sigprocmask(POSIX::SIG_SETMASK(), $mask);
        delete @ENV{ grep { /\ATEAI_/ } keys %ENV };
        my @fd = map { fcntl($_, F_DUPFD, 3) // die } @std;
        POSIX::dup2($fd[$_], $_) // die for 0 .. 2;
        my $max = POSIX::sysconf(POSIX::_SC_OPEN_MAX()) // $MAX_FD;
        $max = $MAX_FD if $max > $MAX_FD;
        POSIX::close($_) for 3 .. $max - 1;
        if ($pdeath == -1) {
            print STDERR "teai: cannot set the parent death signal: $why\n";
        }
        else {
            { no warnings 'exec'; exec { $cmd->[0] } @$cmd; }
            my $errno = $!;
            print STDERR "teai: cannot run $cmd->[0]: $errno\n";
            POSIX::_exit($errno == POSIX::EACCES() ? 126 : 127);
        }
    };
    POSIX::_exit(127);
}

sub _zombie ($pid) {
    open my $f, "<", "/proc/$pid/stat" or return 0;
    return ((<$f> // "") =~ /.*\)\s+Z\s/s) ? 1 : 0;
}

sub _spawn ($cmd, $input, $timeout, $reset, $done) {
    my $fail = sub ($e) { $done->({ error => $e }); return };
    my ($in_r, $in_w, $out_r, $out_w, $err_r, $err_w);
    pipe($in_r, $in_w) && pipe($out_r, $out_w) && pipe($err_r, $err_w)
        or return $fail->("pipe: $!");
    my $parent = $$;
    my $mask = POSIX::SigSet->new;
    POSIX::sigprocmask(POSIX::SIG_BLOCK(), POSIX::SigSet->new(POSIX::SIGINT(), POSIX::SIGTERM(), POSIX::SIGHUP()), $mask);
    my $pid = fork // do {
        my $e = "fork: $!";
        POSIX::sigprocmask(POSIX::SIG_SETMASK(), $mask);
        return $fail->($e);
    };
    _child($cmd, $mask, $reset, $parent, $in_r, $out_w, $err_w) unless $pid;
    POSIX::setpgid($pid, $pid);
    POSIX::sigprocmask(POSIX::SIG_SETMASK(), $mask);
    close $_ for $in_r, $out_w, $err_w;
    _nonblock($_) for $in_w, $out_r, $err_r;

    my %res = (out => '', err => '', bytes => 0);
    my %fh = (out => $out_r, err => $err_r);
    my ($exited, $group, $off, %w) = (0, 0, 0);
    my $close_in = sub {
        delete $w{in};
        close $in_w if $in_w;
        undef $in_w;
    };
    my $finish = sub {
        return unless $exited && !%fh;
        $close_in->();
        %w = ();
        kill 'KILL', -$pid if $group && kill 0, -$pid;
        $done->(\%res);
    };
    my $shut = sub ($key) {
        delete $w{$key};
        close delete $fh{$key};
    };
    my $stop = sub ($why) {
        return if $exited || defined $res{stopped};
        return if _zombie($pid);
        $res{stopped} = $why;
        kill $_, -$pid for 'TERM', 'CONT';
        $w{kill} = EV::timer _knob('TEAI_TEST_KILL_GRACE', $KILL_GRACE), 0, sub { kill 'KILL', -$pid };
    };

    $w{timeout} = EV::timer $timeout, 0, sub { $stop->('timeout') };
    $w{child} = EV::child $pid, 0, sub ($cw, @) {
        $cw->stop;
        $res{status} = $cw->rstatus;
        $exited = 1;
        $group = kill 0, -$pid;
        delete $w{timeout};
        if (defined $res{stopped}) {
            kill 'KILL', -$pid if $group;
            delete $w{kill};
        }
        if (%fh) {
            $w{grace} = EV::timer $PIPE_GRACE, 0, sub {
                $shut->($_) for keys %fh;
                $finish->();
            };
        }
        $finish->();
    };
    for my $key (keys %fh) {
        my $fh = $fh{$key};
        $w{$key} = EV::io $fh, EV::READ, sub (@) {
            my $buf;
            my $n = sysread $fh, $buf, $CHUNK;
            return if !defined $n && ($!{EAGAIN} || $!{EINTR});
            if (!defined $n) {
                $res{error} //= ($key eq "out" ? "stdout" : "stderr") . " read failed: $!";
                $shut->($key);
                return $finish->();
            }
            if (!$n) {
                $shut->($key);
                return $finish->();
            }
            if ($key eq 'out') {
                $res{bytes} += $n;
                my $room = $OUT_KEEP - length $res{out};
                $res{out} .= substr $buf, 0, $room if $room > 0;
                return;
            }
            $res{err} .= $buf;
            if (length $res{err} > 2 * $TAIL) {
                substr $res{err}, 0, length($res{err}) - $TAIL, '';
                $res{cut} = 1;
            }
        };
    }
    if (length $input) {
        $w{in} = EV::io $in_w, EV::WRITE, sub (@) {
            my $n = syswrite $in_w, $input, $CHUNK, $off;
            if (defined $n) { $off += $n; return if $off < length $input }
            elsif ($!{EAGAIN} || $!{EINTR}) { return }
            $close_in->();
        };
    }
    else {
        $close_in->();
    }
    return $stop;
}

sub _answer ($session, $rec, $body, $status) {
    return {
        kind => 'reply', re => $rec->{seq}, thread => $rec->{thread}, body => $body,
        agent => App::teai::Config::agent_of($session), status => $status,
    };
}

sub _reply ($session, $rec, $res) {
    my $out = $res->{out} // '';
    my $bytes = $res->{bytes} // 0;
    my $over = $bytes > length $out;
    $out =~ s/(?:[\xC0-\xDF]|[\xE0-\xEF][\x80-\xBF]?|[\xF0-\xF7][\x80-\xBF]{0,2})\z// if $over;
    my ($body, $bad) = App::teai::Wire::text_in($out);
    my $err = $res->{err} // '';
    my $cut = $res->{cut} || length $err > $TAIL;
    $err = substr $err, -$TAIL if length $err > $TAIL;
    $err =~ s/\A[\x80-\xBF]{1,3}// if $cut;
    my $st = $res->{status};
    my %status = (
        exit => defined $st && POSIX::WIFEXITED($st) ? POSIX::WEXITSTATUS($st) : undef,
        signal => defined $st && POSIX::WIFSIGNALED($st) ? POSIX::WTERMSIG($st) : undef,
        stderr_tail => (App::teai::Wire::text_in($err))[0],
        (defined $res->{error} ? (error => $res->{error}) : ()),
        (defined $res->{stopped} ? (stopped => $res->{stopped}) : ()),
        ($over ? (error => 'size', bytes => $bytes) : ()),
    );
    if ($bad) {
        $status{warning} = 'stdout was not valid UTF-8; invalid bytes replaced';
        print STDERR "teai: $BAD_UTF8\n";
    }
    my $reply = _answer($session, $rec, $body, \%status);
    _fit($reply, $bytes);
    return $reply;
}

sub _fits ($p) { eval { App::teai::Wire::encode_payload($p); 1 } }

sub _fit ($reply, $bytes) {
    return if _fits($reply);
    @{ $reply->{status} }{qw(error bytes)} = ('size', $bytes);
    my $text = $reply->{body};
    my ($lo, $hi) = (0, length $text);
    $hi = App::teai::Wire::MAX_PAYLOAD + 1 if $hi > App::teai::Wire::MAX_PAYLOAD + 1;
    while ($hi - $lo > 1) {
        my $mid = ($lo + $hi) >> 1;
        $reply->{body} = substr $text, 0, $mid;
        _fits($reply) ? ($lo = $mid) : ($hi = $mid);
    }
    $reply->{body} = substr $text, 0, $lo;
}

1;
__END__

=head1 NAME

App::teai::Exec - run one brief through a command, reply with stdout

=head1 DESCRIPTION

Called as L<App::teai/exec>; Linux only. C<run> takes C<bus> (a
reconnecting L<App::teai::Bus>), C<session>, C<cmd> (array ref),
C<seq>, C<wait> (default 600), C<timeout> (default 3600), and returns 0
once the reply is stored, keeping an C<exec> presence entry.

=over 4

=item C<run(%a)>

Holds the reader lock for the whole run and takes the next C<ask> or
C<msg>; replies met on the way print on stderr and ack. With C<seq>,
older briefs ack (C<teai: skipped stale brief #N> on stderr) and a
newer one is handed back and fails the run with code 1; a C<seq> that
is missing or not a brief for the session fails with code 3 (not in
the stream) or code 2 (C<#SEQ is not a brief for SESSION>).

The command starts only after the server confirms the brief's ack, so
a brief runs at most once. Drops while looking up C<seq>, waiting, or
confirming a stale ack or hand-back wait out to the deadline; a drop
during the brief's own ack does not: the command is not run.

The command runs in its own process group: the brief on stdin as
UTF-8, no C<TEAI_*> variables, no descriptor above 2, INT, TERM, HUP
and CHLD unblocked. Past C<timeout>, or on INT, TERM or HUP, the group
gets TERM and CONT, then KILL after 5 seconds. It dies with C<run>'s
process, even by KILL (C<PR_SET_PDEATHSIG>), unless it left the group
(as with C<setsid>). Not executable exits 126, unstartable 127.

=back

=head2 The reply and its failures

The reply goes to the brief's sender as a C<reply> in its thread: body
is stdout, C<status> holds C<exit> or C<signal>, C<stderr_tail> (last
4096 bytes of stderr), C<warning> (bad UTF-8 replaced), C<stopped>
(C<timeout>, C<interrupted>, C<terminated> or C<hangup>) and C<error>
(read, pipe, fork or size failures; cut stdout keeps its head and
counts the rest). A signal before the command starts skips it: empty
body, C<status> with C<stopped> only. The reply retries under the same
message id for up to 60 seconds.

C<run> dies with an L<App::teai::Err>: code 1 past the deadline
(C<no message for SESSION>) or on a newer brief (C<brief #SEQ is not
in SESSION's inbox (next is #N)>); code 2 C<#SEQ is not a brief for
SESSION>; code 3 C<not connected>, unconfirmed acks, failed C<seq>
lookup, or C<reply for #SEQ not sent: ERROR; outcome unknown to the
asker>; code 4 C<session S is being read by another process>; 130, 143
or 129 after the reply on signal.

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

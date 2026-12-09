package App::teai::Hook;
use v5.36;
use Cpanel::JSON::XS ();
use EV;
use Fcntl qw(:flock O_RDONLY O_WRONLY O_RDWR O_CREAT O_EXCL O_NONBLOCK);
use POSIX ();
use Time::HiRes ();
use App::teai::Bus;
use App::teai::Config ();
use App::teai::Err ();
use App::teai::Presence ();
use App::teai::Wire ();

our $VERSION = '0.09';

my $MAX_STDIN = 4 * 1048576;
my $BOUND = 5;
my $FAST_BOUND = 4.5;
my $LOCK_RETRY = 0.01;
my $CURSOR_RE = qr/\A(\d+) ([\d.]+)\n?\z/;
my $POLL = 1;
my $SETTLE = 2;
my $INTERVAL = 60;
my $STOP_WAIT = 2;
my $TICK_LOCK = 0.5;
my $MEMO_TTL = 30;
my %SHELL = map { $_ => 1 } qw(sh bash dash zsh);
my %NEW_CONTEXT = map { $_ => 1 } qw(startup resume clear);
my ($HOLD, $STOPPED) = (0, 0);

sub _stop (@) { $HOLD ? ($STOPPED = 1) : POSIX::_exit(0) }

sub _catch () {
    ($HOLD, $STOPPED) = (0, 0);
    $SIG{$_} = \&_stop for 'INT', 'TERM', (($SIG{HUP} // '') eq 'IGNORE' ? () : 'HUP');
}

sub _release () {
    $HOLD = 0;
    POSIX::_exit(0) if $STOPPED;
}

sub notice ($n) { "teai: $n new message" . ($n == 1 ? '' : 's') . ' - call teai_inbox or run teai inbox' }

sub _locked ($session, $until, $code) {
    $until //= App::teai::Bus::now() + $FAST_BOUND;
    my $dir = App::teai::Config::runtime_dir();
    sysopen my $lock, "$dir/$session.wake.lock", O_RDWR | O_CREAT, 0600 or return;
    until (flock $lock, LOCK_EX | LOCK_NB) {
        return if App::teai::Bus::now() >= $until;
        Time::HiRes::sleep($LOCK_RETRY);
    }
    return $code->("$dir/$session.wake");
}

sub _read ($path) {
    sysopen my $fh, $path, O_RDONLY | O_NONBLOCK or return (0, 0);
    my $n = sysread $fh, my $text, 128;
    return $n && $n < 128 && $text =~ $CURSOR_RE ? ($1, $2) : (0, 0);
}

sub cursor ($session, $until = undef) {
    my @c = eval { _locked($session, $until, \&_read) };
    no warnings 'numeric';
    return @c ? ($c[0] + 0, $c[1] + 0) : (0, 0);
}

sub _put ($fh, $text) {
    my $off = 0;
    while ($off < length $text) {
        my $n = syswrite $fh, $text, length($text) - $off, $off;
        if ($n) { $off += $n }
        elsif (defined $n || !$!{EINTR}) { return 0 }
    }
    return 1;
}

sub _stage ($path, $line) {
    return undef unless $line =~ $CURSOR_RE;
    my $tmp = "$path.$$";
    unlink $tmp;
    sysopen my $fh, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600 or return undef;
    my $ok = _put($fh, $line);
    return $tmp if close($fh) && $ok;
    unlink $tmp;
    return undef;
}

sub _due ($r, $seq) {
    return $r && $r->{pending} > 0 && $r->{latest} > $seq
        && ($r->{latest} > $r->{delivered} || $r->{floor} >= $seq) ? 1 : 0;
}

sub _commit ($path, $r, $out, $epoch = undef) {
    my ($seq, $was) = _read($path);
    return 0 if !_due($r, $seq) || -d $path;
    my $tmp = _stage($path, "$r->{latest} " . ($epoch // $was) . "\n") // return 0;
    my $rc = !_put($out, notice($r->{pending}) . "\n") ? -1 : !rename($tmp, $path) ? -2 : 1;
    if ($rc < 0) {
        local $!;
        unlink $tmp;
        return $rc;
    }
    return 1;
}

sub announce ($session, $r, $out, $epoch = undef, $until = undef) {
    return eval { _locked($session, $until, sub ($path) { _commit($path, $r, $out, $epoch) }) } // 0;
}

sub probe ($bus, $session, $cb, $memo = undef) {
    $bus->consumer_info($session, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        unless ($info) {
            %$memo = () if $memo;
            my %none = (pending => 0, latest => 0, delivered => 0, floor => 0);
            return $bus->removed($session, sub ($gone, $e = undef) { $cb->({ %none, ($gone ? (removed => 1) : ()) }) });
        }
        my @n = map { $info->{$_} // 0 } qw(num_pending num_ack_pending);
        my ($delivered, $floor) = map { ($info->{$_} // {})->{stream_seq} // 0 } qw(delivered ack_floor);
        my %r = (pending => $n[0] + $n[1], latest => 0, delivered => $delivered, floor => $floor);
        unless ($r{pending}) {
            %$memo = () if $memo;
            return $cb->(\%r);
        }
        my $mark = "@n $delivered";
        return $cb->({ %r, latest => $memo->{latest} })
            if $memo && ($memo->{mark} // '') eq $mark && App::teai::Bus::now() < $memo->{until};
        $bus->latest_seq($session, sub ($latest, $e = undef) {
            return $cb->(undef, $e // 'no sequence in the reply') unless defined $latest && $latest =~ /\A\d+\z/;
            %$memo = (mark => $mark, latest => $latest, until => App::teai::Bus::now() + _knob('TEAI_TEST_WAKE_MEMO', $MEMO_TTL)) if $memo;
            $cb->({ %r, latest => $latest });
        });
    });
}

sub _stat ($pid, $proc = '/proc') {
    return unless defined $pid && $pid =~ /\A[1-9]\d*\z/;
    open my $fh, '<', "$proc/$pid/stat" or return;
    my $text = do { local $/; <$fh> } // return;
    my ($l, $r) = (index($text, '('), rindex($text, ')'));
    return if $l < 0 || $r < $l;
    my @f = split ' ', substr $text, $r + 1;
    return defined $f[19] && "@f[1, 19]" =~ /\A\d+ \d+\z/ ? (@f[0, 1, 19], substr $text, $l + 1, $r - $l - 1) : ();
}

sub starttime ($pid, $proc = '/proc') {
    my (undef, undef, $start) = _stat($pid, $proc);
    return $start;
}

sub _alive ($pid) {
    my ($state, undef, $start) = _stat($pid);
    return defined $start && $state !~ /\A[ZX]/ ? $start : undef;
}

sub _under ($pid) {
    return 0 unless defined $pid && $pid =~ /\A[1-9]\d*\z/;
    my (undef, $parent) = _stat($$) or return 0;
    return 1 if $parent == $pid;
    my (undef, $grand, undef, $comm) = _stat($parent) or return 0;
    return $grand == $pid && $SHELL{$comm} ? 1 : 0;
}

sub _claude () {
    my $entry = $ENV{CLAUDE_CODE_ENTRYPOINT} // '';
    return ($entry eq 'cli' || $entry eq 'sdk-cli') && _under($ENV{CLAUDE_PID});
}

sub _knob ($name, $default) {
    my $v = $ENV{$name};
    return defined $v && $v =~ /\A\d+(?:\.\d+)?\z/ && $v > 0 ? $v : $default;
}

sub _reset ($session, $until) {
    eval {
        _locked($session, $until, sub ($path) {
            my ($seq, $epoch) = _read($path);
            return unless $seq;
            my $tmp = _stage($path, "0 $epoch\n") // return;
            rename $tmp, $path or unlink $tmp;
        });
    };
}

sub _stop_waiter ($session, $until) {
    sysopen my $fh, App::teai::Config::runtime_dir() . "/$session.waiter", O_RDONLY or return;
    my %sent;
    until (flock $fh, LOCK_EX | LOCK_NB) {
        if (App::teai::Bus::now() >= $until) {
            kill 'KILL', $_ for grep { (_alive($_) // '') eq $sent{$_} } keys %sent;
            return;
        }
        my $line = '';
        sysseek $fh, 0, 0;
        sysread $fh, $line, 64;
        my ($pid, $start) = $line =~ /\A([1-9]\d*) (\d+)\n/;
        $sent{$pid} = $start
            if $pid && !exists $sent{$pid} && $pid != $$ && $pid ne ($ENV{CLAUDE_PID} // '')
                && (starttime($pid) // '') eq $start && kill 'TERM', $pid;
        Time::HiRes::sleep($LOCK_RETRY);
    }
}

sub _watch ($session, $cfg, %o) {
    my $settle = _knob('TEAI_TEST_WAKE_SETTLE', $SETTLE);
    my ($connecting, $bus, $probing, $settling, %memo) = (0);
    my $wake = sub ($r, $e = undef) {
        undef $settling;
        return $o{removed}->() if $r && $r->{removed};
        $o{wake}->($r) if $r && $r->{pending};
    };
    my $look = sub ($r, $e = undef) {
        $probing = 0;
        return $o{removed}->() if $r && $r->{removed};
        return unless $r && $r->{pending};
        my ($seq, $epoch) = eval { _locked($session, App::teai::Bus::now() + $TICK_LOCK, \&_read) } or return;
        return unless _due($r, $seq) && (!$o{ready} || $o{ready}->($epoch));
        $settling = EV::timer $settle, 0, sub { probe($bus, $session, $wake) };
    };
    my $tick = EV::timer 0, _knob('TEAI_TEST_WAKE_POLL', $POLL), sub {
        return if $o{tick} && !$o{tick}->();
        my $refusal = $bus && $bus->refused_link;
        return $o{refused}->($refusal) if defined $refusal;
        return if $connecting || $probing || $settling;
        unless ($bus) {
            $connecting = 1;
            $bus = eval { App::teai::Bus->new(%$cfg, reconnect => 1) };
            $connecting = 0;
            return $o{failed} && $o{failed}->($@) unless $bus;
        }
        return unless $bus->nats->is_connected;
        $probing = 1;
        probe($bus, $session, $look, \%memo);
    };
    return { tick => $tick, connecting => \$connecting, bus => sub { $bus } };
}

sub _wait ($session) {
    return 0 unless ($ENV{CLAUDE_CODE_ENTRYPOINT} // '') eq 'cli';
    my $owner = $ENV{CLAUDE_PID};
    my $born = _alive($owner) // return 0;
    _under($owner) or return 0;
    my $me = starttime($$) // return 0;
    my $cfg = eval { App::teai::Config::load() } or return 0;
    my $interval = _knob('TEAI_TEST_WAKE_INTERVAL', $INTERVAL);
    sysopen my $lock, App::teai::Config::runtime_dir() . "/$session.waiter", O_RDWR | O_CREAT, 0600 or return 0;
    unless (flock $lock, LOCK_EX | LOCK_NB) {
        my $pid;
        if (sysseek $lock, 0, 0) {
            my $n = sysread $lock, my $buf, 64;
            ($pid) = ($buf // '') =~ /\A([1-9]\d*)/ if $n;
        }
        print STDERR defined $pid ? "teai: session $session already has a waiter (pid $pid)\n"
            : "teai: session $session already has a waiter\n";
        return 0;
    }
    my $line = "$$ $me\n";
    truncate $lock, 0 or return 0;
    (syswrite($lock, $line) // 0) == length $line or return 0;
    Time::HiRes::alarm(0);
    my ($rc, $w);
    my $quit = sub { $rc //= 0; POSIX::_exit(0) if $w && ${ $w->{connecting} } };
    local $EV::DIED = $quit;
    my $owned = sub { (_alive($owner) // '') eq $born };
    $w = _watch($session, $cfg,
        tick => sub { return 1 if $owned->(); $quit->(); return 0 },
        ready => sub ($epoch) { abs(Time::HiRes::time() - $epoch) >= $interval },
        failed => sub ($e) { $quit->() if App::teai::Bus::refused($e) },
        removed => $quit,
        refused => $quit,
        wake => sub ($r) {
            return $quit->() unless $owned->();
            $HOLD = 1;
            my $done = announce($session, $r, \*STDERR, Time::HiRes::time(), App::teai::Bus::now() + $TICK_LOCK);
            # from here to the exit a stop is only noted, so a moved cursor always ends with 2
            if ($done) { $rc = $done > 0 ? 2 : 0 }
            else { _release() }
        },
    );
    my $presence = App::teai::Presence->new(kind => 'waiter', session => $session, bus => sub { $w->{bus}->() });
    EV::run(EV::RUN_ONCE) until defined $rc;
    $presence->stop;
    POSIX::_exit($rc);
}

sub watch (%o) {
    my ($session, $out) = ($o{session}, $o{out} // \*STDOUT);
    my ($rc, $why, $told) = (undef, undef, 0);
    local @SIG{qw(INT TERM HUP)} = @SIG{qw(INT TERM HUP)};
    _catch();
    local $EV::DIED = sub { ($rc, $why) = (3, App::teai::Bus::_text($@)) unless defined $rc };
    my $w = _watch($session, $o{config},
        failed => sub ($e) { ($rc, $why) = (3, App::teai::Bus::_text($e)) if App::teai::Bus::refused($e) },
        removed => sub { ($rc, $why) = (2, App::teai::Bus::_text(App::teai::Bus::removed_err($session))) unless defined $rc },
        refused => sub ($text) { ($rc, $why) = (3, "not connected (server: $text)") unless defined $rc },
        wake => sub ($r) {
            $HOLD = 1;
            my $done = announce($session, $r, $out, undef, App::teai::Bus::now() + $TICK_LOCK);
            ($rc, $why) = (3, "write failed: $!") if $done == -1;
            if ($done > 0 || $done == -2) {
                $told++;
                $rc = 0 if !$o{follow} || $done == -2;
            }
            _release();
        },
    );
    my $presence = App::teai::Presence->new(kind => 'wait', session => $session, bus => sub { $w->{bus}->() });
    EV::now_update();
    my $limit = $o{timeout} ? EV::timer($o{timeout}, 0, sub {
        my $bus = $w->{bus}->();
        $presence->stop if $bus && $bus->nats->is_connected;
        POSIX::_exit($told ? 0 : 1);
    }) : undef;
    EV::run(EV::RUN_ONCE) until defined $rc;
    undef $limit;
    $presence->stop;
    App::teai::Err::fail($rc, $why) if $rc;
    return 0;
}

sub _slurp ($fh) {
    my $buf = '';
    while (length $buf <= $MAX_STDIN) {
        my $n = sysread $fh, $buf, 65536, length $buf;
        next if !defined $n && $!{EINTR};
        return undef unless defined $n;
        last unless $n;
    }
    return $buf;
}

sub _event ($in) {
    my $bytes = ref $in ? _slurp($in) : $in;
    return {} if !defined $bytes || length $bytes > $MAX_STDIN;
    my $ev = eval { Cpanel::JSON::XS->new->utf8->decode($bytes) };
    return ref $ev eq 'HASH' ? $ev : {};
}

sub _prompt ($session, $until) {
    return 0 unless _claude();
    eval {
        _locked($session, $until, sub ($path) {
            my $stop = App::teai::Bus::now() + _knob('TEAI_TEST_STOP_WAIT', $STOP_WAIT);
            _stop_waiter($session, $stop < $until ? $stop : $until);
            my $bus = App::teai::Bus->new(%{ App::teai::Config::load() }, reconnect => 0);
            my ($res, $over);
            my $left = $until - App::teai::Bus::now();
            my $guard = EV::timer $left > 0 ? $left : 0, 0, sub { $over = 1 };
            probe($bus, $session, sub ($r, $e = undef) { ($res, $over) = ($r, 1) });
            EV::run(EV::RUN_ONCE) until $over;
            _commit($path, $res, \*STDOUT);
        });
    };
    return 0;
}

sub _run ($o) {
    my $env = $o->{env} // {};
    my $session = $env->{TEAI_SESSION};
    return 0 unless App::teai::Wire::valid_id($session);
    local %ENV = %$env;
    _catch();
    POSIX::sigaction(POSIX::SIGALRM(), POSIX::SigAction->new(sub { POSIX::_exit(0) }));
    my $bound = _knob('TEAI_TEST_HOOK_BOUND', $BOUND);
    Time::HiRes::alarm($bound);
    my $until = App::teai::Bus::now() + $bound - ($BOUND - $FAST_BOUND);
    my $ev = _event($o->{stdin});
    my $name = $ev->{hook_event_name} // '';
    if ($o->{reset}) {
        _reset($session, $until) if $name eq 'SessionStart' && $NEW_CONTEXT{ $ev->{source} // '' } && _claude();
        return 0;
    }
    return _prompt($session, $until) if $name eq 'UserPromptSubmit';
    return 0 unless $name eq 'Stop' || $name eq 'SessionStart';
    return _wait($session);
}

sub run (%o) {
    local $SIG{__WARN__} = sub { };
    local $SIG{PIPE} = 'IGNORE';
    local @SIG{qw(ALRM INT TERM HUP)} = @SIG{qw(ALRM INT TERM HUP)};
    my $rc = eval { _run(\%o) } // 0;
    Time::HiRes::alarm(0);
    return $rc;
}

1;
__END__

=head1 NAME

App::teai::Hook - wake a Claude Code session when mail waits

=head1 DESCRIPTION

Called as L<App::teai/hook> (one event per C<run>) and
L<App::teai/wait> (C<watch>); Linux only. It never reads, acks or NAKs
mail and never locks: it compares consumer state and newest seq
against the cursor file F<SESSION.wake> (announced seq, last wake)
and announces with the one-line C<notice>. Mail is new when some is
unacknowledged above the cursor and either the newest was never
delivered or all of it is above the cursor.

Acts only when C<CLAUDE_PID> names its Claude parent (or grandparent
through a shell). Without C<TEAI_SESSION> C<run> returns 0 at once.
Otherwise everything keeps 5 seconds (checks 4.5), except an armed
waiter. INT, TERM and HUP (unless ignored) end it with 0.

=head2 Events

Stdin is the event JSON up to 4 MiB; anything larger or not an object
is C<{}>. Any error or other event returns 0 silently.

=over 4

=item C<UserPromptSubmit>

With C<CLAUDE_CODE_ENTRYPOINT> C<cli> or C<sdk-cli>: stops the
session's waiter (TERM, then KILL, to the pid in F<SESSION.waiter>
with a matching start time) and, on new mail, prints C<notice> on
stdout and moves the cursor.

=item C<SessionStart> with C<reset>

C<teai hook reset> only: on C<startup>, C<resume> or C<clear>, zeroes
the cursor's sequence so unread mail announces again. Connects to
nothing, prints nothing.

=item C<Stop> and C<SessionStart> without C<reset>

Inside an interactive Claude the process stays as the session's
waiter; elsewhere it returns 0 at once. See below.

=back

=head2 The waiter

One per session, holding F<SESSION.waiter>; a second prints
C<teai: session ID already has a waiter (pid PID)> on stderr and
returns 0. With
new mail and no wake in 60 seconds, it waits 2 seconds, asks again
uncached, prints C<notice> on stderr, moves the cursor and exits 2:
the only exit 2. Anything else ends with 0 silently. Armed, it keeps
a C<waiter> presence entry and ends the process itself. No C<Stop>
hook means no waiter until the next turn.

=over 4

=item C<run(%o)>

One hook event; returns 0. Keys: C<stdin>, C<env> (C<TEAI_SESSION> and
the C<CLAUDE_*> variables), C<reset>. An armed waiter ends the process
with 2 or 0 instead.

=item C<watch(%o)>

The C<teai wait> loop: the waiter without owner check, interval or
waiter lock. Keys: C<session>, C<config>, C<timeout>, C<follow>, C<out>
(STDOUT by default). Returns 0 after one notice, or with C<follow>
keeps going. Code 3 for an unwritable notice or refused broker; code 2
for a removed session. Keeps a C<wait> presence entry. Stop signals
end it with 0; C<timeout> with 1, or 0 once a notice was written.
A timeout on a connected wait deletes the entry before exiting.

=item C<probe($bus, $session, $cb, $memo = undef)>

C<{pending, latest, delivered, floor}>; C<latest> only with pending
mail, else 0. Without a consumer every count is 0 and C<removed> is 1
with a removal mark. C<$memo> caches the C<latest> lookup.

=item C<announce($session, $r, $out, $epoch = undef, $until = undef)>

The locked check and write: 1 written with cursor moved, 0 for
nothing new (or lock/stage failure), -1 unwritable, -2 written but
unsaved. Waits for the lock to C<$until> (4.5 seconds by default).

=item C<cursor($session, $until = undef)>

Last announced seq and wake time from F<SESSION.wake>, or C<(0, 0)>.

=item C<notice($n)>

C<teai: N new message(s) - call teai_inbox or run teai inbox>
(C<message> for 1).

=item C<starttime($pid, $proc = '/proc')>

A process's start time (field 22 of F</proc/PID/stat>), or undef.
L<App::teai::Presence> uses it for its key.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

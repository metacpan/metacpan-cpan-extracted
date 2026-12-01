package TempNats;
use v5.36;
use File::Temp qw(tempdir);
use File::Path qw(remove_tree make_path);
use IO::Select;
use POSIX ();
use Time::HiRes qw(sleep time);
use Exporter 'import';
our @EXPORT = qw(teai teai_bg teai_closed_stdout);

my ($NATS_SERVER, $TEST_URL) = @ENV{qw(TEAI_NATS_SERVER TEAI_TEST_URL)};
my %EXTERNAL = map { defined $ENV{$_} ? ($_ => $ENV{$_}) : () } qw(TEAI_TLS_CA TEAI_USER TEAI_PASSWORD TEAI_CREDS);

sub executable ($name) {
    for my $d (split /:/, $ENV{PATH} // '') {
        return "$d/$name" if -f "$d/$name" && -x _;
    }
    return undef;
}

sub _binary {
    return $NATS_SERVER if $NATS_SERVER;
    my $bin = executable('nats-server');
    return $bin if defined $bin;
    return '/usr/sbin/nats-server' if -x '/usr/sbin/nats-server';
    return undef;
}

sub _openssl ($bin, $dir, @args) {
    my ($rc, $out, $err) = TempNats::Proc->spawn_command({ %ENV, OPENSSL_CONF => "$dir/openssl.cnf" }, $bin, @args)->wait(20);
    die "openssl $args[0] failed: $out$err\n" unless defined $rc && $rc == 0;
}

sub make_ca ($bin, $dir) {
    open my $cnf, '>', "$dir/openssl.cnf" or die "$dir/openssl.cnf: $!";
    print $cnf "[req]\ndistinguished_name = dn\n[dn]\n";
    close $cnf or die "$dir/openssl.cnf: $!";
    _openssl($bin, $dir, qw(req -x509 -newkey rsa:2048 -nodes -days 2 -subj), '/CN=teai test CA',
        '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign',
        '-keyout', "$dir/ca.key", '-out', "$dir/ca.pem");
}

sub make_tls ($bin, $dir, $san) {
    make_ca($bin, $dir);
    _openssl($bin, $dir, qw(req -new -newkey rsa:2048 -nodes -subj), '/CN=teai test hub',
        '-keyout', "$dir/server.key", '-out', "$dir/server.csr");
    open my $ext, '>', "$dir/server.ext" or die "$dir/server.ext: $!";
    print $ext "subjectAltName=$san\nextendedKeyUsage=serverAuth\n";
    close $ext or die "$dir/server.ext: $!";
    _openssl($bin, $dir, qw(x509 -req -days 2), '-in', "$dir/server.csr", '-CA', "$dir/ca.pem",
        '-CAkey', "$dir/ca.key", '-CAcreateserial', '-extfile', "$dir/server.ext", '-out', "$dir/server.pem");
}

sub start ($class, %o) {
    if (defined $TEST_URL && $o{external_ok}) {
        my $dir = tempdir(CLEANUP => 0);
        return bless { url => $TEST_URL, dir => $dir, external => 1, owner => $$ }, $class;
    }
    my $bin = _binary() or Test::More::plan(skip_all => 'no nats-server');
    my $openssl;
    if ($o{tls}) {
        $openssl = executable('openssl') or Test::More::plan(skip_all => 'no openssl');
    }
    my $dir = tempdir(CLEANUP => 0);
    my $self = bless { dir => $dir, owner => $$ }, $class;
    my $max = $o{max_payload} // '4MB';
    my $js = defined $o{jetstream} ? qq{store_dir: "$dir/js"\n$o{jetstream}\n} : qq{store_dir: "$dir/js" };
    my $conf = qq{listen: "127.0.0.1:-1"\nports_file_dir: "$dir"\n}
        . qq{jetstream { $js}\nmax_payload: $max\n};
    if ($openssl) {
        make_tls($openssl, $dir, 'IP:127.0.0.1,DNS:localhost');
        $self->{ca} = "$dir/ca.pem";
        $conf .= qq{tls { cert_file: "$dir/server.pem", key_file: "$dir/server.key" }\n};
    }
    $conf .= qq{ping_interval: "$o{ping_interval}"\n} if defined $o{ping_interval};
    $conf .= qq{ping_max: $o{ping_max}\n} if defined $o{ping_max};
    $conf .= qq{lame_duck_duration: "30s"\nlame_duck_grace_period: "$o{lame_duck_grace}"\n}
        if defined $o{lame_duck_grace};
    my $base = $conf;
    $conf .= "$o{conf}\n" if defined $o{conf};
    open my $cf, '>', "$dir/n.conf" or die "$dir/n.conf: $!";
    print $cf $conf;
    close $cf;
    unless ($self->_launch) {
        $self->stop;
        die "nats-server did not become ready\n";
    }
    my ($port, $json);
    my $deadline = time + 20;
    until ($port) {
        my ($pf) = glob "$dir/nats-server_*.ports";
        if (defined $pf && open my $pfh, '<', $pf) {
            $json = do { local $/; <$pfh> } // '';
            ($port) = $json =~ m{(?:nats|tls)://[^":]+:(\d+)};
        }
        next if $port;
        if (time > $deadline) {
            $self->stop;
            die defined $json ? "no port in $json\n" : "no ports file\n";
        }
        sleep 0.05;
    }
    my $scheme = $openssl ? 'tls' : 'nats';
    $self->{url} = "$scheme://127.0.0.1:$port";
    $conf =~ s/127\.0\.0\.1:-1/127.0.0.1:$port/;
    $self->{base} = $base =~ s/127\.0\.0\.1:-1/127.0.0.1:$port/r;
    open $cf, '>', "$dir/n.conf" or die "$dir/n.conf: $!";
    print $cf $conf;
    close $cf;
    return $self;
}

sub _close_inherited () {
    opendir my $dh, '/proc/self/fd' or return;
    my @fds = grep { /^\d+$/ && $_ > 2 && $_ != fileno $dh } readdir $dh;
    closedir $dh;
    POSIX::close($_) for @fds;
}

sub _launch ($self) {
    my $dir = $self->{dir};
    my $bin = _binary();
    my $want = ++$self->{launches};
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        open STDOUT, '>>', "$dir/server.log" or POSIX::_exit(127);
        open STDERR, '>&', \*STDOUT or POSIX::_exit(127);
        open STDIN, '<', '/dev/null';
        _close_inherited();
        { no warnings "exec"; exec $bin, '-c', "$dir/n.conf"; }
        POSIX::_exit(127);
    }
    $self->{pid} = $pid;
    my $deadline = time + 20;
    while (time < $deadline) {
        if (open my $lf, '<', "$dir/server.log") {
            local $/;
            my $ready = () = <$lf> =~ /Server is ready/g;
            return 1 if $ready >= $want;
        }
        if (waitpid($pid, POSIX::WNOHANG()) == $pid) {
            delete $self->{pid};
            return 0;
        }
        sleep 0.05;
    }
    return 0;
}

sub halt ($self, $sig = 'TERM') {
    return unless ($self->{owner} // 0) == $$;
    my $pid = delete $self->{pid} or return;
    kill $sig, $pid;
    my $t = time + 10;
    while (waitpid($pid, POSIX::WNOHANG()) == 0 && time < $t) { sleep 0.05 }
    if (kill 0, $pid) {
        kill 'KILL', $pid;
        waitpid $pid, 0;
    }
}

sub resume ($self) {
    die "nats-server is running\n" if $self->{pid};
    $self->_launch or die "nats-server did not come back\n";
}

sub restart ($self, $sig = 'TERM') {
    $self->halt($sig);
    $self->resume;
}

sub _reloads ($self) {
    open my $lf, '<', "$self->{dir}/server.log" or return 0;
    local $/;
    return scalar(() = <$lf> =~ /Reloaded server configuration/g);
}

sub reload ($self, %o) {
    my $pid = $self->{pid} or die "nats-server is not running\n";
    my $before = $self->_reloads;
    open my $cf, '>', "$self->{dir}/n.conf" or die "$self->{dir}/n.conf: $!";
    print $cf $self->{base}, (defined $o{conf} ? "$o{conf}\n" : '');
    close $cf;
    kill 'HUP', $pid;
    my $deadline = time + 10;
    until ($self->_reloads > $before) {
        die "nats-server did not reload\n" if time > $deadline;
        sleep 0.05;
    }
}

sub url ($self) { $self->{url} }
sub dir ($self) { $self->{dir} }

sub env ($self, %extra) {
    my $d = $self->{dir};
    make_path("$d/home", "$d/run");
    chmod 0700, "$d/run";
    my %e = (
        TEAI_URL => $self->{url},
        ($self->{ca} ? (TEAI_TLS_CA => $self->{ca}) : ()),
        HOME => "$d/home",
        XDG_RUNTIME_DIR => "$d/run",
        XDG_CONFIG_HOME => "$d/home/.config",
        TEAI_TEST_LOCK => "$d/test.lock",
    );
    return { %e, ($self->{external} ? %EXTERNAL : ()), %extra };
}

sub stop ($self) {
    return unless ($self->{owner} // 0) == $$;
    $self->halt;
    remove_tree(delete $self->{dir}) if defined $self->{dir};
}

sub DESTROY ($self) { $self->stop }

package TempNats::Proc;
use v5.36;
use IO::Select;
use POSIX ();

sub spawn ($class, $env, @args) {
    return $class->spawn_command({
        %$env, PATH => $ENV{PATH} // '/usr/bin:/bin',
        (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ()),
    }, $^X, '-Ilib', 'bin/teai', @args);
}

sub spawn_command ($class, $env, @cmd) {
    my %e = %$env;
    my $stdin = delete $e{STDIN};
    pipe my ($in_r, $in_w) or die "pipe: $!";
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $in_w, $out_r, $err_r;
        open STDIN, '<&', $in_r or POSIX::_exit(127);
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        %ENV = %e;
        TempNats::_close_inherited();
        { no warnings "exec"; exec { $cmd[0] } @cmd; }
        POSIX::_exit(127);
    }
    close $_ for $in_r, $out_w, $err_w;
    binmode $_ for $in_w, $out_r, $err_r;
    my $self = bless {
        pid => $pid, in => $in_w, out => $out_r, err => $err_r, got => { out => '', err => '' },
    }, $class;
    $self->_keep_status;
    $self->_feed($stdin) if defined $stdin;
    return $self;
}

sub _feed ($self, $buf, $secs = 30) {
    local $SIG{PIPE} = 'IGNORE';
    my ($in, $out) = @$self{qw(in out)};
    $in->blocking(0);
    my $rsel = IO::Select->new($out, $self->{err});
    my $wsel = IO::Select->new($in);
    my $deadline = Time::HiRes::time() + $secs;
    while (length $buf && Time::HiRes::time() < $deadline) {
        my ($r, $w) = IO::Select->select($rsel, $wsel, undef, 1);
        for my $fh (@{ $r // [] }) {
            my $n = sysread $fh, my $chunk, 65536;
            if ($n) { $self->{got}{ $fh == $out ? 'out' : 'err' } .= $chunk }
            elsif (defined $n) { $rsel->remove($fh) }
        }
        next unless @{ $w // [] };
        my $n = syswrite $in, $buf, 65536;
        if (defined $n) { substr $buf, 0, $n, '' }
        elsif (!$!{EAGAIN} && !$!{EINTR}) { last }
    }
    close delete $self->{in};
}

# EV's default loop reaps any exited child on SIGCHLD; keep the status it took.
sub _keep_status ($self) {
    return unless defined &EV::child;
    my $st = \$self->{reaped};
    $self->{reaper} = EV::child($self->{pid}, 0, sub ($w, @) { $$st = $w->rstatus });
    $self->{reaper}->keepalive(0);
}

sub kill ($self, $sig) { CORE::kill $sig, $self->{pid} }

sub expect ($self, $re, $secs = 20) {
    my ($out, $err) = @$self{qw(out err)};
    my $sel = IO::Select->new($out, $err);
    my $t = Time::HiRes::time() + $secs;
    until ($self->{got}{out} =~ $re) {
        return 0 if Time::HiRes::time() > $t || !$sel->count;
        for my $fh ($sel->can_read(0.1)) {
            my $n = sysread $fh, my $chunk, 65536;
            if ($n) { $self->{got}{ $fh == $out ? "out" : "err" } .= $chunk }
            elsif ($fh == $out) { return 0 }
            else { $sel->remove($fh) }
        }
    }
    return 1;
}

sub wait ($self, $secs = undef) {
    my $deadline = defined $secs ? Time::HiRes::time() + $secs : undef;
    my ($out, $err) = @$self{qw(out err)};
    if (my $in = delete $self->{in}) { close $in }
    my $rsel = IO::Select->new($out, $err);
    while ($rsel->count) {
        if (defined $deadline && Time::HiRes::time() > $deadline) {
            CORE::kill 'KILL', $self->{pid};
            waitpid $self->{pid}, 0;
            close $_ for $out, $err;
            return (undef, @{ $self->{got} }{qw(out err)});
        }
        my ($r) = IO::Select->select($rsel, undef, undef, 1);
        for my $fh (@{ $r // [] }) {
            my $n = sysread $fh, my $chunk, 65536;
            if ($n) { $self->{got}{ $fh == $out ? 'out' : 'err' } .= $chunk }
            else { $rsel->remove($fh); close $fh }
        }
    }
    if (defined $deadline) {
        until (waitpid($self->{pid}, POSIX::WNOHANG()) != 0) {
            if (Time::HiRes::time() > $deadline) {
                CORE::kill 'KILL', $self->{pid};
                waitpid $self->{pid}, 0;
                return (undef, @{ $self->{got} }{qw(out err)});
            }
            Time::HiRes::sleep(0.02);
        }
    }
    else { waitpid $self->{pid}, 0 }
    delete $self->{reaper};
    my $st = $? == -1 && defined $self->{reaped} ? $self->{reaped} : $?;
    my $exit = $st & 127 ? 128 + ($st & 127) : $st >> 8;
    return ($exit, $self->{got}{out}, $self->{got}{err});
}

package TempNats;

sub teai ($env, @args) { TempNats::Proc->spawn($env, @args)->wait }
sub teai_bg ($env, @args) { TempNats::Proc->spawn($env, @args) }

sub teai_closed_stdout ($env, @args) {
    pipe my ($out_r, $out_w) or die "pipe: $!";
    pipe my ($err_r, $err_w) or die "pipe: $!";
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        close $_ for $out_r, $err_r;
        close $out_r;
        open STDOUT, '>&', $out_w or POSIX::_exit(127);
        open STDERR, '>&', $err_w or POSIX::_exit(127);
        open STDIN, '<', '/dev/null' or POSIX::_exit(127);
        %ENV = (%$env, PATH => $ENV{PATH} // '/usr/bin:/bin',
            (defined $ENV{PERL5LIB} ? (PERL5LIB => $ENV{PERL5LIB}) : ()));
        _close_inherited();
        { no warnings 'exec'; exec $^X, '-Ilib', 'bin/teai', @args; }
        POSIX::_exit(127);
    }
    close $_ for $out_r, $out_w, $err_w;
    local $/;
    my $err = <$err_r>;
    waitpid $pid, 0;
    my $st = $?;
    return (($st & 127 ? 128 + ($st & 127) : $st >> 8), $err);
}


1;

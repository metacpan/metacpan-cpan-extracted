package DashClient;
use v5.36;
use Encode ();
use IO::Select;
use IO::Socket::IP;
use Time::HiRes ();
use TempNats;

sub import ($class, @what) {
    return unless grep { $_ eq 'die' } @what;
    require App::teai::Dash;
    $INC{'DashClient/Die.pm'} //= __FILE__;
    no warnings 'once';
    push @App::teai::Dash::PAGES, 'DashClient::Die';
}

sub start ($class, $env, @args) {
    my $proc = TempNats::teai_bg($env, 'dash', @args);
    my $self = bless { proc => $proc }, $class;
    $proc->expect(qr{\n}, 20);
    my ($url) = $proc->{got}{out} =~ m{\A(\S+)\n};
    @$self{qw(url host port token)} = ($url, $url =~ m{\Ahttp://(\[::1\]|[0-9.]+):(\d+)/\?t=([0-9a-f]+)\z}) if defined $url;
    return $self;
}

sub err ($self) { $self->{proc}{got}{err} }

sub stop ($self, $sig = 'TERM', $secs = 10) {
    $self->{proc}->kill($sig);
    return $self->{proc}->wait($secs);
}

sub _connect ($self) {
    my $addr = ($self->{host} // '127.0.0.1') =~ tr/[]//dr;
    return IO::Socket::IP->new(PeerHost => $addr, PeerPort => $self->{port}, Timeout => 5)
        // die "connect to the dashboard: $@\n";
}

sub _head ($self, $method, $path, %o) {
    my $host = $o{host} // (($self->{host} // '127.0.0.1') . ":$self->{port}");
    my $cookie = exists $o{cookie} ? $o{cookie} : $self->{token};
    my $text = "$method $path HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n";
    $text .= "Cookie: teai_dash_$self->{port}=$cookie\r\n" if $cookie;
    $text .= "$_: $o{headers}{$_}\r\n" for sort keys %{ $o{headers} // {} };
    return $text;
}

sub _parse_head ($text) {
    my ($status, @lines) = split /\r\n/, $text;
    my ($code) = ($status // '') =~ m{\AHTTP/1\.[01] (\d{3})};
    my %h;
    for (@lines) {
        my ($k, $v) = /\A([^:]+):\s*(.*)\z/ or next;
        $h{ lc $k } = exists $h{ lc $k } ? "$h{ lc $k }, $v" : $v;
    }
    return ($code, \%h);
}

sub _dechunk ($raw) {
    my $out = '';
    while ($raw =~ /\A([0-9A-Fa-f]+)\r\n/) {
        my ($len, $skip) = (hex $1, length($1) + 2);
        last if !$len || length $raw < $skip + $len + 2;
        $out .= substr $raw, $skip, $len;
        substr $raw, 0, $skip + $len + 2, '';
    }
    return ($out, $raw);
}

sub send ($self, $method, $path, %o) {
    my $sock = $self->_connect;
    my $body = $o{body} // '';
    my $head = $self->_head($method, $path, %o);
    $head .= "Content-Type: $o{type}\r\n" if defined $o{type};
    $head .= 'Content-Length: ' . length($body) . "\r\n" if $method eq 'POST';
    syswrite $sock, "$head\r\n$body";
    return $sock;
}

sub request ($self, $method, $path, %o) { $self->receive($self->send($method, $path, %o), $o{secs}) }

sub receive ($self, $sock, $secs = undef) {
    my $buf = '';
    my $sel = IO::Select->new($sock);
    my $deadline = Time::HiRes::time() + ($secs // 20);
    while (Time::HiRes::time() < $deadline) {
        next unless $sel->can_read(0.2);
        my $n = sysread $sock, my $chunk, 65536;
        last unless $n;
        $buf .= $chunk;
    }
    close $sock;
    my ($head_text, $raw) = split /\r\n\r\n/, $buf, 2;
    my ($code, $h) = _parse_head($head_text // '');
    $raw //= '';
    ($raw) = _dechunk($raw) if ($h->{'transfer-encoding'} // '') =~ /chunked/i;
    return { status => $code, headers => $h, body => Encode::decode('UTF-8', $raw) };
}

sub get ($self, $path, %o) { $self->request('GET', $path, %o) }

sub _enc ($s) {
    my $b = Encode::encode('UTF-8', $s // '');
    $b =~ s/([^A-Za-z0-9_.~-])/sprintf '%%%02X', ord $1/ge;
    return $b;
}

sub post ($self, $path, $form, %o) {
    my @pairs = ref $form eq 'ARRAY' ? @$form : map { ($_ => $form->{$_}) } sort keys %$form;
    my @kv;
    push @kv, _enc(shift @pairs) . '=' . _enc(shift @pairs) while @pairs;
    return $self->request('POST', $path, type => 'application/x-www-form-urlencoded', %o, body => join '&', @kv);
}

sub form_token ($self, $page, $action) {
    my $r = $self->get($page);
    my ($f) = $r->{body} =~ m{<form method="post" action="\Q$action\E">.*?<input type="hidden" name="f" value="([^"]*)">}s;
    return $f;
}

sub stream ($self, %o) {
    my $sock = $self->_connect;
    syswrite $sock, $self->_head('GET', $o{path} // '/events', %o) . "\r\n";
    my $s = bless { sock => $sock, raw => '', text => '', events => [] }, 'DashClient::Stream';
    my $deadline = Time::HiRes::time() + 10;
    until ($s->{raw} =~ /\r\n\r\n/) {
        last if Time::HiRes::time() > $deadline || $s->{eof};
        $s->_read(0.2);
    }
    my ($head, $rest) = split /\r\n\r\n/, $s->{raw}, 2;
    @$s{qw(status headers)} = _parse_head($head // '');
    $s->{raw} = $rest // '';
    $s->_parse;
    return $s;
}

sub events ($self, $secs) {
    my $s = $self->stream;
    $s->next($secs, sub ($ev) { 0 });
    $s->close;
    return ($s->{status}, $s->{headers}, $s->{events});
}

package DashClient::Stream;
use v5.36;

sub _read ($self, $wait) {
    return 0 unless IO::Select->new($self->{sock})->can_read($wait);
    my $n = sysread $self->{sock}, my $chunk, 65536;
    if (!$n) { $self->{eof} = 1; return 0 }
    $self->{raw} .= $chunk;
    return 1;
}

sub _parse ($self) {
    if (($self->{headers}{'transfer-encoding'} // '') =~ /chunked/i) {
        my $out;
        ($out, $self->{raw}) = DashClient::_dechunk($self->{raw});
        $self->{text} .= $out;
    }
    else {
        $self->{text} .= $self->{raw};
        $self->{raw} = '';
    }
    my @new;
    while ($self->{text} =~ s/\A(.*?)\n\n//s) {
        my %ev;
        for my $line (split /\n/, $1) {
            if ($line =~ /\A:\s?(.*)\z/) { push @{ $ev{comments} }, $1; next }
            my ($k, $v) = $line =~ /\A([^:]+):\s?(.*)\z/ or next;
            $ev{$k} = exists $ev{$k} && $k eq 'data' ? "$ev{$k}\n$v" : $v;
        }
        push @{ $self->{events} }, \%ev;
        push @new, \%ev;
    }
    return @new;
}

sub next ($self, $secs, $want) {
    my $deadline = Time::HiRes::time() + $secs;
    my $seen = $self->{seen} // 0;
    while (1) {
        my @evs = @{ $self->{events} };
        for my $i ($seen .. $#evs) {
            $self->{seen} = $i + 1;
            return $evs[$i] if $want->($evs[$i]);
        }
        $seen = @evs;
        my $left = $deadline - Time::HiRes::time();
        return undef if $left <= 0 || $self->{eof};
        $self->_parse if $self->_read($left < 0.2 ? $left : 0.2);
    }
}

sub close ($self) { close $self->{sock} if $self->{sock}; delete $self->{sock} }


package DashClient::Die;
use v5.36;

our %COUNT;

sub routes ($class) {
    return (
        [ GET => qr{\A/test/cb\z}, sub ($c) {
            $c->bus->consumer_info($c->operator, $c->cb(sub (@) { die "boom in a wrapped callback\n" }));
        } ],
        [ GET => qr{\A/test/raw\z}, sub ($c) {
            $c->bus->consumer_info($c->operator, sub (@) { die "boom in a bus callback\n" });
        } ],
        [ GET => qr{\A/test/timer\z}, sub ($c) {
            EV::once(undef, 0, 0, sub { die "boom in a timer\n" });
            $c->page(200, 'Timer', 'armed');
        } ],
        [ GET => qr{\A/test/hold\z}, sub ($c) {
            $c->on_close(sub { print STDERR "teai: test: closed\n"; $c->page(200, 'Closed', 'closed at shutdown') });
        } ],
        [ GET => qr{\A/test/hold-die\z}, sub ($c) { $c->on_close(sub { die "boom in on_close of $c->{path}\n" }) } ],
        [ GET => qr{\A/test/late\z}, sub ($c) {
            $c->page(200, 'Late', 'answered');
            $c->bus->consumer_info($c->operator, $c->cb(sub (@) { die "boom after the answer\n" }));
        } ],
        [ GET => qr{\A/test/poll-die\z}, sub ($c) {
            _patch('App::teai::Dash', sub ($bus, $cb) { die "boom in a presence read\n" }, 1);
            $c->page(200, 'Poll', 'armed');
        } ],
        [ GET => qr{\A/test/presence-error\z}, sub ($c) {
            _patch('App::teai::Session', sub ($bus, $cb) { EV::once(undef, 0, 0, sub { $cb->(undef, 'boom') }) });
            $c->page(200, 'Presence', 'armed');
        } ],
        [ GET => qr{\A/test/count\z}, sub ($c) { _count(); $c->page(200, 'Count', 'armed') } ],
        [ GET => qr{\A/test/counts\z}, sub ($c) {
            $c->page(200, 'Counts', join ' ', 'clients=' . keys(%{ $c->{dash}{clients} }), map { "$_=$COUNT{$_}" } sort keys %COUNT);
        } ],
        [ GET => qr{\A/test/follow-inbox\z}, sub ($c) {
            my $scan = \&App::teai::Bus::scan;
            no warnings 'redefine';
            *App::teai::Bus::scan = sub ($bus, %o) {
                $o{follow} = App::teai::Bus::now() + 60 if ($o{label} // '') eq 'dash inbox';
                $scan->($bus, %o);
            };
            $c->page(200, 'Follow', 'armed');
        } ],
    );
}

sub _count () {
    my ($scan, $list) = (\&App::teai::Bus::scan, \&App::teai::Presence::list);
    no warnings 'redefine';
    *App::teai::Bus::scan = sub ($bus, %o) { $COUNT{ ($o{label} // 'scan') =~ tr/ /_/r }++; $scan->($bus, %o) };
    *App::teai::Presence::list = sub ($bus, $cb) { $COUNT{poll}++ if (caller)[0] eq 'App::teai::Dash'; $list->($bus, $cb) };
}

sub _patch ($caller, $instead, $once = 0) {
    my $orig = \&App::teai::Presence::list;
    no warnings 'redefine';
    *App::teai::Presence::list = sub ($bus, $cb) {
        return $orig->($bus, $cb) unless (caller)[0] eq $caller;
        *App::teai::Presence::list = $orig if $once;
        $instead->($bus, $cb);
    };
}

1;

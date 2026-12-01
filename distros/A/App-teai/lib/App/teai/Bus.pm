package App::teai::Bus;
use v5.36;
use EV;
use EV::Nats;
use EV::Nats::JetStream;
use EV::Nats::KV;
use Cpanel::JSON::XS ();
use MIME::Base64 ();
use Scalar::Util ();
use Time::HiRes ();
use App::teai::Err;
use App::teai::Wire ();
use App::teai::Config ();

our $VERSION = '0.08';

my $MIN_PAYLOAD = 2097152;
my $CONNECT_GUARD = 5.5;
my $RETRY_PAUSE = 1;
my $REFUSED = qr/\bauthori[sz]ation\b|\bauthentication\b(?! timeout)|\brequires TLS\b|\bSSL setup failed\b|\bcertificate verify failed\b/i;
my $MAX_SLICE = 30;
my $MIN_SLICE = 0.1;
my $SETTLE_GUARD = 2;
my $COLLECT_SLICE = 1;
my $POLL = 0.1;
my $RECONNECT_MAX_DELAY_MS = 5000;
my %SIGNAL_EXIT = (INT => [130, 'interrupted'], TERM => [143, 'terminated']);
my $API_TIMEOUT_MS = 5000;
my $API_JSON = Cpanel::JSON::XS->new->utf8;
my $KV_JSON = Cpanel::JSON::XS->new->utf8->canonical;
my @BUCKETS = qw(teai_removed teai_peers teai_rounds teai_leads);
my $REMOVED = 'teai_removed';
my $NO_BUCKET = qr/\bstream not found\b/;
my $KV_CONFLICT = qr/\bwrong last sequence\b/;
my $INFO_PAUSE = 1;
my $LINK_ERROR = qr/\A(?:stale connection|maximum control line exceeded|server sent message exceeding)\b/;
my $DENIED = qr/\bauthori[sz]ation\b|\bauthentication\b(?! timeout)/i;
my $PUB_DENIED = qr/\APermissions Violation for Publish to "(.+)"\z/s;
my %OS_ERROR = map { local $! = $_; ("$!" => 1) } 1 .. 255;
my @FIELDS = qw(kind re thread via body project agent role status);
my $SCAN_BATCH = 256;
my $SCAN_EXPIRES = 5;
my $CONSUMER_GONE = qr{NATS/1\.0 (?:503|409 Consumer Deleted)\b};
my $ACK_WAIT = 30;
my @ATTRS = qw(agent project role);
my $NO_CONSUMER = qr/\bconsumer does not exist\b/;

sub _now () { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) }
sub now () { _now() }
sub _err ($code, $msg, %more) { eval { App::teai::Err::fail($code, $msg, %more) }; $@ }
sub _text ($e) {
    return App::teai::Err::msg($e) if ref $e && eval { $e->isa('App::teai::Err') };
    my $t = "$e" =~ s/\s+at \S+ line \d+\.?\s*\z//r =~ s/\s+\z//r;
    return length $t ? $t : 'unknown error';
}

sub new ($class, %cfg) {
    my $self = bless { disconnects => 0, url => $cfg{url} }, $class;
    Scalar::Util::weaken(my $weak = $self);
    my ($state, $err);
    my $nats = EV::Nats->new(
        connect_timeout => 5000,
        no_responders   => 1,
        max_reconnect_attempts => 0,
        max_reconnect_delay    => $RECONNECT_MAX_DELAY_MS,
        (defined $cfg{user} ? (user => $cfg{user}) : ()),
        (defined $cfg{pass} ? (pass => $cfg{pass}) : ()),
        ($cfg{tls} ? (tls => 1) : ()),
        (defined $cfg{tls_ca} ? (tls_ca_file => $cfg{tls_ca}) : ()),
        on_connect    => sub { $state //= 'ok'; delete @$weak{qw(said denied)} if $weak },
        on_error      => sub ($e, @) {
            if (($state // '') ne 'ok') { $err //= $e; $state //= 'error'; return }
            my $n = $weak && $weak->{nats} or return;
            my $denied = $e =~ $DENIED;
            return unless $denied || $n->is_connected && !$OS_ERROR{$e} && $e !~ $LINK_ERROR;
            $weak->{said} = $e;
            $weak->{denied} = $e if $denied;
            $weak->_refused_publish($e);
        },
        on_disconnect => sub { $weak->{disconnects}++ if $weak },
        on_lame_duck => sub { $weak->_doom('ldm') if $weak },
    );
    $nats->creds_file($cfg{creds}) if defined $cfg{creds};
    $self->{nats} = $nats;
    my $until = $cfg{reconnect} ? $cfg{until} : undef;
    my $failed = sub {
        delete $self->{nats};
        App::teai::Err::fail(3, "cannot connect to $cfg{url}: " . ($err // 'connection timed out'),
            refused => defined $err && $err =~ $REFUSED ? 1 : 0);
    };
    while (1) {
        my $bound = $CONNECT_GUARD;
        if (defined $until) {
            my $left = $until - _now();
            $failed->() if $left <= 0;
            $bound = $left if $left < $bound;
        }
        ($state, $err) = ();
        EV::now_update();
        $nats->connect($cfg{host}, $cfg{port});
        # a queued flush fails with the attempt; an EOF before INFO raises nothing else
        $nats->flush(sub (@) { ($state, $err) = ('error', 'connection closed by the hub') unless defined $state });
        my $guard = EV::timer $bound, 0, sub { $state //= 'timeout' };
        EV::run(EV::RUN_ONCE) until defined $state;
        last if $state eq 'ok';
        $err //= 'connection timed out';
        $nats->disconnect;
        my $left = defined $until && $err !~ $REFUSED ? $until - _now() : 0;
        $failed->() if $left <= $RETRY_PAUSE;
        my $slept;
        my $pause = EV::timer $RETRY_PAUSE, 0, sub { $slept = 1 };
        EV::run(EV::RUN_ONCE) until $slept;
    }
    $nats->reconnect(1) if $cfg{reconnect};
    $self->{js} = EV::Nats::JetStream->new(nats => $nats);
    return $self;
}

sub nats ($self) { $self->{nats} }
sub js ($self) { $self->{js} }
sub persist ($self, $secs) { $self->{persist} = $secs }

sub lost ($err) { !ref $err && $err =~ /\A(?:disconnected|not connected)\b/ }

sub refused ($err) { ref $err && eval { $err->isa('App::teai::Err') } && $err->{refused} ? 1 : 0 }

sub _doom ($self, $why) { $self->{doom}{$why} = $self->{disconnects} }
sub _doomed_by ($self, $why) { ($self->{doom}{$why} // -1) == $self->{disconnects} }
sub _doomed ($self) { $self->_doomed_by('ldm') || $self->_doomed_by('409') }

sub _ask_js ($self) {
    return if $self->_doomed_by('ldm') || defined $self->{asked} && _now() - $self->{asked} < $INFO_PAUSE;
    $self->{asked} = _now();
    my $gen = $self->{disconnects};
    Scalar::Util::weaken(my $weak = $self);
    $self->_api('INFO', {}, sub ($r, $e = undef) {
        delete $weak->{doom}{409} if $weak && !defined $e && $weak->{disconnects} == $gen;
    });
}

sub refused_link ($self) {
    my $n = $self->{nats};
    return $n && !$n->is_connected ? $self->{denied} : undef;
}

sub _said ($self, $e) {
    my $err = ref $e && eval { $e->isa('App::teai::Err') };
    return $e if $err && ($e->{code} != 3 || defined $e->{server});
    my $said = delete($self->{said}) // $self->refused_link // return $e;
    my $msg = ($err ? $e->{msg} : _text($e)) . " (server: $said)";
    return bless { ($err ? %$e : (code => 3)), msg => $msg, server => $said }, 'App::teai::Err';
}

sub _refused_publish ($self, $e) {
    my ($subject) = $e =~ $PUB_DENIED or return;
    $_->[1]->($e) for grep { $_->[0] eq $subject } values %{ $self->{publishing} // {} };
}

sub _poll ($until, $probe, $cb) {
    my $try = sub ($w = undef, @) {
        my @r = $probe->();
        return 0 unless @r || (defined $until && _now() >= $until);
        $w->stop if $w;
        $cb->(@r ? @r : undef);
        return 1;
    };
    return $try->() ? undef : EV::timer $POLL, $POLL, $try;
}

sub _when_up ($self, $until, $go, $fail) {
    my $nats = $self->{nats};
    my $up = sub {
        return defined $self->{denied} ? (0) : () unless $nats->is_connected;
        return (1) unless $self->_doomed;
        $self->_ask_js;
        return ();
    };
    return _poll($nats->reconnect_enabled ? $until : 0, $up, sub ($ok = 0) {
        $ok ? $go->() : $fail->(_err(3, 'not connected'));
    });
}

sub when_up ($self, $until, $go, $fail) {
    return $self->_when_up($until, $go, sub ($e) { $fail->($self->_said($e)) });
}

sub probe ($self, $start) { $self->await($start, 1) }

sub await ($self, $start, $quiet = 0) {
    my ($finished, $result, $err);
    EV::now_update();
    $start->(sub ($r, $e = undef, @) { ($finished, $result, $err) = (1, $r, $e) });
    EV::run(EV::RUN_ONCE) until $finished;
    if (defined $err) {
        $err = $self->_said($err) unless $quiet;
        die $err if ref $err && eval { $err->isa('App::teai::Err') };
        $err =~ s/\s+at \S+ line \d+\.?\s*\z//;
        App::teai::Err::fail(3, $err);
    }
    return $result;
}

sub stream_config () {
    return {
        name => 'TEAI',
        subjects => ['teai.>'],
        storage => 'file',
        retention => 'limits',
        discard => 'old',
        max_age => App::teai::Wire::ns(7 * 86400),
        max_msg_size => 1048576,
        duplicate_window => App::teai::Wire::ns(120),
    };
}

sub bucket_names () { @BUCKETS }

sub buckets () {
    return {
        teai_removed => { max_history => 1, max_age => App::teai::Wire::ns(8 * 86400) },
        teai_peers   => { max_history => 1, max_age => App::teai::Wire::ns(120) },
        teai_rounds  => { max_history => 1, max_age => App::teai::Wire::ns(30 * 86400) },
        teai_leads   => { max_history => 1 },
    };
}

sub version_ok ($v) {
    return defined $v && !ref $v && $v =~ /\Av?([0-9]+)\.([0-9]+)/ && ($1 > 2 || $1 == 2 && $2 >= 10) ? 1 : 0;
}

sub init ($self, $cb) {
    my $info = eval { $API_JSON->decode($self->{nats}->server_info // '') };
    my $version = ref $info eq 'HASH' ? $info->{version} : undef;
    if (!version_ok($version)) {
        my $named = defined $version && !ref $version && length $version ? $version : 'unknown';
        return $cb->(undef, _err(3, "nats-server $named is older than 2.10 (consumer metadata)"));
    }
    my $max = $self->{nats}->max_payload;
    if (!$max || $max < $MIN_PAYLOAD) {
        eval { App::teai::Err::fail(3, "server max_payload " . ($max // 0) . " is below $MIN_PAYLOAD") };
        return $cb->(undef, $@);
    }
    my $js = $self->{js};
    my $cfg = stream_config();
    my $want = buckets();
    my @todo = @BUCKETS;
    my $next;
    $next = sub ($info, $err = undef, @) {
        if (defined $err || !@todo) {
            undef $next;
            return defined $err ? $cb->(undef, $err) : $cb->($info);
        }
        my $b = shift @todo;
        my $made = sub ($i, $e = undef, @) {
            $e = "bucket $b: $e" if defined $e && !ref $e && $e =~ /already in use with a different configuration/;
            $next->($i, $e);
        };
        my $started = eval { $self->_kv($b)->create_bucket($want->{$b}, $made); 1 };
        $next->(undef, $@) unless $started;
    };
    $js->stream_create($cfg, sub ($info, $err) {
        if (defined $err && $err =~ /already in use with a different configuration/) {
            return $js->stream_update($cfg, $next);
        }
        $next->($info, $err);
    });
}

sub _kv ($self, $bucket) {
    return $self->{kv}{$bucket} //= EV::Nats::KV->new(js => $self->{js}, bucket => $bucket);
}

sub no_bucket ($err) { defined $err && _text($err) =~ $NO_BUCKET ? 1 : 0 }

sub kv_get ($self, $bucket, $key, $cb) {
    my $started = eval {
        $self->_kv($bucket)->get($key, sub ($value, $err = undef, @) {
            defined $err ? $cb->(undef, $err) : $cb->($value);
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub kv_entry ($self, $bucket, $key, $cb) {
    my $started = eval {
        $self->_kv($bucket)->get_entry($key, sub ($entry, $err = undef, @) {
            return $cb->(undef, $err) if defined $err;
            $cb->($entry ? { value => $entry->{value}, revision => $entry->{revision} } : undef);
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub kv_conflict ($err) { defined $err && _text($err) =~ $KV_CONFLICT ? 1 : 0 }

sub _kv_write ($self, $bucket, $send, $cb) {
    my $done = sub ($r, $err = undef, @) {
        return $cb->($r) unless defined $err;
        return $cb->(undef, $err) if ref $err || $err !~ /\Ano responders\b/;
        my $asked = eval {
            $self->{js}->stream_info("KV_$bucket", sub ($info, $e = undef, @) {
                $cb->(undef, defined $e && $e =~ $NO_BUCKET ? $e : $err);
            });
            1;
        };
        $cb->(undef, $err) unless $asked;
    };
    my $started = eval { $send->($self->_kv($bucket), $done); 1 };
    $cb->(undef, $@) unless $started;
}

sub kv_put ($self, $bucket, $key, $bytes, $cb) {
    $self->_kv_write($bucket, sub ($kv, $done) { $kv->put($key, $bytes, sub ($seq, @e) { $done->(1, @e) }) }, $cb);
}

sub kv_create ($self, $bucket, $key, $bytes, $cb) {
    $self->_kv_write($bucket, sub ($kv, $done) { $kv->create($key, $bytes, $done) }, $cb);
}

sub kv_update ($self, $bucket, $key, $bytes, $rev, $cb) {
    $self->_kv_write($bucket, sub ($kv, $done) { $kv->update($key, $bytes, $rev, $done) }, $cb);
}

sub kv_delete ($self, $bucket, $key, $cb) {
    $self->_kv_write($bucket, sub ($kv, $done) { $kv->delete($key, $done) }, $cb);
}

sub kv_delete_rev ($self, $bucket, $key, $rev, $cb) {
    $self->_kv_write($bucket, sub ($kv, $done) {
        die "invalid KV revision '$rev'\n" unless $rev =~ /\A[1-9][0-9]*\z/;
        $kv->expect_publish($kv->put_subject($key),
            "NATS/1.0\r\nKV-Operation: DEL\r\nNats-Expected-Last-Subject-Sequence: $rev\r\n\r\n", '',
            sub ($seq, @e) { $done->(1, @e) });
    }, $cb);
}

sub kv_entries ($self, $bucket, $cb) {
    my $started = eval {
        my $kv = $self->_kv($bucket);
        $kv->keys(sub ($keys, $err = undef, @) {
            return $cb->(undef, $err) if defined $err;
            my @keys = grep { eval { $kv->subject($_); 1 } } @{ $keys // [] };
            my (%got, %failed);
            my $left = @keys;
            return $cb->(\%got, undef, \%failed) unless $left;
            for my $k (@keys) {
                $self->kv_get($bucket, $k, sub ($value, $e = undef) {
                    if (defined $e) { $failed{$k} = $e }
                    elsif (defined $value) { $got{$k} = $value }
                    $cb->(\%got, undef, \%failed) unless --$left;
                });
            }
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub removed ($self, $session, $cb) {
    $self->kv_get($REMOVED, $session, sub ($value, $err = undef) {
        return $cb->(defined $value ? 1 : 0) unless defined $err;
        return $cb->(0) if no_bucket($err);
        $cb->(undef, $err);
    });
}

sub removed_ids ($self, $ids, $cb) {
    my $started = eval {
        $self->_kv($REMOVED)->keys(sub ($keys, $err = undef, @) {
            return no_bucket($err) ? $cb->({}) : $cb->(undef, $err) if defined $err;
            my %want = map { ($_ => 1) } @$ids;
            my @maybe = grep { $want{$_} } @{ $keys // [] };
            my (%gone, $failed);
            my $left = @maybe or return $cb->({});
            for my $id (@maybe) {
                $self->removed($id, sub ($marked, $e = undef) {
                    $failed //= $e if defined $e;
                    $gone{$id} = 1 if $marked;
                    return if --$left;
                    defined $failed ? $cb->(undef, $failed) : $cb->(\%gone);
                });
            }
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub mark_removed ($self, $session, $by, $cb) {
    my $bytes = $KV_JSON->encode({ by => $by, ts => App::teai::Wire::utc_now() });
    $self->kv_put($REMOVED, $session, $bytes, $cb);
}

sub removed_err ($session) { _err(2, "session $session was removed: run teai join for a new one", removed => 1) }

sub attrs_of ($meta) {
    return {} unless ref $meta eq 'HASH';
    my %a = map { defined $meta->{$_} && !ref $meta->{$_} ? ($_ => $meta->{$_}) : () } @ATTRS;
    delete $a{agent} if exists $a{agent} && !App::teai::Config::valid_agent($a{agent});
    delete @a{ grep { exists $a{$_} && !App::teai::Wire::valid_id($a{$_}) } qw(project role) };
    return \%a;
}

sub consumer_info ($self, $session, $cb) {
    my $started = eval {
        $self->{js}->consumer_info('TEAI', "s_$session", sub ($info, $err) {
            return $cb->($info) unless defined $err;
            return $cb->(undef) if $err =~ /consumer not found/;
            $cb->(undef, $err);
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub _api ($self, $subject, $req, $cb) {
    my $started = eval {
        $self->{nats}->request("\$JS.API.$subject", $API_JSON->encode($req), sub ($reply, $err = undef, @) {
            return $cb->(undef, $err) if $err;
            my $r = eval { $API_JSON->decode($reply) };
            return $cb->(undef, 'malformed JetStream reply') unless ref $r eq 'HASH';
            return $cb->(undef, "$r->{error}{description} (code $r->{error}{code})") if ref $r->{error} eq 'HASH';
            $cb->($r);
        }, $API_TIMEOUT_MS);
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub session_attrs ($self, $session, $cb) {
    $self->consumer_info($session, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(undef) unless $info;
        $cb->(attrs_of(ref $info->{config} eq 'HASH' ? $info->{config}{metadata} : undef));
    });
}

sub set_session_attrs ($self, $session, $set, $cb) {
    $self->consumer_info($session, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(0) unless $info;
        my $config = ref $info->{config} eq 'HASH' ? $info->{config} : {};
        my $agent = App::teai::Config::agent_of($session);
        my %meta = (
            (App::teai::Config::valid_agent($agent) ? (agent => $agent) : ()),
            %{ attrs_of($config->{metadata}) },
            map { exists $set->{$_} ? ($_ => $set->{$_}) : () } @ATTRS,
        );
        delete @meta{ grep { !defined $meta{$_} || $meta{$_} eq '' } keys %meta };
        my $req = { stream_name => 'TEAI', action => 'update', config => { %$config, metadata => \%meta } };
        $self->_api("CONSUMER.CREATE.TEAI.s_$session", $req, sub ($r, $e = undef) {
            return $cb->(1) unless defined $e;
            return $cb->(0) if $e =~ $NO_CONSUMER;
            $cb->(undef, $e);
        });
    });
}

sub latest_seq ($self, $session, $cb) {
    $self->_api('STREAM.MSG.GET.TEAI', { last_by_subj => "teai.s.$session.>" }, sub ($r, $e = undef) {
        return $e =~ /no message found/ ? $cb->(0) : $cb->(undef, $e) if defined $e;
        $cb->(ref $r->{message} eq 'HASH' ? $r->{message}{seq} : undef);
    });
}

sub sessions ($self, $cb) {
    my $started = eval {
        $self->{js}->consumer_list('TEAI', sub ($r, $err = undef, @) {
            return $cb->(undef, $err) if defined $err;
            my %found;
            for my $c (ref $r->{consumers} eq 'ARRAY' ? @{ $r->{consumers} } : ()) {
                my $id = ref $c eq 'HASH' && ($c->{name} // '') =~ /\As_(.+)\z/s ? $1 : undef;
                next unless App::teai::Wire::valid_id($id);
                my $last = ref $c->{delivered} eq 'HASH' ? $c->{delivered}{last_active} : undef;
                my $attrs = attrs_of(ref $c->{config} eq 'HASH' ? $c->{config}{metadata} : undef);
                $found{$id} = {
                    session => $id, pending => $c->{num_pending} // 0, held => $c->{num_ack_pending} // 0,
                    last_delivery => App::teai::Wire::utc_time($last),
                    created => App::teai::Wire::utc_time($c->{created}),
                    agent => $attrs->{agent} // App::teai::Config::agent_of($id),
                    project => $attrs->{project}, role => $attrs->{role},
                };
            }
            $cb->([ @found{ sort keys %found } ]);
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub remove_session ($self, $session, $cb) {
    my $started = eval {
        $self->{js}->consumer_delete('TEAI', "s_$session", sub ($r, $err = undef, @) {
            return $cb->(1) unless defined $err;
            return $cb->(0) if $err =~ /consumer not found/;
            $cb->(undef, $err);
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub _ack_wait () {
    my $s = $ENV{TEAI_TEST_ACK_WAIT};
    return defined $s && $s =~ /\A(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)\z/ && $s > 0 ? $s : $ACK_WAIT;
}

sub _consumer_config ($session, $meta = undef) {
    my %m = map { defined $meta->{$_} ? ($_ => $meta->{$_}) : () } $meta ? @ATTRS : ();
    return {
        durable_name => "s_$session",
        filter_subject => "teai.s.$session.>",
        deliver_policy => 'all',
        ack_policy => 'explicit',
        ack_wait => int App::teai::Wire::ns(_ack_wait()),
        inactive_threshold => App::teai::Wire::ns(8 * 86400),
        (%m ? (metadata => \%m) : ()),
    };
}

sub _create_consumer ($self, $session, $cb, $meta = undef) {
    $self->{js}->consumer_create('TEAI', _consumer_config($session, $meta), sub ($info, $err) {
        defined $err ? $cb->(undef, $err) : $cb->(1);
    });
}

sub ensure_consumer ($self, $session, $cb) {
    $self->consumer_info($session, sub ($info, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(1) if $info;
        $self->removed($session, sub ($gone, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            return $cb->(undef, removed_err($session)) if $gone;
            my $started = eval { $self->_create_consumer($session, $cb); 1 };
            $cb->(undef, $@) unless $started;
        });
    });
}

sub create_session ($self, $agent, $cb) { $self->new_session({ agent => $agent }, $cb) }

sub new_session ($self, $attrs, $cb) {
    my $agent = $attrs->{agent};
    my $try;
    my $n = 0;
    $try = sub {
        if ($n++ >= 5) {
            undef $try;
            my $e = eval { App::teai::Err::fail(3, 'cannot allocate a unique session id') } // $@;
            return $cb->(undef, $e);
        }
        my $id = eval { App::teai::Config::new_session_id($agent) };
        if (!defined $id) {
            undef $try;
            return $cb->(undef, $@);
        }
        $self->consumer_info($id, sub ($info, $err = undef) {
            if (defined $err) { undef $try; return $cb->(undef, $err) }
            return $try->() if $info;
            $self->_create_consumer($id, sub ($ok, $e = undef) {
                undef $try;
                defined $e ? $cb->(undef, $e) : $cb->($id);
            }, $attrs);
        });
    };
    $try->();
}

sub publish ($self, $subject, $payload, $cb) {
    my $bytes = eval { App::teai::Wire::encode_payload($payload) };
    return $cb->(undef, $@) unless defined $bytes;
    my $header = App::teai::Wire::pub_header(App::teai::Wire::new_msg_id());
    my $until = defined $self->{persist} ? _now() + $self->{persist} : undef;
    my $retries = 1;
    my $id = ++$self->{publishes};
    my ($attempt, $up_t, $first, $first_sent, $over);
    my $end = sub ($r, $e = undef) {
        return if $over++;
        delete $self->{publishing}{$id};
        undef $attempt;
        undef $up_t;
        defined $e ? $cb->(undef, $self->_said($e)) : $cb->($r);
    };
    $self->{publishing}{$id} = [$subject, sub ($text) {
        delete $self->{said} if ($self->{said} // '') eq $text;
        $end->(undef, _err(3, $text, server => $text));
    }];
    my $failed = sub ($err, $sent = 0) {
        my $retry = !ref $err && ($err =~ /timeout/i || lost($err));
        my $absent = defined $until && !ref $err && $err =~ /\Ano responders\b/;
        return $end->(undef, $err) unless $retry || $absent || (defined $until && $self->_doomed);
        my $text = $err =~ s/\s+at \S+ line \d+\.?\s*\z//r;
        $first //= $text;
        $first_sent //= $text if $sent;
        my $unknown = _err(3, defined $first_sent ? "unknown outcome: $first_sent" : $first);
        if (!defined $until) {
            return $attempt->() if $retries-- > 0;
            return $end->(undef, $unknown);
        }
        return $end->(undef, $unknown) if _now() >= $until;
        my $again = sub {
            my $t = $self->_when_up($until, sub { $attempt->() }, sub ($e) { $end->(undef, $unknown) });
            $up_t = $t if $t;
        };
        return $again->() unless $absent && !$self->_doomed;
        return $end->(undef, $unknown) if _now() + $RETRY_PAUSE >= $until;
        $up_t = EV::timer $RETRY_PAUSE, 0, $again;
    };
    $attempt = sub {
        my $ok = eval {
            $self->{js}->js_publish_h($subject, $header, $bytes, sub ($ack, $err = undef) {
                return if $over;
                return $end->($ack->{seq}) unless defined $err;
                $failed->($err, 1);
            });
            1;
        };
        $failed->($@) unless $ok;
    };
    $attempt->();
}

sub fetch ($self, $who, $o, $cb) {
    my $box = ref $who ? $who : undef;
    my $session = $box ? undef : $who;
    my $ensured = 0;
    my $consumer = $box ? $box->{consumer} : "s_$session";
    my $until = $o->{no_wait} ? undef : _now() + ($o->{expires} // 5);
    my ($next, $over);
    my $end = sub (@r) {
        return if $over++;
        undef $next;
        $cb->(@r);
    };
    $next = sub {
        my %req = (no_wait => 1);
        if (defined $until) {
            my $left = $until - _now();
            return $end->(undef) if $left < $MIN_SLICE;
            %req = (expires => int App::teai::Wire::ns($left));
        }
        my $started = eval {
            $self->{js}->fetch('TEAI', $consumer, { %req, batch => 1 }, sub ($msgs, $err = undef) {
                return if $over;
                if (defined $err) {
                    $self->_doom('409') if $err =~ /\b409 Server Shutdown\b/;
                    return $end->(undef, 'disconnected') if $self->_doomed;
                    if ($box && $err =~ $CONSUMER_GONE) {
                        return $end->(undef, $err) if $ensured++;
                        my $gone = sub ($ok, $e = undef, @) {
                            return if $over;
                            return $end->(undef, 'disconnected') if $self->_doomed;
                            return $next->() if $ok;
                            $end->(undef, $e // $err);
                        };
                        return eval { $box->{gone}->($gone); 1 } ? () : $end->(undef, $@);
                    }
                    if (!$ensured++ && $err =~ /NATS\/1\.0 503/) {
                        my $repair = sub ($ok, $e = undef) {
                            return if $over;
                            return $end->(undef, 'disconnected') if $self->_doomed;
                            return $next->() unless defined $e;
                            $end->(undef, $e);
                        };
                        return eval { $self->ensure_consumer($session, $repair); 1 } ? () : $end->(undef, $@);
                    }
                    return $end->(undef, $err);
                }
                my $m = $msgs->[0];
                return $end->(undef) unless $m;
                my $ack = App::teai::Wire::parse_ack($m->{reply} // '')
                    or return $end->(undef, _err(3, 'unrecognised ack subject from the server: '
                        . substr($m->{reply} // '', 0, 80)));
                my $sub = App::teai::Wire::parse_subject($m->{subject});
                my $p = App::teai::Wire::decode_payload($m->{payload});
                if (!$sub || !$p) {
                    $self->ack($m);
                    print STDERR "teai: dropped malformed message #$ack->{seq}\n";
                    return $next->();
                }
                $end->({
                    seq => $ack->{seq},
                    time => App::teai::Wire::iso_time($ack->{time_ns}),
                    delivered => $ack->{delivered},
                    from => $sub->{from}, to => $sub->{to},
                    (map { $_ => $p->{$_} } @FIELDS),
                    reply => $m->{reply},
                });
            });
            1;
        };
        $end->(undef, $@) unless $started;
    };
    $next->();
}

sub message ($self, $seq, $cb) {
    my $started = eval {
        $self->{js}->stream_msg_get('TEAI', { seq => 0 + $seq }, sub ($resp, $err = undef) {
            if (defined $err) {
                $err = _err(3, "no message #$seq") if $err =~ /no message found/;
                return $cb->(undef, $err);
            }
            my $m = $resp->{message} // {};
            my $sub = App::teai::Wire::parse_subject($m->{subject} // '');
            my $p = App::teai::Wire::decode_payload(MIME::Base64::decode_base64($m->{data} // ''));
            return $cb->(undef, _err(3, "message #$seq is malformed")) unless $sub && $p;
            $cb->({
                seq => $seq + 0, from => $sub->{from}, to => $sub->{to},
                (map { $_ => $p->{$_} } @FIELDS),
            });
        });
        1;
    };
    $cb->(undef, $@) unless $started;
}

sub lookup ($self, $seq, $until, $cb) {
    my ($look, $up);
    my $end = sub (@r) { undef $look; undef $up; $cb->(@r) };
    $look = sub {
        my $t = $self->when_up($until, sub {
            $self->message($seq, sub ($m, $e = undef) {
                return $look->() if defined $e && !ref $e && (lost($e) || $self->_doomed) && _now() < $until;
                $end->($m, $e);
            });
        }, sub ($e) { $end->(undef, $e) });
        $up = $t if $t;
    };
    $look->();
}

sub _start_policy ($from) {
    return (deliver_policy => 'all') unless defined $from;
    return (deliver_policy => 'by_start_time', opt_start_time => $from->{time}) if ref $from eq 'HASH';
    return (deliver_policy => 'new') if $from eq 'new';
    return (deliver_policy => 'by_start_sequence', opt_start_seq => 0 + $from);
}

sub scan ($self, %o) {
    my $js = $self->{js};
    my $filter = $o{filter} // 'teai.>';
    my $label = $o{label} // 'scan';
    my ($follow, $prefilter, $record, $done) = @o{qw(follow prefilter record done)};
    my %start = _start_policy($o{from});
    my $pause = $ENV{TEAI_TEST_LOG_PAUSE};
    my $count = 0;
    my ($mark, $name, $last, $pending, $tail, $pause_t, $up_t, $pull_h, $over);
    my ($begin, $create, $recreate, $retry, $step, $pull, $batch, $finish);

    my $close = sub {
        $over = 1;
        undef $_ for $pause_t, $up_t, $begin, $create, $recreate, $retry, $step, $pull, $batch;
        my $h = $pull_h;
        undef $pull_h;
        $h->cancel if $h;
        my $n = $name;
        undef $name;
        return $n;
    };
    my $drop = sub ($n, $then = sub {}) {
        return $then->() unless defined $n;
        return $then->() if defined $follow && (!$self->{nats}->is_connected || $self->_doomed);
        eval { $js->consumer_delete('TEAI', $n, sub ($r, $e = undef, @) { $then->($e) }); 1 } or $then->($@);
    };
    $finish = sub ($e = undef) {
        return if $over;
        my $n = $close->();
        $e = _err(3, _text($e)) if defined $e && !(ref $e && eval { $e->isa('App::teai::Err') });
        my $c = $count;
        $drop->($n, sub { $done->($c, $e) if $done });
    };

    $retry = sub ($err, $again) {
        $self->_doom('409') if !ref $err && $err =~ /\b409 Server Shutdown\b/;
        return $finish->($err) unless defined $follow && $self->{nats}->reconnect_enabled
            && ($follow eq 'forever' || _now() < $follow) && (lost($err) || $self->_doomed);
        my $t = $self->when_up($follow eq 'forever' ? undef : $follow, sub {
            undef $up_t;
            $again->() unless $over;
        }, sub ($e) {
            undef $up_t;
            $finish->($e);
        });
        $up_t = $t if $t;
    };

    $recreate = sub {
        $drop->($name, sub ($e = undef) {
            return if $over;
            return $retry->($e, $recreate) if defined $e && (lost($e) || $self->_doomed);
            undef $name;
            $create->(deliver_policy => 'by_start_sequence', opt_start_seq => $last + 1);
        });
    };

    $create = sub (%policy) {
        my $cfg = {
            ack_policy => 'none', filter_subject => $filter, %policy,
            inactive_threshold => App::teai::Wire::ns(300),
        };
        my $ok = eval {
            $js->consumer_create('TEAI', $cfg, sub ($info, $err = undef, @) {
                if ($over) {
                    $drop->($info->{name}) if ref $info eq 'HASH';
                    return;
                }
                return $retry->($err, sub { $create->(%policy) }) if defined $err;
                $name = $info->{name};
                $last = ref $info->{delivered} eq 'HASH' ? $info->{delivered}{stream_seq} // 0 : 0;
                $pending = $info->{num_pending} // $mark;
                $step->();
            });
            1;
        };
        $retry->($@, sub { $create->(%policy) }) unless $ok;
    };

    $step = sub {
        if (!$tail) {
            return $pull->() if $last < $mark && $pending;
            return $finish->() unless defined $follow;
            $tail = 1;
        }
        $pull->();
    };

    $pull = sub {
        my ($n, $expires);
        if ($tail) {
            my $left = $follow eq 'forever' ? $MAX_SLICE : $follow - _now();
            return $finish->() if $left < $MIN_SLICE;
            $expires = $left < $MAX_SLICE ? $left : $MAX_SLICE;
            $n = $pending || 1;
        }
        else {
            $n = $mark - $last;
            $n = $pending if $pending < $n;
            $expires = $SCAN_EXPIRES;
        }
        $n = $SCAN_BATCH if $n > $SCAN_BATCH;
        my ($h, $answered);
        my $ok = eval {
            $h = $js->fetch('TEAI', $name, { batch => $n, expires => int App::teai::Wire::ns($expires) }, sub (@r) {
                $answered = 1;
                $batch->(@r) if $batch;
            });
            1;
        };
        return $retry->($@, $recreate) unless $ok;
        $pull_h = $h unless $answered || $over;
    };

    $batch = sub ($msgs, $err = undef, @) {
        undef $pull_h;
        if (defined $err) {
            return $retry->($err, $recreate) unless $err =~ $CONSUMER_GONE;
            return $recreate->();
        }
        if (!@$msgs) {
            return $step->() unless $pending;
            my $asked = eval {
                $js->consumer_info('TEAI', $name, sub ($info, $e = undef, @) {
                    return if $over;
                    return $retry->($e, $recreate) if defined $e;
                    my $left = ref $info eq 'HASH' ? $info->{num_pending} : undef;
                    return $finish->(_err(3, "$label fetch returned nothing while messages were pending"))
                        unless defined $left && !$left;
                    $pending = 0;
                    $step->();
                });
                1;
            };
            return $asked ? () : $retry->($@, $recreate);
        }
        for my $m (@$msgs) {
            my $ack = App::teai::Wire::parse_ack($m->{reply} // '')
                or return $finish->(_err(3, "$label fetch returned a record without an ack subject"));
            $last = $ack->{seq};
            $pending = $ack->{pending};
            if (!$tail && $last > $mark) {
                next unless defined $follow;
                $tail = 1;
            }
            my $keep;
            eval { $keep = !$prefilter || $prefilter->($m->{subject}, $m->{payload}); 1 } or return $finish->($@);
            next unless $keep;
            my $sub = App::teai::Wire::parse_subject($m->{subject}) or next;
            my $p = App::teai::Wire::decode_payload($m->{payload}) or next;
            $count++;
            my $stop;
            eval {
                $stop = $record->({
                    seq => $ack->{seq},
                    time => App::teai::Wire::iso_time($ack->{time_ns}),
                    from => $sub->{from}, to => $sub->{to},
                    (map { $_ => $p->{$_} } @FIELDS),
                });
                1;
            } or return $finish->($@);
            return if $over;
            return $finish->() if $stop;
        }
        $step->();
    };

    $begin = sub {
        my $started = eval {
            $js->stream_info('TEAI', sub ($info, $err = undef, @) {
                return if $over;
                return $retry->($err, $begin) if defined $err;
                $mark = $info->{state}{last_seq} // 0;
                return $finish->() unless $mark || defined $follow;
                return $create->(%start) unless defined $pause;
                if (open my $fh, '>', "$pause.mark") { close $fh }
                $pause_t = EV::timer 0.05, 0.05, sub {
                    return unless -e "$pause.go";
                    undef $pause_t;
                    $create->(%start);
                };
            });
            1;
        };
        if (!$started) {
            my $why = $@;
            _later(sub { $retry->($why, $begin) unless $over });
        }
    };
    $begin->();
    return bless { cancel => sub { $drop->($close->()) unless $over } }, 'App::teai::Bus::Scan';
}

sub thread_log ($self, $thread, $cb) {
    my @records;
    return $self->scan(
        label => 'log',
        # a thread name can be spelled differently only through a \u escape
        prefilter => sub ($subject, $payload) { index($payload, $thread) >= 0 || index($payload, '\\u') >= 0 },
        record => sub ($r) {
            push @records, $r if defined $r->{thread} && !ref $r->{thread} && $r->{thread} eq $thread;
            return 0;
        },
        done => sub ($n, $e = undef) { defined $e ? $cb->(undef, $e) : $cb->(\@records) },
    );
}

sub lock_wait ($self, $session, $until, $cb) {
    return _poll($until, sub {
        my $fh = eval { App::teai::Config::reader_lock($session, 1) };
        return $fh ? ($fh) : length $@ ? (undef, $@) : ();
    }, $cb);
}

sub slice ($deadline) {
    my $left = $deadline - _now();
    return $left < $MIN_SLICE ? { no_wait => 1 } : { expires => $left < $MAX_SLICE ? $left : $MAX_SLICE };
}

sub _settle ($self, $verb, $rec) {
    my $why;
    my $ok = eval { my $r = $self->{js}->$verb($rec->{reply}); $why = $@; $r };
    $why = $@ unless defined $ok;
    $@ = $why;
    return $ok ? 1 : 0;
}
sub ack ($self, $rec) { _settle($self, "ack", $rec) }
sub nak ($self, $rec) { _settle($self, "nak", $rec) }

sub flush ($self, $cb) {
    my $ok = eval {
        $self->{nats}->flush(sub ($err = undef) { defined $err ? $cb->(undef, $err) : $cb->(1) });
        1;
    };
    $cb->(undef, $@) unless $ok;
}

sub _later ($cb, @args) { EV::once undef, 0, 0, sub { $cb->(@args) } }

sub _quiesce ($self, $strays, $then, $busy = sub { 0 }) {
    my ($ended, $round, $guard, $poll_t);
    my $end = sub ($e = undef) { return if $ended++; undef $_ for $round, $guard, $poll_t; $then->($e) };
    $guard = EV::timer $SETTLE_GUARD, 0, sub { $end->('flush timed out') };
    $round = sub {
        my $before = $$strays;
        $self->flush(sub ($ok, $e = undef) {
            return if $ended;
            return $end->(_text($e)) unless $ok;
            return $round->() if $$strays > $before;
            return $end->() unless $busy->();
            $poll_t = _poll(undef, sub { $busy->() ? () : (1) }, sub (@) { $round->() });
        });
    };
    $round->();
}

sub receive ($self, @args) {
    my $cb = pop @args;
    my %a = @args;
    my $box = $a{box};
    my $who = $box // $a{session};
    my $lock_name = $box ? $box->{lock} : $a{session};
    my $what = $box ? $box->{what} : "session $a{session}";
    my $wait = $a{wait} // 0;
    my $deadline = _now() + $wait;
    my $pause = $ENV{TEAI_TEST_PAUSE_EMIT};
    my ($count, $strays) = (0, 0);
    my (%seen, %sig, $lock, $lock_t, $up_t, $finished, $stopping, $draining, $nowait, $hand, $pause_t);
    my ($finish, $settle, $fetch, $got, $emit, $done);

    $finish = sub ($n, $e = undef) {
        return if $finished++;
        %sig = ();
        undef $_ for $lock_t, $up_t, $pause_t, $lock, $settle, $fetch, $emit, $done;
        $cb->($n, $e);
    };

    $settle = sub ($then) { _quiesce($self, \$strays, $then) };

    $fetch = sub {
        my $t = $self->when_up($deadline, sub {
            return if $finished || $stopping;
            my $o = slice($draining ? 0 : $deadline);
            $nowait = $o->{no_wait};
            $self->fetch($who, $o, $got);
        }, sub ($e) {
            return if $finished || $stopping;
            $count ? $done->() : $finish->(undef, $e);
        });
        $up_t = $t if $t;
    };

    $got = sub ($rec, $e = undef) {
        if ($finished || $stopping) {
            if ($rec) { $self->nak($rec); $strays++ }
            return;
        }
        return lost($e) ? $fetch->() : $finish->(undef, $e) if defined $e;
        return $nowait ? $done->() : $fetch->() unless $rec;
        if ($seen{ $rec->{seq} }++) {
            $self->ack($rec) or return $finish->(undef, $@);
            return $fetch->();
        }
        $hand = $rec;
        return $emit->() unless $pause;
        $pause_t = EV::timer $pause, 0, sub { undef $pause_t; $emit->() };
    };

    $emit = sub {
        my $rec = $hand;
        my $written = eval { $a{emit}->($rec) };
        my $why = $@;
        undef $hand;
        if (!$written) {
            $stopping = 1;
            $self->nak($rec);
            return $settle->(sub { $finish->(undef, length $why ? $why : _err(3, 'output failed')) });
        }
        $self->ack($rec) or return $finish->(undef, $@);
        if (!$draining) {
            my $wanted = eval { $a{want}->($rec) };
            return $finish->(undef, $@) if $@;
            if ($wanted) {
                $count++;
                return $done->() unless $a{drain};
                $draining = 1;
            }
        }
        $fetch->();
    };

    $done = sub {
        my $relink = $self->{nats}->reconnect_enabled;
        $self->flush(sub ($ok, $e = undef) {
            $ok || ($relink && lost($e)) ? $finish->($count) : $finish->(undef, $e);
        });
    };

    for my $name (keys %SIGNAL_EXIT) {
        $sig{$name} = EV::signal $name, sub {
            return if $finished || $stopping;
            return $finish->(undef, _err(@{ $SIGNAL_EXIT{$name} })) unless $lock;
            $stopping = 1;
            undef $pause_t;
            if ($hand) { $self->nak($hand); undef $hand }
            $settle->(sub { $finish->(undef, _err(@{ $SIGNAL_EXIT{$name} })) });
        };
    }

    my $until = $a{nowait_lock} ? 0 : $wait > 0 ? $deadline : undef;
    $lock_t = $self->lock_wait($lock_name, $until, sub ($fh, $e = undef) {
        return $finish->(undef, $e) if defined $e;
        return $finish->(undef, _err(4, "$what is being read by another process")) unless $fh;
        $lock = $fh;
        $fetch->();
    });
}

sub collect ($self, @args) {
    my $cb = pop @args;
    my %a = @args;
    my ($session, $limit, $drain, $max_held) = @a{qw(session limit drain max_held)};
    my $who = $a{box} // $session;
    my $deadline = $a{deadline} // _now();
    my $until = $a{stop};
    $deadline = $until if defined $until && $until < $deadline;
    my $keep = $a{keep} // sub ($r) { 1 };
    my $want = $a{want} // sub ($r) { 1 };
    my $lease = bless {}, 'App::teai::Bus::Lease';
    my $lock = eval { App::teai::Config::reader_lock($a{box} ? $a{box}{lock} : $session, 1) };
    if (!$lock) {
        my $res = length $@ ? { error => _text($@) } : { busy => 1 };
        $lease->{abort} = sub { $res = { cancelled => 1 } };
        _later(sub { $cb->($res) });
        return $lease;
    }
    my ($strays, $skipped) = (0, 0);
    my (@held, %held, @kept, $up_t, $closed, $reported, $draining, $nowait, $pulling, $rel, $full, $found);
    my ($report, $close, $release, $fetch, $got, $finish, $fail);

    $report = sub ($res) {
        return if $reported++;
        my $c = $cb;
        undef $cb;
        $c->($res);
    };

    $close = sub {
        $closed = 1;
        undef $_ for $up_t, $fetch, $got, $finish, $fail;
    };

    $release = sub ($ack, $then) {
        if ($rel) {
            if ($rel->{done}) { _later($then, $rel->{err}) } else { push @{ $rel->{waiting} }, $then }
            return;
        }
        $rel = { waiting => [$then] };
        $close->();
        my %ack = map { ref $_ eq 'HASH' && defined $_->{seq} ? ($_->{seq} => 1) : () } @$ack;
        my $err;
        for my $rec (splice @held) {
            my $verb = $ack{ $rec->{seq} } ? 'ack' : 'nak';
            $self->$verb($rec) or $err //= "$verb #$rec->{seq}: " . _text($@);
        }
        %held = ();
        @kept = ();
        _quiesce($self, \$strays, sub ($e = undef) {
            undef $lock;
            @$rel{qw(done err)} = (1, $err // $e);
            _later($_, $rel->{err}) for splice @{ $rel->{waiting} };
        }, sub { $pulling });
    };

    $fail = sub ($e) {
        my $text = _text($e);
        $release->([], sub ($x = undef) { $report->({ error => $text }) });
    };

    $finish = sub ($stopped = 0) {
        my @out = @kept;
        $close->();
        $report->({
            records => \@out, ($full ? (full => 1) : ()), ($stopped ? (stopped => 1) : ()),
            settle => sub ($ack = [], $done = undef) { $lease->{settle}->($ack, $done // sub ($e = undef) {}) },
        });
    };

    $fetch = sub {
        return $finish->($found) if defined $until && _now() >= $until;
        my $t = $self->when_up($deadline, sub {
            return if $closed;
            my $left = $deadline - _now();
            my $o = $draining || $left < $MIN_SLICE ? { no_wait => 1 }
                : { expires => $left < $COLLECT_SLICE ? $left : $COLLECT_SLICE };
            $nowait = $o->{no_wait};
            $pulling = 1;
            $self->fetch($who, $o, $got);
        }, sub ($e) {
            return if $closed;
            $draining ? $finish->() : $fail->($e);
        });
        $up_t = $t if $t;
    };

    $got = sub ($rec, $e = undef) {
        $pulling = 0;
        if ($closed) {
            if ($rec) { $self->nak($rec); $strays++ }
            return;
        }
        return lost($e) ? $fetch->() : $fail->($e) if defined $e;
        $found = $rec ? 1 : 0;
        return $nowait ? $finish->() : $fetch->() unless $rec;
        if (my $first = $held{ $rec->{seq} }) {
            @$first{qw(reply delivered)} = @$rec{qw(reply delivered)};
            return $fetch->();
        }
        push @held, $rec;
        $held{ $rec->{seq} } = $rec;
        my ($kept, $wanted);
        eval { $kept = $keep->($rec); 1 } or return $fail->($@);
        if ($kept) {
            push @kept, $rec;
            if (!$draining) {
                eval { $wanted = $want->($rec); 1 } or return $fail->($@);
                if ($wanted) {
                    return $finish->() unless $drain;
                    $draining = 1;
                }
            }
            return $finish->() if defined $limit && @kept >= $limit;
        }
        elsif (defined $max_held && ++$skipped >= $max_held) {
            $full = 1;
            return $finish->();
        }
        $fetch->();
    };

    $lease->{settle} = $release;
    $lease->{abort} = sub {
        return if $rel;
        return $release->([], sub ($e = undef) {}) if $reported;
        $release->([], sub ($e = undef) { $report->({ cancelled => 1 }) });
    };
    _later(sub { $fetch->() unless $closed });
    return $lease;
}

package # hide
    App::teai::Bus::Lease;
use v5.36;

sub cancel ($self) { $self->{abort}->() if $self->{abort}; return }
sub DESTROY ($self) { $self->{abort}->() if $self->{abort} && ${^GLOBAL_PHASE} ne 'DESTRUCT' }

package # hide
    App::teai::Bus::Scan;
use v5.36;

sub cancel ($self) { $self->{cancel}->(); return }

package App::teai::Bus;

1;
__END__

=head1 NAME

App::teai::Bus - the one NATS connection every module uses

=head1 DESCRIPTION

Wraps L<EV::Nats>, JetStream and KV into callback calls for the
stream C<TEAI>, the inboxes (C<s_SESSION>) and the KV buckets; hub
layout is in L<App::teai/CONFIGURATION>. A sub takes a callback, calls
it on the loop with C<($result)> or C<(undef, $err)>, and never runs a
nested loop. C<$err> is a server string or an L<App::teai::Err>; code
3 for the hub. Helpers: C<_text($err)>, C<_err($code, $msg, %more)>,
C<_now()>.

=head2 Connecting

=over 4

=item C<new($class, %cfg)>

Connects and returns the bus. C<%cfg> is C<Config::load> plus
C<reconnect> and C<until> (a C<now> deadline). An attempt ends within
about 6 seconds; a final failure dies with code 3 C<cannot connect to
URL: ERROR> (field C<refused> when no retry can cure it). With
C<reconnect>, later drops come back without limit, at most 5 seconds
apart.

=item C<refused($err)>

True when the C<new> error survives no retry: authentication (but
C<Authentication Timeout>) or authorization, TLS required but unused,
broken TLS setup, or a bad certificate.

=item C<lost($err)>

True for C<disconnected> or C<not connected> at the start.

=item C<refused_link($self)>

The server's text while down after a refused reconnect, else undef.

=item C<when_up($self, $until, $go, $fail)>

C<$go> once connected and not closing; else C<$fail> with code 3 C<not
connected> past C<$until>, at once without C<reconnect>. Returns a
timer to keep, or undef when it ran at once.

=item C<await($self, $start, $quiet)>

Loops until C<$start>'s completion callback runs. Returns the result,
or dies (an L<App::teai::Err> as is, anything else as code 3, with the
server text below unless C<$quiet>). C<probe($self, $start)> is
C<await> with C<$quiet> set.

=item C<nats($self)>, C<js($self)>

The L<EV::Nats> and L<EV::Nats::JetStream> objects.

=item C<now()>

The monotonic clock; every deadline of this module.

=back

=head2 Server text on errors

The server's latest words append once, as C< (server: TEXT)>, to the
next code 3 failure of C<when_up>, C<publish> or C<await>. A denied
publish fails at once with its text instead.

=head2 Hub setup

=over 4

=item C<init($self, $cb)>

Refuses a server below 2.10 or with C<max_payload> below 2097152, then
creates or updates the stream C<TEAI> and the missing buckets of
C<buckets> in C<bucket_names> order. A bucket with other settings is
left and fails C<init>.

=item C<stream_config()>

Stream C<TEAI> over C<teai.E<gt>>: file storage, limits retention,
discard old, C<max_age> 7 days, C<max_msg_size> 1048576,
C<duplicate_window> 120 seconds.

=item C<bucket_names()>, C<buckets()>

C<teai_removed> (8 days), C<teai_peers> (120 seconds), C<teai_rounds>
(30 days) and C<teai_leads>; C<max_history> 1 throughout.

=item C<version_ok($v)>

True for nats-server 2.10 or later; a leading C<v> and a suffix are
allowed.

=back

=head2 Sessions

A session is durable consumer C<s_ID> filtering C<teai.s.ID.E<gt>>:
explicit acks, 30-second ack wait, 8 idle days. Attributes are the
C<agent>, C<project> and C<role> keys of its metadata.

=over 4

=item C<new_session($self, \%attrs, $cb)>

A new id for C<$attrs-E<gt>{agent}> with the defined attributes as
metadata. Code 3 C<cannot allocate a unique session id> after 5
collisions. C<create_session($self, $agent, $cb)> is
C<new_session({agent =E<gt> $agent})>.

=item C<consumer_info($self, $session, $cb)>

The consumer info hash, or undef without an inbox.

=item C<session_attrs($self, $session, $cb)>

The attributes as a hash, or undef without a consumer.

=item C<set_session_attrs($self, $session, \%set, $cb)>

Merges C<%set> in (empty string deletes a key) and updates the
consumer. 1, or 0 without a consumer; never creates one.

=item C<attrs_of($meta)>

The attributes in consumer metadata, without C<_nats.*>, other keys
and bad values.

=item C<sessions($self, $cb)>

Every session sorted by id: C<{session, pending, held,
last_delivery, created, agent, project, role}>.

=item C<remove_session($self, $session, $cb)>

Deletes the inbox: 1, or 0 without one.

=item C<ensure_consumer($self, $session, $cb)>

Recreates a missing inbox (the C<fetch> repair); fails with
C<removed_err> on a removal mark.

=item C<latest_seq($self, $session, $cb)>

The newest stream sequence on the session's subjects, 0 when none.

=item C<mark_removed($self, $session, $by, $cb)>

Puts C<{"by":BY,"ts":UTC}> in C<teai_removed>.

=item C<removed($self, $session, $cb)>

1 with a mark, 0 without one or without the bucket.
C<removed_ids($self, \@ids, $cb)> gives the marked ones of C<@ids>,
C<{}> without the bucket.

=item C<removed_err($session)>

Code 2 C<session S was removed: run teai join for a new one>, field
C<removed> set.

=back

=head2 Key-value helpers

A write answered C<no responders> reports that error on a hub without
the bucket.

=over 4

=item C<kv_get($self, $bucket, $key, $cb)>

The value, or undef when absent or deleted.
C<kv_entry($self, $bucket, $key, $cb)> gives C<{value, revision}>.
C<kv_put($self, $bucket, $key, $bytes, $cb)> stores, with 1.

=item C<kv_entries($self, $bucket, $cb)>

Every key holding a value, plus the unreadable keys with their errors
as third argument. Fails only when the keys cannot be listed.

=item C<kv_create($self, $bucket, $key, $bytes, $cb)>

Stores only when the key holds none; the new revision.
C<kv_update($self, $bucket, $key, $bytes, $rev, $cb)> stores only at
C<$rev>. C<kv_delete($self, $bucket, $key, $cb)> deletes, with 1;
C<kv_delete_rev($self, $bucket, $key, $rev, $cb)> only at C<$rev>.

=item C<kv_conflict($err)>

True when a create, update or revisioned delete lost its race.
C<no_bucket($err)> is true without the bucket.

=back

=head2 Publishing and reading

=over 4

=item C<publish($self, $subject, \%payload, $cb)>

The stream sequence. A payload C<Wire::encode_payload> refuses fails
with its code 2 error. An unconfirmed publish retries once under the
same message id; past C<persist($secs)> it retries until C<$secs>
seconds after it started, C<no responders> included (final without
C<persist>). Giving up fails with code 3 C<unknown outcome: ERROR>.

=item C<persist($self, $secs)>

The retry window of C<publish>, in seconds.

=item C<fetch($self, $who, \%o, $cb)>

One record from a session id or a C<Lead::box> mailbox (C<no_wait> or
C<expires>, default 5 seconds): C<{seq, time, delivered, from, to,
kind, re, thread, via, body, project, agent, role, status, reply}>
with C<reply> the ack subject. A malformed record with a valid ack
subject is acked and skipped. A drop fails at once with
C<disconnected>. A C<503> repairs a session inbox once and pulls
again; a mailbox answers through its C<gone> and never repairs.

=item C<message($self, $seq, $cb)>

The stored message without C<time>, C<delivered> or C<reply>. Code 3
C<no message #N> or C<message #N is malformed>.
C<lookup($self, $seq, $until, $cb)> retries a drop to the deadline;
anything else is final.

=item C<ack($self, $rec)>, C<nak($self, $rec)>

Ack or hand back. 1, or 0 with C<$@> set. Neither waits: use
C<flush($self, $cb)> (1 once everything queued is sent).

=item C<lock_wait($self, $session, $until, $cb)>

The reader lock waited for in the loop: the handle, undef past the
deadline. Returns a timer to keep, or undef when at once.
C<slice($deadline)> is a deadline as fetch options (at most 30
seconds, C<no_wait> near it).

=back

=head2 The reading loop

=over 4

=item C<receive($self, %a, $cb)>

The loop that reads an inbox and acks. C<session> or C<box>;
C<emit> (true when it wrote the record); C<want> (true when
satisfied); C<drain>; C<wait> (default 0); C<nowait_lock>. Only
written records ack; the rest, and mail held at INT or TERM, NAK.
A held lock fails with code 4 C<session S is being read by another
process> (a mailbox reports its C<what>). INT and TERM end it with
130 or 143. Calls back with the wanted count. With C<reconnect>, a
drop waits to the deadline, then fails with code 3 C<not connected>
unless something wanted was emitted.

=item C<collect($self, %a, $cb)>

Reads without acking and returns a lease at once. C<session> or
C<box>; C<limit>, C<drain>, C<max_held>, C<deadline>, C<stop>;
C<keep> (default all); C<want>. The lock is taken without waiting.
The callback runs once with C<{busy}>, C<{error}>, C<{cancelled}>, or
C<{records, settle, full, stopped}>. C<settle($ack = [], $done =
undef)> acks what it is given, NAKs the rest held, flushes, unlocks
and calls C<$done>. C<cancel>, or dropping lease and C<settle>
unsettled, NAKs everything instead.

=item C<scan($self, %o)>

The stream through an ephemeral consumer: no acks, no reader lock.
C<filter> (default C<teai.E<gt>>); C<record> (in sequence order, true
stops; bad records skipped); C<prefilter>; C<from> (first message, a
sequence, C<{time =E<gt> UTC}>, or C<new>); C<follow> (a C<now>
deadline, or C<forever>); C<done> (once, count and code 3 error on
failure); C<label> (default C<scan>). Returns a handle whose
C<cancel> stops it and deletes its consumer. A gone consumer is
remade after the last record fetched.

=item C<thread_log($self, $thread, $cb)>

A C<scan> without C<follow>, labelled C<log>: one thread's records in
sequence order. Returns the scan's handle.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

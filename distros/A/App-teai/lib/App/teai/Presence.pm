package App::teai::Presence;
use v5.36;
use EV;
use Cpanel::JSON::XS ();
use Cpanel::JSON::XS::Type ();
use Scalar::Util ();
use App::teai::Config ();
use App::teai::Wire ();

our $VERSION = '0.08';

my $BUCKET = 'teai_peers';
my $BEAT = 40;
my $RETRY = 1;
my $STOP_WAIT = 1;
my %KINDS = map { $_ => 1 } qw(mcp waiter wait exec);
my %INTERACTIVE = map { $_ => 1 } qw(mcp waiter wait);
my $KEY = qr/\A([A-Za-z0-9_-]{1,64})\.([A-Za-z0-9_-]{1,64})\.[1-9]\d*-\d+\z/;
my $JSON = Cpanel::JSON::XS->new->utf8->canonical;

sub key ($session) {
    require App::teai::Hook;
    my $start = App::teai::Hook::starttime($$) // 0;
    return App::teai::Config::host() . ".$session.$$-$start";
}

sub _beat_secs () {
    my $v = $ENV{TEAI_TEST_PRESENCE_BEAT};
    return defined $v && $v =~ /\A\d+(?:\.\d+)?\z/ && $v > 0 ? $v : $BEAT;
}

sub new ($class, %a) {
    my $self = bless { kind => $a{kind}, session => $a{session}, getter => $a{bus} }, $class;
    local $@;
    eval {
        $self->{key} = key($a{session});
        $self->{agent} = App::teai::Config::agent_of($a{session});
        $self->{project} = eval { App::teai::Config::project() };
        $self->{role} = eval { App::teai::Config::role() };
        $self->{beat} = _beat_secs();
        $self->_arm(0);
        1;
    };
    return $self;
}

sub _arm ($self, $after) {
    Scalar::Util::weaken(my $weak = $self);
    EV::now_update();
    my $t = EV::timer $after, 0, sub { $weak->_beat if $weak };
    $t->keepalive(0);
    $self->{timer} = $t;
}

sub _retry ($self) { $self->_arm($RETRY) unless $self->{stopped} }

sub _beat ($self) {
    return if $self->{stopped};
    local $@;
    Scalar::Util::weaken(my $weak = $self);
    my $sent = eval {
        my $bus = $self->{getter}->();
        return 0 unless $bus && $bus->nats && $bus->nats->is_connected;
        Scalar::Util::weaken(my $via = $bus);
        $self->_arm($self->{beat});
        $bus->session_attrs($self->{session}, sub ($attrs, $err = undef, @) {
            local $@;
            eval {
                return if !$weak || $weak->{stopped};
                return $weak->_retry unless $via;
                if (!defined $err) { @$weak{qw(read attrs)} = (1, $attrs) }
                elsif (!$weak->{read}) { return App::teai::Bus::no_bucket($err) ? () : $weak->_retry }
                $weak->_write($via, $weak->_fields);
            };
        });
        1;
    };
    eval { $self->_arm($RETRY) } unless $sent || $self->{stopped};
}

sub _fields ($self) {
    my $attrs = $self->{attrs};
    my $own = $attrs && defined $attrs->{agent};
    return {
        agent => $own ? $attrs->{agent} : $self->{agent}, kind => $self->{kind}, pid => 0 + $$,
        project => $own ? $attrs->{project} : $self->{project},
        role => $own ? $attrs->{role} : $self->{role},
    };
}

sub _write ($self, $bus, $v) {
    Scalar::Util::weaken(my $weak = $self);
    Scalar::Util::weaken(my $via = $bus);
    $bus->removed($self->{session}, sub ($gone, $err = undef) {
        local $@;
        eval {
            return if !$weak || $weak->{stopped};
            return $weak->_retry unless $via;
            return $weak->_gone($via) if $gone;
            $weak->_put($via, $v);
        };
    });
}

sub _gone ($self, $bus) {
    $self->{stopped} = 1;
    delete @$self{qw(timer via)};
    $bus->kv_delete($BUCKET, $self->{key}, sub (@) {});
}

sub _put ($self, $bus, $v) {
    my $bytes = $JSON->encode({ %$v, ts => App::teai::Wire::utc_now() });
    Scalar::Util::weaken(my $weak = $self);
    $bus->kv_put($BUCKET, $self->{key}, $bytes, sub ($ok = undef, $err = undef, @) {
        local $@;
        eval { $weak->_retry if $weak && !$ok && !App::teai::Bus::no_bucket($err) };
    });
    Scalar::Util::weaken($self->{via} = $bus);
}

sub stop ($self) {
    local $@;
    eval {
        if (!$self->{stopped}++) {
            delete $self->{timer};
            my $bus = delete $self->{via};
            if ($bus && $bus->nats && $bus->nats->is_connected) {
                my $over;
                EV::now_update();
                my $guard = EV::timer $STOP_WAIT, 0, sub { $over = 1 };
                $bus->kv_delete($BUCKET, $self->{key}, sub (@) { $over = 1 });
                EV::run(EV::RUN_ONCE) until $over;
            }
        }
        1;
    };
    return;
}

sub interactive ($live) { ref $live eq 'ARRAY' && grep({ defined && $INTERACTIVE{$_} } @$live) ? 1 : 0 }

sub _value ($bytes) {
    my $types;
    my $v = eval { $JSON->decode($bytes, $types) };
    return undef unless ref $v eq 'HASH' && defined $v->{kind} && !ref $v->{kind} && $KINDS{ $v->{kind} };
    my $t = ref $types eq 'HASH' ? $types->{ts} : undef;
    return undef unless defined $t && !ref $t && $t == Cpanel::JSON::XS::Type::JSON_TYPE_STRING();
    return $v;
}

sub _attrs ($session, $v) {
    my $a = App::teai::Bus::attrs_of($v);
    return { agent => $a->{agent} // App::teai::Config::agent_of($session), project => $a->{project}, role => $a->{role} };
}

sub list ($bus, $cb) {
    $bus->kv_entries($BUCKET, sub ($entries, $err = undef, $failed = {}) {
        return $cb->(undef, $err) if defined $err;
        my $list = _sessions($entries, $failed);
        $bus->removed_ids([ sort keys %$list ], sub ($gone, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            delete @$list{ keys %$gone };
            $cb->($list);
        });
    });
}

sub _sessions ($entries, $failed) {
    my %by;
    for my $k (sort keys %$entries) {
        my ($host, $session) = $k =~ $KEY or next;
        my $v = _value($entries->{$k}) or next;
        my $s = $by{$session} //= { kinds => {}, hosts => {} };
        $s->{kinds}{ $v->{kind} } = 1;
        $s->{hosts}{$host} = 1;
        next if defined $s->{seen} && $v->{ts} le $s->{seen};
        $s->{seen} = $v->{ts};
        $s->{attrs} = _attrs($session, $v);
    }
    my %list = map {
        my $s = $by{$_};
        ($_ => { live => [ sort keys %{ $s->{kinds} } ], hosts => [ sort keys %{ $s->{hosts} } ], seen => $s->{seen}, %{ $s->{attrs} } })
    } keys %by;
    for my $k (sort keys %$failed) {
        my (undef, $session) = $k =~ $KEY or next;
        $list{$session} //= { live => undef, seen => undef, error => $failed->{$k} };
    }
    return \%list;
}

1;
__END__

=head1 NAME

App::teai::Presence - which processes serve a session now

=head1 DESCRIPTION

A long-lived process (MCP server, waiter, C<teai wait>, C<teai exec>)
keeps one entry in C<teai_peers>: key C<HOST.SESSION.PID-STARTTIME>,
value C<{agent, kind, pid, project, role, ts}> (C<kind> C<mcp>,
C<waiter>, C<wait> or C<exec>). Fork first, then create it. Written at
once, then every 40 seconds; lapse after 120. Advisory, never dies.

=over 4

=item C<new($class, %a)>

Options C<kind>, C<session> and C<bus> (a code ref returning the
L<App::teai::Bus>, held weakly). Schedules the first write.

=item C<stop()>

Stops the writes and deletes the entry when the bus is still
connected. Runs the event loop while it waits: call it after the
caller's loop returns, or before C<EV::break>.

=item C<key($session)>

This process's entry key for C<$session>.

=item C<list($bus, $cb)>

C<{SESSION =E<gt> {live =E<gt> [KINDS], hosts, seen, agent, project,
role}}>: distinct sorted kinds and hosts, newest C<ts>, identity from
its entry. Sessions with a removal mark are left out; unreadable ones
list C<live> and C<seen> as undef with the error in C<error>. Fails
only when the keys or marks cannot be listed.

=item C<interactive($live)>

1 when the kinds hold C<mcp>, C<waiter> or C<wait>; C<exec> alone is
not interactive.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

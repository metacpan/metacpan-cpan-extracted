package App::teai::Lead;
use v5.36;
use EV;
use Cpanel::JSON::XS ();
use Digest::SHA ();
use Time::HiRes ();
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Presence ();
use App::teai::Wire ();

our $VERSION = '0.08';

my $BUCKET = 'teai_leads';
my $AGE = 120;
my $ACK_WAIT = 30;
my $INACTIVE = 30 * 86400;
my $EPOCH = qr/\A[1-9][0-9]{0,15}\z/;
my $MAX_LOCK = 64;
my $JSON = Cpanel::JSON::XS->new->utf8->canonical;

sub _err ($code, $msg, %more) { eval { App::teai::Err::fail($code, $msg, %more) }; $@ }
sub _later ($cb, @args) { EV::once undef, 0, 0, sub { $cb->(@args) } }
sub _is_err ($e) { ref $e && eval { $e->isa('App::teai::Err') } ? 1 : 0 }
sub _broker ($e) { _is_err($e) ? $e : _err(3, App::teai::Bus::_text($e)) }
sub _bucket ($e) {
    App::teai::Bus::no_bucket($e) ? _err(3, "the hub has no $BUCKET bucket: run teai init", no_leads => 1) : _broker($e);
}
sub no_leads ($e) { _is_err($e) && $e->{no_leads} ? 1 : 0 }
sub _not_lead ($project) { _err(2, "this session is not the lead of $project") }
sub _no_longer ($project) { _err(2, "this session is no longer the lead of $project") }
sub _malformed ($project) { _err(3, "the lease of $project in $BUCKET is malformed") }
sub _missing ($project, $epoch) {
    _err(2, "the project mailbox of $project (epoch $epoch) is missing: run teai session lead $project");
}

sub consumer ($project, $epoch) { "p_${project}_e$epoch" }

sub _age () {
    my $v = $ENV{TEAI_TEST_LEAD_AGE};
    return defined $v && $v =~ /\A[0-9]+(?:\.[0-9]+)?\z/ && $v > 0 ? $v : $AGE;
}

sub _value ($bytes) {
    my $v = eval { $JSON->decode($bytes // '') };
    return undef unless ref $v eq 'HASH' && App::teai::Wire::valid_id($v->{session})
        && defined $v->{epoch} && !ref $v->{epoch} && $v->{epoch} =~ $EPOCH;
    my $since = defined $v->{since} && !ref $v->{since} ? $v->{since} : undef;
    return { session => $v->{session}, epoch => 0 + $v->{epoch}, since => $since };
}

sub _read ($bus, $project, $cb) {
    return _later($cb, undef, _err(2, "invalid project id '" . ($project // '') . "'"))
        unless App::teai::Wire::valid_id($project);
    $bus->kv_entry($BUCKET, $project, sub ($entry, $err = undef) {
        return $cb->(undef, _bucket($err)) if defined $err;
        return $cb->(undef) unless $entry;
        $cb->({ %{ _value($entry->{value}) // {} }, revision => $entry->{revision} });
    });
}

sub lease ($bus, $project, $cb) {
    _read($bus, $project, sub ($l, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(undef) unless $l;
        return $cb->(undef, _malformed($project)) unless defined $l->{session};
        $cb->($l);
    });
}

sub leases ($bus, $cb) {
    $bus->kv_entries($BUCKET, sub ($entries, $err = undef, $failed = undef) {
        return $cb->({}) if defined $err && App::teai::Bus::no_bucket($err);
        return $cb->(undef, _broker($err)) if defined $err;
        if (ref $failed eq 'HASH' && %$failed) {
            my ($key) = sort keys %$failed;
            return $cb->(undef, _broker("cannot read the lease of $key: " . App::teai::Bus::_text($failed->{$key})));
        }
        my %out = map {
            my $v = App::teai::Wire::valid_id($_) ? _value($entries->{$_}) : undef;
            $v ? ($_ => $v) : ();
        } keys %$entries;
        $cb->(\%out);
    });
}

sub release ($bus, $session, $cb) {
    leases($bus, sub ($all, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        my @todo = sort grep { $all->{$_}{session} eq $session } keys %$all;
        my $next = sub {
            my $again = __SUB__;
            my $project = shift @todo // return $cb->(1);
            _read($bus, $project, sub ($l, $e = undef) {
                return $cb->(undef, $e) if defined $e;
                return $again->() unless $l && ($l->{session} // '') eq $session;
                $bus->kv_delete_rev($BUCKET, $project, $l->{revision}, sub ($ok, $e2 = undef) {
                    return $again->() if !defined $e2 || App::teai::Bus::kv_conflict($e2);
                    $cb->(undef, _broker($e2));
                });
            });
        };
        $next->();
    });
}

sub check ($bus, $project, $session, $cb) {
    lease($bus, $project, sub ($l, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(undef, _not_lead($project)) unless $l && $l->{session} eq $session;
        $cb->($l->{epoch});
    });
}

sub _call ($bus, $verb, @args) {
    my $cb = pop @args;
    my $ok = eval { $bus->js->$verb('TEAI', @args, sub ($r, $err = undef, @) { $cb->($r, $err) }); 1 };
    _later($cb, undef, $@) unless $ok;
}

sub _info ($bus, $name, $cb) {
    _call($bus, 'consumer_info', $name, sub ($info, $err = undef) {
        return $cb->($info) unless defined $err;
        return $cb->(undef) if !ref $err && $err =~ /\bconsumer not found\b/;
        $cb->(undef, _broker($err));
    });
}

sub box ($bus, $project, $session, $epoch) {
    my $name = consumer($project, $epoch);
    my $lock = "p_$project";
    $lock = 'p_' . Digest::SHA::sha1_hex($project) if length $lock > $MAX_LOCK;
    return {
        consumer => $name, lock => $lock, what => "the project mailbox of $project",
        gone => sub ($cb) {
            lease($bus, $project, sub ($l, $err = undef) {
                return $cb->(undef, $err) if defined $err;
                return $cb->(undef, _no_longer($project)) unless $l && $l->{session} eq $session && $l->{epoch} == $epoch;
                _info($bus, $name, sub ($info, $e = undef) {
                    return $cb->(undef, $e) if defined $e;
                    return $cb->(1) if $info;
                    $cb->(undef, _missing($project, $epoch));
                });
            });
        },
    };
}

sub _live ($bus, $session, $cb) {
    App::teai::Presence::list($bus, sub ($list, $err = undef) {
        return $cb->(undef, _err(3, 'the hub has no teai_peers bucket: run teai init'))
            if defined $err && App::teai::Bus::no_bucket($err);
        return $cb->(undef, _broker($err)) if defined $err;
        my $p = $list->{$session};
        $cb->($p && (!$p->{live} || @{ $p->{live} }) ? 1 : 0);
    });
}

sub vet ($bus, $project, $session, $take, $cb) {
    _read($bus, $project, sub ($l, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(undef) unless $l;
        my $holder = $l->{session};
        return $cb->($l) if $take || defined $holder && $holder eq $session;
        return $cb->(undef, _malformed($project)) unless defined $holder;
        _live($bus, $holder, sub ($live, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            return $cb->(undef, _err(1, "project $project has a live lead $holder; add --take to take it over")) if $live;
            my $t = App::teai::Wire::utc_epoch($l->{since});
            if (defined $t && Time::HiRes::time() - $t < _age()) {
                return $cb->(undef, _err(1, "project $project is led by $holder since $l->{since};"
                    . " without --take it can be taken over $AGE seconds after that"));
            }
            $cb->($l);
        });
    });
}

sub _epochs ($bus, $project, $cb) {
    my $name = qr/\Ap_\Q$project\E_e([1-9][0-9]{0,15})\z/;
    _call($bus, 'consumer_list', sub ($r, $err = undef) {
        return $cb->(undef, _broker($err)) if defined $err;
        my %have;
        for my $c (ref $r eq 'HASH' && ref $r->{consumers} eq 'ARRAY' ? @{ $r->{consumers} } : ()) {
            my ($m) = ref $c eq 'HASH' && ($c->{name} // '') =~ $name or next;
            $have{ 0 + $m } = $c;
        }
        $cb->(\%have);
    });
}

sub _config ($project, $epoch, $below) {
    my $floor = ref $below eq 'HASH' && ref $below->{ack_floor} eq 'HASH' ? $below->{ack_floor}{stream_seq} // 0 : undef;
    return {
        durable_name => consumer($project, $epoch),
        filter_subject => "teai.p.$project.>",
        (defined $floor ? (deliver_policy => 'by_start_sequence', opt_start_seq => 0 + $floor + 1)
            : (deliver_policy => 'all')),
        ack_policy => 'explicit',
        ack_wait => int App::teai::Wire::ns($ACK_WAIT),
        inactive_threshold => int App::teai::Wire::ns($INACTIVE),
    };
}

sub _drop ($bus, $project, $names, $cb) {
    my @todo = @$names;
    my $next = sub {
        my $again = __SUB__;
        my $name = shift @todo // return $cb->(1);
        _call($bus, 'consumer_delete', $name, sub ($r, $err = undef) {
            return $again->() if !defined $err || !ref $err && $err =~ /\bconsumer not found\b/;
            $cb->(undef, _err(3, "cannot delete $name: " . App::teai::Bus::_text($err) . "; run teai session lead $project"));
        });
    };
    $next->();
}

sub _below ($project, $epoch, $have) { [ map { consumer($project, $_) } sort { $a <=> $b } grep { $_ < $epoch } keys %$have ] }

sub fence ($bus, $project, $epoch, $cb) {
    _epochs($bus, $project, sub ($have, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        _drop($bus, $project, _below($project, $epoch, $have), $cb);
    });
}

sub reader ($bus, $project, $session, $cb) {
    $bus->removed($session, sub ($gone, $err = undef) {
        return $cb->(undef, _broker($err)) if defined $err;
        return $cb->(undef, App::teai::Bus::removed_err($session)) if $gone;
        check($bus, $project, $session, sub ($epoch, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            _epochs($bus, $project, sub ($have, $e2 = undef) {
                return $cb->(undef, $e2) if defined $e2;
                return $cb->(undef, _missing($project, $epoch)) unless $have->{$epoch};
                _drop($bus, $project, _below($project, $epoch, $have), sub ($ok, $e3 = undef) {
                    defined $e3 ? $cb->(undef, $e3) : $cb->(box($bus, $project, $session, $epoch));
                });
            });
        });
    });
}

sub _rotate ($bus, $project, $session, $epoch, $cb) {
    my $name = consumer($project, $epoch);
    my $fenced = sub ($made) {
        lease($bus, $project, sub ($l, $err = undef) {
            return $cb->(undef, $err) if defined $err;
            if (!$l || $l->{session} ne $session || $l->{epoch} != $epoch) {
                my $lost = _no_longer($project);
                return $made ? _drop($bus, $project, [$name], sub (@) { $cb->(undef, $lost) }) : $cb->(undef, $lost);
            }
            fence($bus, $project, $epoch, sub ($ok, $e = undef) { defined $e ? $cb->(undef, $e) : $cb->({ epoch => $epoch }) });
        });
    };
    _epochs($bus, $project, sub ($have, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $fenced->(0) if $have->{$epoch};
        my ($below) = sort { $b <=> $a } grep { $_ < $epoch } keys %$have;
        my $config = _config($project, $epoch, defined $below ? $have->{$below} : undef);
        _call($bus, 'consumer_create', $config, sub ($info, $e = undef) { defined $e ? $cb->(undef, _broker($e)) : $fenced->(1) });
    });
}

sub take ($bus, $project, $session, $take, $cb) {
    my $conflicts = 0;
    my $attempt = sub {
        my $again = __SUB__;
        vet($bus, $project, $session, $take, sub ($l, $err = undef) {
            return $cb->(undef, $err) if defined $err;
            return _rotate($bus, $project, $session, $l->{epoch}, $cb) if $l && ($l->{session} // '') eq $session;
            _epochs($bus, $project, sub ($have, $e = undef) {
                return $cb->(undef, $e) if defined $e;
                my ($top) = sort { $b <=> $a } ($l && $l->{epoch} // 0), keys %$have;
                my $epoch = $top + 1;
                my $bytes = $JSON->encode({ session => $session, epoch => $epoch, since => App::teai::Wire::utc_now() });
                my $wrote = sub ($rev, $e2 = undef) {
                    return _rotate($bus, $project, $session, $epoch, $cb) unless defined $e2;
                    return $cb->(undef, _bucket($e2)) unless App::teai::Bus::kv_conflict($e2);
                    return $again->() unless $conflicts++;
                    $cb->(undef, _err(1, "the lead of $project changed while taking it; run it again"));
                };
                $l ? $bus->kv_update($BUCKET, $project, $bytes, $l->{revision}, $wrote)
                   : $bus->kv_create($BUCKET, $project, $bytes, $wrote);
            });
        });
    };
    $attempt->();
}

1;
__END__

=head1 NAME

App::teai::Lead - one lead session per project, fenced on takeover

=head1 DESCRIPTION

At most one session leads a project and reads its mailbox; see
L<App::teai/session lead>. The lease is key P of C<teai_leads> holding
C<{session, epoch, since}>, changed only by compare-and-set. The lead
reads C<teai.p.P.E<gt>> through C<p_P_eEPOCH> (explicit acks, 30-second
ack wait, 30 idle days); a new lead takes a higher epoch and deleting
the older consumers fences their readers. Errors are
L<App::teai::Err> objects; code 3 for the hub.

=over 4

=item C<lease($bus, $project, $cb)>

C<{session, epoch, since, revision}>, or undef without a lead. Code 2
C<invalid project id 'P'>; code 3 for a malformed lease or a hub
without C<teai_leads> (C<no_leads> is true of the latter).

=item C<no_leads($err)>

True for the missing C<teai_leads> bucket error.

=item C<leases($bus, $cb)>

C<{P =E<gt> {session, epoch, since}}> of every well-formed lease,
C<{}> without the bucket.

=item C<check($bus, $project, $session, $cb)>

The lease epoch when C<$session> holds it, else code 2 C<this session
is not the lead of P>.

=item C<release($bus, $session, $cb)>

Deletes every lease C<$session> holds by compare-and-set, so a lease
taken meanwhile stays. Epoch consumers stay for the next lead.

=item C<consumer($project, $epoch)>

C<p_P_eEPOCH>.

=item C<box($bus, $project, $session, $epoch)>

The mailbox hash for C<Bus::receive>, C<Bus::collect> and C<Bus::fetch>:
C<consumer>, C<lock> (C<p_P>, hashed past 64 characters), C<what>, and
C<gone>, which re-reads the lease on a deleted consumer: 1 to retry,
code 2 C<this session is no longer the lead of P>, code 2 C<the
project mailbox of P (epoch N) is missing: run teai session lead P>.

=item C<reader($bus, $project, $session, $cb)>

The lead's read path: removal check, C<check>, delete of older epoch
consumers, then the C<box>. Fails with the missing-mailbox error above
when C<p_P_eN> is missing. Never creates a consumer.

=item C<fence($bus, $project, $epoch, $cb)>

Deletes every C<p_P_eM> below C<$epoch>. Unacked mail of fenced readers
goes to the new lead.

=item C<vet($bus, $project, $session, $take, $cb)>

The lease, or undef. Without C<$take> and not held by C<$session>,
refuses with code 1 (C<project P has a live lead S; add --take to take
it over>; C<project P is led by S since TS; ... 120 seconds ...> for a
lease under 120 seconds).

=item C<take($bus, $project, $session, $take, $cb)>

Makes C<$session> the lead at a higher epoch and calls back with
C<{epoch =E<gt> N}>. A conflicting write retries once, then fails with
code 1 C<the lead of P changed while taking it; run it again>. A
rotation cut short is finished by the next C<reader> or by running
C<teai session lead P> again.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

package App::teai::Round;
use v5.36;
use EV;
use Cpanel::JSON::XS ();
use Digest::SHA ();
use Encode ();
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Config ();
use App::teai::Presence ();
use App::teai::Wire ();

our $VERSION = '0.08';

my $BUCKET = 'teai_rounds';
my $CAS_TRIES = 3;
my $JSON = Cpanel::JSON::XS->new->utf8->canonical;
my $SEQ = qr/\A[1-9][0-9]{0,15}\z/;

sub key ($project, $thread) { "$project.$thread" }

sub _err ($code, $msg, %more) { eval { App::teai::Err::fail($code, $msg, %more) }; $@ }
sub _later ($cb, @args) { EV::once undef, 0, 0, sub { $cb->(@args) } }
sub _is_err ($e) { ref $e && eval { $e->isa('App::teai::Err') } ? 1 : 0 }
sub _broker ($e) { _is_err($e) ? $e : _err(3, App::teai::Bus::_text($e)) }

sub _bucket ($e) {
    return _err(3, "the hub has no $BUCKET bucket: run teai init") if App::teai::Bus::no_bucket($e);
    return _broker($e);
}

sub _led_by ($rec) { _err(2, "round $rec->{thread} is led by $rec->{lead}; run this as that session") }

sub _ids ($project, $thread) {
    return _err(2, "invalid project id '" . ($project // '') . "'") unless App::teai::Wire::valid_id($project);
    return _err(2, "invalid thread '" . ($thread // '') . "'") unless App::teai::Wire::valid_id($thread);
    return undef;
}

sub _valid ($r) {
    return 0 unless ref $r eq 'HASH' && ref $r->{members} eq 'HASH' && %{ $r->{members} } && ref $r->{brief} eq 'HASH';
    return 0 if grep { !App::teai::Wire::valid_id($r->{$_}) } qw(thread project lead);
    return 0 unless defined $r->{created} && !ref $r->{created}
        && ($r->{brief}{sha1} // '') =~ /\A[0-9a-f]{40}\z/ && ($r->{brief}{bytes} // '') =~ /\A[0-9]+\z/;
    for my $name (keys %{ $r->{members} }) {
        my $m = $r->{members}{$name};
        return 0 unless App::teai::Wire::valid_id($name) && ref $m eq 'HASH' && App::teai::Wire::valid_id($m->{session})
            && ref $m->{seqs} eq 'ARRAY' && @{ $m->{seqs} };
        return 0 if grep { !defined $_ || ref $_ || $_ !~ $SEQ } @{ $m->{seqs} };
    }
    return 1;
}

sub _seq ($items, $step, $cb) {
    my @todo = @$items;
    my @out;
    my $next;
    $next = sub {
        if (!@todo) { undef $next; return $cb->(\@out) }
        $step->(shift @todo, sub ($v, $e = undef, @) {
            if (defined $e) { undef $next; return $cb->(undef, $e) }
            push @out, $v;
            $next->();
        });
    };
    $next->();
}

sub _all ($tasks, $cb) {
    my @out;
    my $left = @$tasks;
    my $over;
    for my $i (0 .. $#$tasks) {
        $tasks->[$i]->(sub ($v, $e = undef, @) {
            return if $over;
            if (defined $e) { $over = 1; return $cb->(undef, $e) }
            $out[$i] = $v;
            $cb->(\@out) unless --$left;
        });
    }
}

sub get ($bus, $project, $thread, $cb) {
    my $bad = _ids($project, $thread);
    return _later($cb, undef, $bad) if $bad;
    $bus->kv_entry($BUCKET, key($project, $thread), sub ($entry, $err = undef) {
        return $cb->(undef, _bucket($err)) if defined $err;
        return $cb->(undef) unless $entry;
        my $rec = eval { $JSON->decode($entry->{value}) };
        return $cb->(undef, _err(3, "the record of round $thread in project $project is malformed")) unless _valid($rec);
        $cb->({ record => $rec, revision => $entry->{revision} });
    });
}

sub _round ($bus, $project, $thread, $cb) {
    get($bus, $project, $thread, sub ($got, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        return $cb->(undef, _err(1, "no round $thread in project $project")) unless $got;
        $cb->($got);
    });
}

sub list ($bus, $project, $cb) {
    return _later($cb, undef, _err(2, "invalid project id '$project'"))
        if defined $project && !App::teai::Wire::valid_id($project);
    $bus->kv_entries($BUCKET, sub ($entries, $err = undef, $failed = undef) {
        return $cb->(undef, _bucket($err)) if defined $err;
        if (ref $failed eq 'HASH' && %$failed) {
            my ($key) = sort keys %$failed;
            return $cb->(undef, _bucket("cannot read $key: " . App::teai::Bus::_text($failed->{$key})));
        }
        my @found;
        for my $k (keys %$entries) {
            next if defined $project && index($k, "$project.") != 0;
            my $rec = eval { $JSON->decode($entries->{$k}) };
            next unless _valid($rec) && key($rec->{project}, $rec->{thread}) eq $k;
            push @found, $rec;
        }
        $cb->([ sort { $a->{created} cmp $b->{created} || $a->{thread} cmp $b->{thread} } @found ]);
    });
}

sub _members ($list) {
    return _err(2, 'no members') unless ref $list eq 'ARRAY' && @$list;
    my %seen;
    for my $m (@$list) {
        my ($name, $session) = ref $m eq 'ARRAY' ? @$m : ();
        return _err(2, "invalid member '" . ($name // '') . '=' . ($session // '') . "': give NAME=SESSION")
            unless App::teai::Wire::valid_id($name) && App::teai::Wire::valid_id($session);
        return _err(2, "member $name is given twice") if $seen{$name}++;
    }
    return undef;
}

sub _brief_of ($body) {
    my $octets = Encode::encode('UTF-8', $body);
    return { bytes => length $octets, sha1 => Digest::SHA::sha1_hex($octets) };
}

sub _body ($bus, $rec, $cb) {
    my %seen;
    my @seqs = sort { $b <=> $a } grep { !$seen{$_}++ } map { @{ $_->{seqs} } } values %{ $rec->{members} };
    my $next;
    $next = sub {
        if (!@seqs) {
            undef $next;
            return $cb->(undef, _err(3, "the brief of round $rec->{thread} is not in the stream any more"));
        }
        $bus->message(shift @seqs, sub ($m, $e = undef) {
            if (defined $e) {
                return $next->() if App::teai::Bus::_text($e) =~ /\A(?:no message #[0-9]+|message #[0-9]+ is malformed)\z/;
                undef $next;
                return $cb->(undef, _broker($e));
            }
            my $brief = _brief_of($m->{body} // '');
            return $next->() unless $brief->{sha1} eq $rec->{brief}{sha1} && $brief->{bytes} == $rec->{brief}{bytes};
            undef $next;
            $cb->($m->{body});
        });
    };
    $next->();
}

sub _vet ($bus, $members, $cb) {
    _seq($members, sub ($m, $done) {
        my ($name, $session) = @$m;
        $bus->removed($session, sub ($gone, $e = undef) {
            return $done->(undef, _broker($e)) if defined $e;
            return $done->(undef, _err(2, "member $name: session $session was removed")) if $gone;
            $bus->consumer_info($session, sub ($info, $e2 = undef) {
                return $done->(undef, _broker($e2)) if defined $e2;
                $done->($info ? '' : "member $name: session $session has no inbox yet; the brief waits until it is created");
            });
        });
    }, sub ($notes, $e = undef) { defined $e ? $cb->(undef, $e) : $cb->([ grep { length } @$notes ]) });
}

sub _publish_all ($bus, $lead, $payload, $members, $cb) {
    my (@sent, @failed);
    _seq($members, sub ($m, $done) {
        my ($name, $session) = @$m;
        $bus->publish(App::teai::Wire::session_subject($session, $lead), $payload, sub ($seq, $e = undef) {
            if (defined $e) { push @failed, { name => $name, session => $session, error => App::teai::Bus::_text($e) } }
            else { push @sent, { name => $name, session => $session, seq => $seq } }
            $done->(1);
        });
    }, sub (@) { $cb->(\@sent, \@failed) });
}

sub _write ($bus, $project, $thread, $got, $change, $cb) {
    my $key = key($project, $thread);
    my $tries = 0;
    my $try;
    $try = sub ($got) {
        my ($rec, $rev);
        if (!eval { ($rec, $rev) = $change->($got); 1 }) { undef $try; return $cb->(undef, $@) }
        my $bytes = $JSON->encode($rec);
        my $done = sub ($r, $e = undef, @) {
            if (!defined $e) { undef $try; return $cb->($rec) }
            if (App::teai::Bus::kv_conflict($e) && ++$tries < $CAS_TRIES) {
                return get($bus, $project, $thread, sub ($again, $e2 = undef) {
                    if (defined $e2) { undef $try; return $cb->(undef, $e2) }
                    $try->($again);
                });
            }
            undef $try;
            $cb->(undef, _bucket($e));
        };
        defined $rev ? $bus->kv_update($BUCKET, $key, $bytes, $rev, $done) : $bus->kv_create($BUCKET, $key, $bytes, $done);
    };
    $try->($got);
}

sub _unrecorded ($e, $thread, $result) {
    return _err(3, "round $thread not recorded: " . App::teai::Bus::_text($e), result => $result);
}

sub _deliver ($bus, $d, $cb) {
    my $payload = {
        kind => 'msg', thread => $d->{thread}, body => $d->{body}, project => $d->{project},
        agent => App::teai::Config::agent_of($d->{lead}), role => $d->{role},
    };
    return _later($cb, undef, $@) unless eval { App::teai::Wire::encode_payload($payload); 1 };
    _vet($bus, $d->{members}, sub ($warnings, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        _publish_all($bus, $d->{lead}, $payload, $d->{members}, sub ($sent, $failed) {
            my $result = { sent => $sent, failed => $failed, warnings => $warnings };
            return $cb->($result) unless @$sent;
            my $change = sub ($got) { $d->{change}->($got, $sent) };
            _write($bus, $d->{project}, $d->{thread}, $d->{got}, $change, sub ($r, $e = undef) {
                defined $e ? $cb->(undef, _unrecorded($e, $d->{thread}, $result)) : $cb->($result);
            });
        });
    });
}

sub start ($bus, @args) {
    my $cb = pop @args;
    my %a = @args;
    my ($project, $thread, $lead, $add) = @a{qw(project thread lead add)};
    my $bad = _ids($project, $thread) // _members($a{members});
    $bad //= _err(2, "invalid session id '" . ($lead // '') . "'") unless App::teai::Wire::valid_id($lead);
    return _later($cb, undef, $bad) if $bad;
    my @members = sort { $a->[0] cmp $b->[0] } @{ $a{members} };
    my $exists = "round $thread exists in project $project; add --add to add members";
    get($bus, $project, $thread, sub ($got, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        my $go = sub ($body) {
            my $brief = _brief_of($body);
            my $change = sub ($now, $sent) {
                my %new = map { ($_->{name}, { session => $_->{session}, seqs => [ $_->{seq} ] }) } @$sent;
                if (!$now) {
                    App::teai::Err::fail(3, 'its record is gone') if $add;
                    return ({
                        thread => $thread, project => $project, lead => $lead,
                        created => App::teai::Wire::utc_now(), brief => $brief, members => \%new,
                    }, undef);
                }
                my $rec = $now->{record};
                App::teai::Err::fail(3, 'another start created it meanwhile') unless $add;
                App::teai::Err::fail(3, "it is led by $rec->{lead} now") if $rec->{lead} ne $lead;
                for my $name (sort keys %new) {
                    App::teai::Err::fail(3, "$name was added to it meanwhile") if $rec->{members}{$name};
                }
                return ({ %$rec, members => { %{ $rec->{members} }, %new } }, $now->{revision});
            };
            _deliver($bus, {
                project => $project, thread => $thread, lead => $lead, role => $a{role}, body => $body,
                members => \@members, got => $got, change => $change,
            }, $cb);
        };
        if (!$add) {
            return $cb->(undef, _err(2, $exists)) if $got;
            return $go->($a{body} // '');
        }
        return $cb->(undef, _err(1, "no round $thread in project $project")) unless $got;
        my $rec = $got->{record};
        return $cb->(undef, _led_by($rec)) if $rec->{lead} ne $lead;
        for my $m (@members) {
            return $cb->(undef, _err(2, "$m->[0] is already in round $thread")) if $rec->{members}{ $m->[0] };
        }
        _body($bus, $rec, sub ($body, $e = undef) { defined $e ? $cb->(undef, $e) : $go->($body) });
    });
}

sub resend ($bus, @args) {
    my $cb = pop @args;
    my %a = @args;
    my ($project, $thread, $lead) = @a{qw(project thread lead)};
    my $bad = _ids($project, $thread);
    $bad //= _err(2, "invalid session id '" . ($lead // '') . "'") unless App::teai::Wire::valid_id($lead);
    $bad //= _err(2, 'no members') unless ref $a{names} eq 'ARRAY' && @{ $a{names} };
    my %seen;
    for my $name (ref $a{names} eq 'ARRAY' ? @{ $a{names} } : ()) {
        $bad //= _err(2, "member $name is given twice") if $seen{$name}++;
    }
    return _later($cb, undef, $bad) if $bad;
    my @names = sort keys %seen;
    _round($bus, $project, $thread, sub ($got, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        my $rec = $got->{record};
        return $cb->(undef, _led_by($rec)) if $rec->{lead} ne $lead;
        for my $name (@names) {
            return $cb->(undef, _err(2, "no member $name in round $thread")) unless $rec->{members}{$name};
        }
        my $change = sub ($now, $sent) {
            App::teai::Err::fail(3, 'its record is gone') unless $now;
            my %members = %{ $now->{record}{members} };
            for my $s (@$sent) {
                my $m = $members{ $s->{name} } or App::teai::Err::fail(3, "member $s->{name} is gone from it");
                $members{ $s->{name} } = { %$m, seqs => [ @{ $m->{seqs} }, $s->{seq} ] };
            }
            return ({ %{ $now->{record} }, members => \%members }, $now->{revision});
        };
        _body($bus, $rec, sub ($body, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            _deliver($bus, {
                project => $project, thread => $thread, lead => $lead, role => $a{role}, body => $body,
                members => [ map { [ $_, $rec->{members}{$_}{session} ] } @names ], got => $got, change => $change,
            }, $cb);
        });
    });
}

sub _replies ($bus, $rec, $until, $label, $cb) {
    my $members = $rec->{members};
    my %owner;
    for my $name (keys %$members) { $owner{$_} = $name for @{ $members->{$name}{seqs} } }
    my ($first) = sort { $a <=> $b } keys %owner;
    my $want = keys %$members;
    my (%newest, %counted, $last, $phase, $scan);
    my $live = 1;
    my $take = sub ($r) {
        $last = $r->{seq};
        return unless ($r->{kind} // '') eq 'reply' && defined $r->{re};
        my $name = $owner{ $r->{re} } // return;
        return unless ($r->{from} // '') eq $members->{$name}{session};
        $newest{$name} = $r;
        $counted{ $r->{seq} } = 1;
    };
    $phase = sub ($from, $follow) {
        $scan = $bus->scan(
            filter => "teai.s.$rec->{lead}.>", from => $from, label => $label,
            (defined $follow ? (follow => $follow) : ()),
            record => sub ($r) {
                return 1 unless $live;
                $take->($r);
                defined $follow && keys(%newest) == $want;
            },
            done => sub ($n, $e = undef) {
                return unless $live;
                undef $scan;
                if (!defined $e && !defined $follow && defined $until && keys(%newest) < $want) {
                    return $phase->(defined $last ? $last + 1 : $first, $until);
                }
                ($live, $phase) = (0);
                defined $e ? $cb->(undef, $e) : $cb->({ newest => \%newest, counted => \%counted });
            },
        );
    };
    $phase->($first, undef);
    return sub {
        return unless $live;
        ($live, $phase) = (0);
        my $s = $scan;
        undef $scan;
        $s->cancel if $s;
    };
}

sub _handle ($live, $stop) {
    return bless {
        cancel => sub {
            return unless $$live;
            my $s = $$stop;
            ($$live, $$stop) = (0);
            $s->() if $s;
        },
    }, 'App::teai::Round::Handle';
}

sub status ($bus, $project, $thread, $cb) {
    my ($live, $stop) = (1);
    my $end = sub (@r) {
        return unless $live;
        my $s = $stop;
        ($live, $stop) = (0);
        $s->() if $s;
        $cb->(@r);
    };
    _round($bus, $project, $thread, sub ($got, $err = undef) {
        return $end->(undef, $err) if defined $err;
        return unless $live;
        my $rec = $got->{record};
        my @names = sort keys %{ $rec->{members} };
        my @tasks = (
            sub ($done) { $stop = _replies($bus, $rec, undef, 'round status', $done) },
            sub ($done) {
                App::teai::Presence::list($bus, sub ($peers, $e = undef) {
                    defined $e && !App::teai::Bus::no_bucket($e) ? $done->(undef, _broker($e)) : $done->($peers // {});
                });
            },
        );
        for my $name (@names) {
            my $session = $rec->{members}{$name}{session};
            push @tasks, sub ($done) {
                $bus->consumer_info($session, sub ($info, $e = undef) {
                    defined $e ? $done->(undef, _broker($e)) : $done->($info // 0);
                });
            };
        }
        _all(\@tasks, sub ($r, $e = undef) {
            return $end->(undef, $e) if defined $e;
            my ($replies, $peers, @info) = @$r;
            my @members;
            for my $name (@names) {
                my $m = $rec->{members}{$name};
                my $info = shift @info;
                my $reply = $replies->{newest}{$name};
                my $live = ref $peers->{ $m->{session} } eq 'HASH' ? $peers->{ $m->{session} }{live} // [] : [];
                my ($newest) = sort { $b <=> $a } @{ $m->{seqs} };
                my $floor = $info && ref $info->{ack_floor} eq 'HASH' ? $info->{ack_floor}{stream_seq} // 0 : 0;
                my $state = $reply ? 'replied'
                    : (grep { $_ eq 'exec' } @$live) ? 'running'
                    : !$info ? 'gone'
                    : $floor >= $newest ? 'taken'
                    : 'sent';
                push @members, {
                    name => $name, session => $m->{session}, briefs => [ @{ $m->{seqs} } ],
                    state => $state, reply => $reply ? $reply->{seq} : undef,
                };
            }
            $end->({ record => $rec, members => \@members, replies => [ map { $replies->{newest}{$_} // () } @names ] });
        });
    });
    return _handle(\$live, \$stop);
}

sub _ack ($bus, $session, $seqs, $cb) {
    my $gone = App::teai::Bus::removed_err($session);
    my $lease;
    $lease = $bus->collect(
        session => $session, deadline => App::teai::Bus::now(), drain => 1,
        keep => sub ($r) { $seqs->{ $r->{seq} } ? 1 : 0 },
        sub ($res) {
            if (!$res->{settle}) {
                undef $lease;
                return $cb->(undef,
                    $res->{busy} ? _err(4, "session $session is being read by another process")
                    : ($res->{error} // '') eq App::teai::Err::msg($gone) ? $gone
                    : _err(3, $res->{error} // 'cancelled'));
            }
            $res->{settle}->($res->{records}, sub ($e = undef) {
                undef $lease;
                defined $e ? $cb->(undef, _err(3, App::teai::Bus::_text($e))) : $cb->(1);
            });
        },
    );
    return sub {
        my $l = $lease;
        undef $lease;
        $l->cancel if $l;
    };
}

sub collect ($bus, $project, $thread, @args) {
    my $cb = pop @args;
    my %o = @args;
    my ($live, $stop) = (1);
    my $end = sub (@r) {
        return unless $live;
        my $s = $stop;
        ($live, $stop) = (0);
        $s->() if $s;
        $cb->(@r);
    };
    _round($bus, $project, $thread, sub ($got, $err = undef) {
        return $end->(undef, $err) if defined $err;
        my $rec = $got->{record};
        return $end->(undef, _led_by($rec)) if defined $o{ack} && $o{ack} ne $rec->{lead};
        my $read = sub {
            return unless $live;
            $stop = _replies($bus, $rec, $o{until}, 'round collect', sub ($r, $e = undef) {
                return $end->(undef, $e) if defined $e;
                return unless $live;
                my @names = sort keys %{ $rec->{members} };
                my $result = {
                    record => $rec,
                    replies => [ map { $r->{newest}{$_} // () } @names ],
                    missing => [ grep { !$r->{newest}{$_} } @names ],
                };
                return $end->($result) unless defined $o{ack} && %{ $r->{counted} };
                $stop = _ack($bus, $rec->{lead}, $r->{counted}, sub ($ok, $e2 = undef) {
                    defined $e2 ? $end->(undef, $e2) : $end->($result);
                });
            });
        };
        return $read->() unless defined $o{ack};
        $bus->removed($rec->{lead}, sub ($gone, $e = undef) {
            return $end->(undef, _broker($e)) if defined $e;
            return $end->(undef, App::teai::Bus::removed_err($rec->{lead})) if $gone;
            $read->();
        });
    });
    return _handle(\$live, \$stop);
}

package # hide
    App::teai::Round::Handle;
use v5.36;

sub cancel ($self) { $self->{cancel}->(); return }

package App::teai::Round;

1;
__END__

=head1 NAME

App::teai::Round - consilium rounds: briefs out, replies back

=head1 DESCRIPTION

One round's record in C<teai_rounds> under C<P.T> (C<{thread,
project, lead, created, brief: {bytes, sha1}, members: {NAME:
{session, seqs}}}>), written by compare-and-set (3 tries). Used by
L<App::teai/round start>,
L<App::teai/round collect> and L<App::teai::Dash::Rounds>. Every sub
calls back on the loop and never runs one. Errors are
L<App::teai::Err> objects: code 1 missing round, 2 refusal, 3 hub or
malformed record, 4 busy inbox.

=over 4

=item C<key($project, $thread)>

C<P.T>.

=item C<get($bus, $project, $thread, $cb)>

C<{record, revision}>, or undef without such a round.

=item C<list($bus, $project, $cb)>

The records of C<$project> (every project when undef), sorted by
C<created>, then thread.

=item C<status($bus, $project, $thread, $cb)>

C<{record, members, replies}>: per member C<{name, session, briefs,
state, reply}>, newest reply of its session to one of its brief seqs.
C<state> is C<replied>, C<running> (an C<exec> presence entry),
C<gone> (no inbox), C<taken> (ack floor past the newest brief), else
C<sent>. Code 1 C<no round T in project P> without one. Returns a
handle; see C<collect>.

=item C<collect($bus, $project, $thread, %o, $cb)>

C<{record, replies, missing}>: the newest reply per member name and
the names without one. Options: C<until> (a C<Bus::now> deadline to
follow new mail); C<ack> (the lead's session: counted replies,
superseded ones included, are acked in its inbox, the rest handed
back; a lead inbox read elsewhere fails with code 4). Returns a handle
whose C<cancel> stops it; the callback is then not called.

=item C<start($bus, %a, $cb)>

C<project>, C<thread>, C<lead> (sending session), C<body>, C<members>
(C<[[NAME, SESSION], ...]>), C<add> and C<role>. One C<msg> per member
on the thread, in name order. Without C<add> the round must not exist;
with C<add> it must, led by C<lead>, and the body is the round's brief
re-read from the stream. Calls back with C<{sent, failed, warnings}>:
per member C<{name, session, seq}> or C<{name, session, error}>. A
removed member fails the call (code 2); a member without an inbox
warns. Code 3 C<round T not recorded: REASON> (with C<result>) when
the record cannot be written after a brief was sent.

=item C<resend($bus, %a, $cb)>

C<project>, C<thread>, C<lead>, C<names> and C<role>: the round's brief
again to the named members. Code 2 C<no member N in round T> for an
unknown name.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

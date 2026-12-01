package App::teai::Address;
use v5.36;
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Lead ();
use App::teai::Presence ();
use App::teai::Wire ();

our $VERSION = '0.08';

my $OPERATOR = 'operator';
my $NOTICE = 'project mail waiting for %1$s - read it with teai inbox --project %1$s or teai_inbox {project: "%1$s"}';

sub _err ($code, $msg) { eval { App::teai::Err::fail($code, $msg) }; $@ }

sub parse ($text) {
    my $addr = App::teai::Wire::parse_address($text);
    return $addr if $addr;
    my ($id) = ($text // '') =~ /\Asession:(.+)\z/s;
    App::teai::Err::fail(2, defined $id ? "invalid id '$id'" : "invalid target '" . ($text // '') . "'");
}

sub resolve ($bus, $addr, $from, $cb) {
    return $cb->([ $addr->{id} ]) if $addr->{type} eq 'session';
    App::teai::Presence::list($bus, sub ($list, $err = undef) {
        return $cb->(undef, _err(3, 'the hub has no teai_peers bucket: run teai init'))
            if defined $err && App::teai::Bus::no_bucket($err);
        return $cb->(undef, $err) if defined $err;
        my @ids = sort grep {
            my $s = $list->{$_};
            my $role = $s->{role} // '';
            $_ ne $from && App::teai::Presence::interactive($s->{live})
                && ($s->{project} // '') eq $addr->{project} && $role ne $OPERATOR
                && ($addr->{type} ne 'role' || $role eq $addr->{role});
        } keys %$list;
        $cb->(\@ids);
    });
}

sub inbox_note ($bus, $id, $cb) {
    $bus->consumer_info($id, sub ($info, $err = undef) {
        return $cb->(undef) if $info || defined $err;
        $bus->removed($id, sub ($gone, @) {
            $cb->($gone ? "session $id was removed; nothing will read this message"
                : "session $id has no inbox yet; the message waits until it is created");
        });
    });
}

sub deliver ($bus, $addr, $payload, $from, $cb, $opts = undef) {
    return _to_project($bus, $addr, $payload, $from, $cb) if $addr->{type} eq 'project';
    my %o = ref $opts eq 'HASH' ? %$opts : ();
    my $off = 0;
    my $stop = sub { $off = 1 };
    resolve($bus, $addr, $from, sub ($ids, $err = undef) {
        return if $off;
        return $cb->(undef, $err) if defined $err;
        my $text = App::teai::Wire::address_text($addr);
        return $cb->(undef, _err(1, "no live session for $text")) unless @$ids;
        $o{on_ids}->([@$ids]) if ref $o{on_ids} eq 'CODE';
        my %copy = %$payload;
        if ($addr->{type} eq 'session') { delete $copy{via} } else { $copy{via} = $text }
        my @todo = @$ids;
        my @copies;
        my $next = sub {
            my $again = __SUB__;
            return if $off;
            my $to = shift @todo // return $cb->(\@copies);
            my $subject = eval { App::teai::Wire::session_subject($to, $from) };
            if (!defined $subject) {
                push @copies, { to => $to, error => App::teai::Bus::_text($@) };
                $o{on_copy}->($copies[-1]) if ref $o{on_copy} eq 'CODE';
                return $again->();
            }
            $bus->publish($subject, \%copy, sub ($seq, $e = undef) {
                push @copies, defined $e ? { to => $to, error => App::teai::Bus::_text($e) } : { to => $to, seq => $seq };
                $o{on_copy}->($copies[-1]) if ref $o{on_copy} eq 'CODE';
                return if $off;
                $again->();
            });
        };
        $next->();
    });
    return $stop;
}

sub _to_project ($bus, $addr, $payload, $from, $cb) {
    store($bus, $addr, $payload, $from, sub ($seq, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        notify($bus, $addr, $payload, $from, $seq, sub ($r) { $cb->([$r]) });
    });
}

sub store ($bus, $addr, $payload, $from, $cb) {
    my $subject = eval { App::teai::Wire::project_subject($addr->{project}, $from) } // return $cb->(undef, $@);
    my %mail = %$payload;
    delete $mail{via};
    $bus->publish($subject, \%mail, $cb);
}

sub notify ($bus, $addr, $payload, $from, $seq, $cb) {
    my $project = $addr->{project};
    my $text = App::teai::Wire::address_text($addr);
    my %r = (to => $text, seq => $seq, lead => undef, notice => undef, notice_error => undef);
    App::teai::Lead::lease($bus, $project, sub ($lease, $e = undef) {
        $r{notice_error} = App::teai::Bus::_text($e) if defined $e && !App::teai::Lead::no_leads($e);
        return $cb->(\%r) unless $lease;
        $bus->removed($lease->{session}, sub ($gone, @) {
            return $cb->(\%r) if $gone;
            my $lead = $r{lead} = $lease->{session};
            return $cb->(\%r) if $lead eq $from;
            my $notice = {
                kind => 'msg', body => sprintf($NOTICE, $project), via => $text,
                map { defined $payload->{$_} ? ($_ => $payload->{$_}) : () } qw(project agent role),
            };
            $bus->publish(App::teai::Wire::session_subject($lead, $from), $notice, sub ($n, $ne = undef) {
                if (defined $ne) { $r{notice_error} = App::teai::Bus::_text($ne) } else { $r{notice} = $n }
                $cb->(\%r);
            });
        });
    });
}

sub note ($r) {
    my $addr = App::teai::Wire::parse_address($r->{to});
    return undef unless $addr && $addr->{type} eq 'project';
    return "the lead of $addr->{project} was not told: $r->{notice_error}" if defined $r->{notice_error};
    return "project $addr->{project} has no lead; the message waits for one" unless defined $r->{lead};
    return undef;
}

sub answers ($to, $from) { ($from // '') eq $to || $to =~ /\Aproject:/ }

sub addressed ($bus, $m, $session, $cb) {
    my $addr = App::teai::Wire::parse_address($m->{to});
    return $cb->(($m->{to} // '') eq $session ? 1 : 0) unless $addr && $addr->{type} eq 'project';
    App::teai::Lead::check($bus, $addr->{project}, $session, sub ($epoch, $err = undef) {
        defined $err ? $cb->(undef, $err) : $cb->(1);
    });
}

sub reply ($bus, $seq, $payload, $from, $cb) {
    $bus->message($seq, sub ($orig, $err = undef) {
        return $cb->(undef, $err) if defined $err;
        addressed($bus, $orig, $from, sub ($ok, $e = undef) {
            return $cb->(undef, $e) if defined $e;
            return $cb->(undef, _err(2, "message #$seq is not addressed to this session")) unless $ok;
            return $cb->(undef, _err(2, "message #$seq is a reply")) unless $orig->{kind} eq 'ask' || $orig->{kind} eq 'msg';
            my $subject = eval { App::teai::Wire::session_subject($orig->{from}, $from) } // return $cb->(undef, $@);
            $bus->publish($subject, { %$payload, thread => $orig->{thread} }, $cb);
        });
    });
}

1;
__END__

=head1 NAME

App::teai::Address - deliver mail to what an address reaches

=head1 DESCRIPTION

Used by L<App::teai/send>, L<App::teai/ask>, L<App::teai/reply>,
L<App::teai::MCP::Tools> and L<App::teai::Dash::Mail>. Forms are in
L<App::teai/send>. Callbacks run on the loop, never nested. Errors are
L<App::teai::Err> objects; code 3 for the hub.

=over 4

=item C<parse($text)>

The address hash. Code 2 C<invalid id 'ID'> or C<invalid target
'TEXT'>.

=item C<resolve($bus, $addr, $from, $cb)>

The sorted session ids the address reaches. C<session:ID> gives
C<[ID]> at once. C<live:P> and C<role:P/R> read C<Presence::list>
once: sessions with project P (and role R) that are interactive, are
not C<$from> and have no C<operator> role.

=item C<inbox_note($bus, $id, $cb)>

C<session ID was removed; ...> with a removal mark, else C<session ID
has no inbox yet; ...>; undef when the inbox exists. Never fails.

=item C<deliver($bus, $addr, $payload, $from, $cb, $opts = undef)>

Publishes C<$payload> from C<$from> and returns a code ref that stops
it. C<session:>, C<live:> and C<role:> publish one copy per resolved
session in turn (C<via> set except for C<session:>); C<$cb> gets one
C<{to, seq}> or C<{to, error}> hash per session, and code 1 C<no live
session for ADDRESS> when none is reached. C<$opts> holds C<on_ids>
and C<on_copy>. C<project:P> stores the mail and notifies the lead;
C<$cb> gets the one C<notify> record below.

=item C<store($bus, $addr, $payload, $from, $cb)>

The seq of the project mail on C<teai.p.P.FROM>, without C<via>.

=item C<notify($bus, $addr, $payload, $from, $seq, $cb)>

One record, never an error: C<{to =E<gt> 'project:P', seq, lead,
notice, notice_error}>. C<lead> is the lease holder (undef without
one); C<notice> the seq of the C<msg> sent to it, unless it is
C<$from>. A failed lease read or notice lands in C<notice_error>.

=item C<note($r)>

What to show for a C<notify> record, or undef: C<the lead of P was not
told: ERROR>, or C<project P has no lead; the message waits for one>.

=item C<answers($to, $from)>

True when a reply from C<$from> answers a brief sent to C<$to>:
C<$from> is C<$to>, or C<$to> is C<project:>.

=item C<addressed($bus, $m, $session, $cb)>

1 when C<$session> may answer C<$msg>: session mail for its recipient,
project mail for the lease holder (C<Lead::check>).

=item C<reply($bus, $seq, $payload, $from, $cb)>

Publishes C<$payload> with SEQ's thread to its sender, when C<$from>
may answer it and it is an C<ask> or C<msg>. Code 2 C<message #SEQ is
not addressed to this session> or C<message #SEQ is a reply>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

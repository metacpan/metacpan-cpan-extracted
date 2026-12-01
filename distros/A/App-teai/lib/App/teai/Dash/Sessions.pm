package App::teai::Dash::Sessions;
use v5.36;
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Dash ();
use App::teai::Lead ();
use App::teai::Presence ();
use App::teai::Session ();
use App::teai::Wire ();

our $VERSION = '0.08';

BEGIN { *esc = \&App::teai::Dash::esc }

sub _err ($code, $msg) { eval { App::teai::Err::fail($code, $msg) }; $@ }

sub nav ($class) { ([ 'Sessions', '/' ]) }

sub routes ($class) {
    return (
        [ GET => qr{\A/\z}, \&_list ],
        [ POST => qr{\A/session/rm\z}, \&_rm ],
    );
}

sub _list ($c) {
    my $bus = $c->bus;
    my %got;
    my $left = 3;
    my $then = sub { _render($c, \%got) unless --$left };
    $bus->sessions($c->cb(sub ($list, $e = undef) {
        return $c->fail($e) if defined $e;
        $got{sessions} = $list;
        $then->();
    }));
    App::teai::Presence::list($bus, $c->cb(sub ($p, $e = undef) { @got{qw(peers peers_err)} = ($p, $e); $then->() }));
    App::teai::Lead::leases($bus, $c->cb(sub ($l, $e = undef) { @got{qw(leases leases_err)} = ($l, $e); $then->() }));
}

sub _cells (@values) { join '', map { '<td' . ($_->[0] ? qq{ class="$_->[0]"} : '') . '>' . $_->[1] . '</td>' } @values }

sub _render ($c, $got) {
    my @notes;
    my $peers = $got->{peers};
    if (defined(my $e = $got->{peers_err})) {
        push @notes, App::teai::Bus::no_bucket($e) ? 'the hub has no teai_peers bucket: run teai init'
            : 'cannot read presence (' . App::teai::Bus::_text($e) . ')';
    }
    my $leases = $got->{leases} // {};
    push @notes, 'cannot read the leads (' . App::teai::Bus::_text($got->{leases_err}) . ')' if defined $got->{leases_err};
    my %inbox = map { ($_->{session} => $_) } @{ $got->{sessions} };
    my %led;
    push @{ $led{ $leases->{$_}{session} } }, $_ for sort keys %$leases;
    my %ids = (%inbox, map { $peers->{$_}{live} && @{ $peers->{$_}{live} } ? ($_ => 1) : () } keys %{ $peers // {} });
    my $live = 0;
    my $rows = '';
    for my $id (sort keys %ids) {
        my $s = $inbox{$id};
        my $p = $peers ? $peers->{$id} // { live => [] } : { live => undef };
        my $kinds = $p->{live};
        $live++ if $kinds && @$kinds;
        my %a = map { ($_ => $p->{$_} // ($s // {})->{$_}) } qw(agent project role);
        my $action = $id eq $c->operator ? '(this dashboard)' : $s ? $c->form('/session/rm', { id => $id }, '', 'remove') : 'no inbox';
        $rows .= '<tr id="s-' . esc($id) . '">' . _cells(
            [ session => esc($id) ], [ agent => esc($a{agent}) ],
            [ live => !$kinds ? '?' : @$kinds ? esc(join ',', @$kinds) : 'no' ],
            [ hosts => esc(join ', ', @{ $p->{hosts} // [] }) ],
            [ role => esc($a{role} // '-') ], [ project => esc($a{project} // '-') ],
            [ pending => $s ? esc($s->{pending}) : '-' ], [ held => $s ? esc($s->{held}) : '-' ],
            [ last => $s ? esc($s->{last_delivery} // 'never') : '-' ],
            [ lead => esc(join ', ', @{ $led{$id} // [] }) ], [ '', $action ],
        ) . "</tr>\n";
    }
    my $lead_rows = join '', map {
        my $l = $leases->{$_};
        my $on = $peers && $peers->{ $l->{session} } && @{ $peers->{ $l->{session} }{live} // [] } ? 'yes' : 'no';
        '<tr id="lead-' . esc($_) . '">' . _cells([ '', esc($_) ], [ '', esc($l->{session}) ], [ '', esc($l->{epoch}) ],
            [ '', esc($l->{since} // '-') ], [ '', $on ]) . "</tr>\n";
    } sort keys %$leases;
    my $html = '<p class="counts">' . esc(scalar(keys %ids) . ' sessions, ' . $live . ' live, '
        . scalar(keys %$leases) . ' leads') . "</p>\n"
        . join('', map { '<p class="note">' . esc($_) . "</p>\n" } @notes)
        . qq{<div class="scroll"><table><thead><tr><th>session</th><th>agent</th><th>live</th><th>hosts</th><th>role</th>}
        . qq{<th>project</th><th>pending</th><th>held</th><th>last delivery</th><th>lead of</th><th></th></tr></thead>\n}
        . "<tbody>\n$rows</tbody></table></div>\n<h2>Leads</h2>\n"
        . ($lead_rows ? qq{<div class="scroll"><table><thead><tr><th>project</th><th>lead</th><th>epoch</th><th>since</th>}
            . qq{<th>live</th></tr></thead>\n<tbody>\n$lead_rows</tbody></table></div>\n} : "<p>no project has a lead</p>\n");
    $c->page(200, 'Sessions', $html, watch => 'presence');
}

sub _force_form ($c, $id, $label = "remove $id although it is in use") {
    return $c->form('/session/rm', { id => $id, force => 1 },
        '<label><input type="checkbox" name="sure" value="1">' . esc($label) . '</label>', 'remove with force');
}

sub _rm ($c) {
    my $id = $c->param('id') // '';
    return $c->fail(_err(2, "invalid id '$id'")) unless App::teai::Wire::valid_id($id);
    return $c->fail(_err(2, "$id is the operator session of this dashboard")) if $id eq $c->operator;
    my $force = ($c->param('force') // '') eq '1';
    if ($force && ($c->param('sure') // '') ne '1') {
        return $c->page(400, 'Remove a session', '<p>' . esc("Confirm that $id is to be removed although it may be in use.")
            . "</p>\n" . _force_form($c, $id));
    }
    my $bus = $c->bus;
    my $go = sub ($peers) {
        App::teai::Session::remove($bus, $id, by => $c->operator, force => $force, peers => $peers, $c->cb(sub ($r, $e = undef) {
            return $c->fail_result($e) if defined $e;
            return $c->fail(_err(1, "no session $id")) if $r->{missing};
            if ($r->{busy}) {
                return $c->page(400, 'Remove a session', '<p class="error">' . esc("session $id is in use (@{ $r->{busy} })")
                    . "</p>\n" . _force_form($c, $id));
            }
            my $html = '<p>' . esc("removed $id") . "</p>\n";
            $html .= '<p class="note">' . esc("left the runtime files of $id: $r->{left}") . "</p>\n" if defined $r->{left};
            $html .= '<p class="note">' . esc("left the leases of $id: $r->{leases}") . "</p>\n" if defined $r->{leases};
            $c->result(200, 'Remove a session', $html . qq{<p><a href="/">sessions</a></p>});
        }));
    };
    return $go->(undef) if $force;
    App::teai::Session::peers($bus, [$id], $c->cb(sub ($peers, $e = undef) {
        return $go->($peers) unless defined $e;
        my $why = ref $e && $e->{reason} ? _err(3, $e->{reason}) : $e;
        $c->fail($why, _force_form($c, $id, "remove $id without the live check"));
    }));
}

1;
__END__

=head1 NAME

App::teai::Dash::Sessions - sessions page

=head1 DESCRIPTION

A page module of L<App::teai::Dash>, acting as the operator session.

=over 4

=item C<nav($class)>, C<routes($class)>

Header link (C<Sessions>) and the route list.

=item C<GET />

Every session with an inbox, and every live one without: agent, live
kinds and hosts, role, project, pending and held counts, last
delivery, projects it leads, and a remove form; then each project's
lead. Reloads on presence changes. An unreadable presence or lease
list shows as a note.

=item C<POST /session/rm>

C<Session::remove> of field C<id>, the mark naming the operator.
Success or 5xx redirects to C</result/ID>; 4xx shows directly. In use
needs C<force=1> with C<sure=1>; without a presence read the same form
removes without the live check. The operator itself cannot be removed;
a missing id gives C<400> C<no session ID>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

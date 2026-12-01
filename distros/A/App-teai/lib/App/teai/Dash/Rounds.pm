package App::teai::Dash::Rounds;
use v5.36;
use App::teai::Err;
use App::teai::Bus ();
use App::teai::Dash ();
use App::teai::Dash::Threads ();
use App::teai::Presence ();
use App::teai::Round ();
use App::teai::Wire ();

our $VERSION = '0.08';

BEGIN { *esc = \&App::teai::Dash::esc }

sub nav ($class) { ([ 'Rounds', '/rounds' ], [ 'New round', '/round/new' ]) }

sub routes ($class) {
    return (
        [ GET => qr{\A/rounds\z}, \&_list ],
        [ GET => qr{\A/round/new\z}, \&_new ],
        [ POST => qr{\A/round/new\z}, \&_start ],
        [ GET => qr{\A/round/([^/]+)/([^/]+)\z}, \&_round ],
        [ POST => qr{\A/round/([^/]+)/([^/]+)/collect\z}, \&_collect ],
        [ POST => qr{\A/round/([^/]+)/([^/]+)/resend\z}, \&_resend ],
    );
}

sub _cells (@html) { join '', map { "<td>$_</td>" } @html }
sub _href ($project, $thread) { esc("/round/$project/$thread") }
sub _link ($project, $thread) { '<p><a href="' . _href($project, $thread) . '">' . esc("round $thread") . "</a></p>\n" }

sub _list ($c) {
    my $project = $c->param('project');
    $project = undef if defined $project && !length $project;
    App::teai::Round::list($c->bus, $project, $c->cb(sub ($list, $e = undef) {
        return $c->fail($e) if defined $e;
        my $rows = join '', map {
            my ($p, $t, $lead) = @$_{qw(project thread lead)};
            '<tr id="round-' . esc("$p.$t") . '">' . _cells(
                esc($p), '<a href="' . _href($p, $t) . '">' . esc($t) . '</a>',
                esc($lead) . ($lead eq $c->operator ? ' (this dashboard)' : ''),
                esc(join ', ', sort keys %{ $_->{members} }), esc($_->{created}),
            ) . "</tr>\n";
        } reverse @$list;
        my %projects = map { ($_->{project} => 1) } @$list;
        my @links = defined $project ? ([ 'every project', '/rounds' ])
            : map { [ "project $_", "/rounds?project=$_" ] } sort keys %projects;
        my $html = '<p class="counts">' . esc(scalar(@$list) . (@$list == 1 ? ' round' : ' rounds')) . '</p>'
            . '<p>' . join(' ', map { '<a href="' . esc($_->[1]) . '">' . esc($_->[0]) . '</a>' } @links, [ 'new round', '/round/new' ]) . "</p>\n"
            . ($rows ? qq{<div class="scroll"><table><thead><tr><th>project</th><th>thread</th><th>lead</th><th>members</th>}
                . qq{<th>created</th></tr></thead>\n<tbody>\n$rows</tbody></table></div>\n} : '');
        $c->page(200, defined $project ? "Rounds of $project" : 'Rounds', $html);
    }));
}

sub _new ($c) {
    App::teai::Presence::list($c->bus, $c->cb(sub ($peers, $e = undef) {
        my $note = !defined $e ? undef : App::teai::Bus::no_bucket($e) ? 'the hub has no teai_peers bucket: run teai init'
            : 'cannot read presence (' . App::teai::Bus::_text($e) . ')';
        my %agent;
        for my $id (keys %{ $peers // {} }) {
            my $p = $peers->{$id};
            next if $id eq $c->operator || !$p->{live} || !@{ $p->{live} };
            $agent{$id} = $p->{agent};
        }
        my (%count, %n);
        $count{$_}++ for values %agent;
        my $boxes = join '', map {
            my ($id, $p) = ($_, $peers->{$_});
            my $agent = $agent{$id};
            my $name = $count{$agent} > 1 ? $agent . ++$n{$agent} : $agent;
            '<label><input type="checkbox" name="pick" value="' . esc("$name=$id") . '">'
                . esc("$name = $id (" . join(', ', 'project ' . ($p->{project} // '-'), 'role ' . ($p->{role} // '-'),
                    'live ' . join(',', @{ $p->{live} })) . ')') . "</label>\n";
        } sort { $agent{$a} cmp $agent{$b} || $a cmp $b } keys %agent;
        my $inner = '<p>' . esc('The round is started in project ' . $c->project . ' by ' . $c->operator
                . ', its lead; the replies come to its inbox.') . "</p>\n"
            . '<label>Thread <input type="text" name="thread"></label>'
            . '<label>Brief <textarea name="brief"></textarea></label>'
            . '<fieldset><legend>Live sessions</legend>'
            . (defined $note ? '<p class="note">' . esc($note) . '</p>' : $boxes || '<p>no live session</p>') . '</fieldset>'
            . '<label>Members, one NAME=SESSION a line <textarea name="members"></textarea></label>';
        $c->page(200, 'New round', $c->form('/round/new', {}, $inner, 'start the round'));
    }));
}

sub _sent ($c, $title, $project, $thread, $res, $e) {
    my $r = $res // (ref $e && eval { $e->isa('App::teai::Err') } ? $e->{result} : undef);
    return $c->fail($e) if defined $e && !$r;
    my $html = '';
    $html .= '<ul>' . join('', map { '<li>' . esc("$_->{name} $_->{session} $_->{seq}") . '</li>' } @{ $r->{sent} }) . "</ul>\n"
        if @{ $r->{sent} };
    $html .= join '', map { '<p class="note">' . esc($_) . "</p>\n" } @{ $r->{warnings} };
    $html .= join '', map { '<p class="error">' . esc("brief not sent to $_->{name}: $_->{error}") . "</p>\n" } @{ $r->{failed} };
    $html .= _link($project, $thread);
    return $c->fail_result($e, $html) if defined $e;
    return $c->result(200, $title, $html) if @{ $r->{sent} };
    $c->result(502, 'Not sent', $html);
}

sub _members ($c) {
    my @members;
    for my $item (map { s/\A\s+|\s+\z//gr } $c->params('pick'), split /\r\n?|\n/, $c->param('members') // '') {
        next unless length $item;
        my ($name, $session) = $item =~ /\A([^=]*)=(.*)\z/s;
        App::teai::Err::fail(2, "invalid member '$item': give NAME=SESSION")
            unless App::teai::Wire::valid_id($name) && App::teai::Wire::valid_id($session);
        push @members, [ $name, $session ];
    }
    return \@members;
}

sub _start ($c) {
    my $members = eval { _members($c) } or return $c->fail($@);
    my ($project, $thread) = ($c->project, $c->param('thread') // '');
    App::teai::Round::start($c->bus,
        project => $project, thread => $thread, lead => $c->operator, members => $members, role => 'operator',
        body => ($c->param('brief') // '') =~ s/\r\n?/\n/gr,
        $c->cb(sub ($res, $e = undef) { _sent($c, 'Round started', $project, $thread, $res, $e) }));
}

sub _resend ($c, $project, $thread) {
    App::teai::Round::resend($c->bus,
        project => $project, thread => $thread, lead => $c->operator, names => [ $c->params('name') ], role => 'operator',
        $c->cb(sub ($res, $e = undef) { _sent($c, 'Brief sent again', $project, $thread, $res, $e) }));
}

sub _replies ($got, $thread) {
    my $members = $got->{record}{members};
    my %of = map { my $n = $_; map { ($_ => $n) } @{ $members->{$n}{seqs} } } keys %$members;
    return @{ $got->{replies} }
        ? join '', map { App::teai::Dash::Threads::article($_, label => $of{ $_->{re} }, page => "/thread/$thread") } @{ $got->{replies} }
        : "<p>no reply yet</p>\n";
}

sub _round ($c, $project, $thread) {
    $c->hold(sub ($done) { App::teai::Round::status($c->bus, $project, $thread, $done) }, sub ($st, $e = undef) {
        defined $e ? $c->fail($e) : _render($c, $st);
    });
}

sub _render ($c, $st) {
    my $rec = $st->{record};
    my ($p, $t, $lead) = @$rec{qw(project thread lead)};
    my $mine = $lead eq $c->operator;
    my $base = "/round/$p/$t";
    my %inline = map { ($_->{seq} => 1) } @{ $st->{replies} };
    my $rows = join '', map {
        my $m = $_;
        my $reply = $m->{reply};
        '<tr id="member-' . esc($m->{name}) . '">' . _cells(
            esc($m->{name}), esc($m->{session}), esc($m->{state}),
            join(', ', map { '<a href="' . esc("/thread/$t#m$_") . '">' . esc($_) . '</a>' } @{ $m->{briefs} }),
            defined $reply ? '<a href="' . esc(($inline{$reply} ? '' : "/thread/$t") . "#m$reply") . '">' . esc($reply) . '</a>' : '-',
            $mine ? $c->form("$base/resend", { name => $m->{name} }, '', 're-send the brief') : '',
        ) . "</tr>\n";
    } @{ $st->{members} };
    my $html = '<p class="head">' . esc("project $p, lead $lead, created $rec->{created}, brief $rec->{brief}{bytes} bytes")
        . ' <a href="' . esc("/thread/$t") . '">' . esc("thread $t") . "</a></p>\n"
        . ($mine ? $c->form("$base/collect", {}, '<p>Mark the replies below read in the inbox of this dashboard.</p>', 'collect')
            : '<p class="note">' . esc("led by $lead: shown only") . "</p>\n")
        . qq{<div class="scroll"><table><thead><tr><th>member</th><th>session</th><th>state</th><th>briefs</th><th>reply</th>}
        . qq{<th></th></tr></thead>\n<tbody>\n$rows</tbody></table></div>\n<h2>Replies</h2>\n} . _replies($st, $t);
    $c->page(200, "Round $t", $html, watch => "thread:$t");
}

sub _collect ($c, $project, $thread) {
    $c->hold(sub ($done) { App::teai::Round::collect($c->bus, $project, $thread, ack => $c->operator, $done) }, sub ($r, $e = undef) {
        return $c->fail_after($e) if defined $e;
        my $n = @{ $r->{replies} };
        my $html = '<p>' . esc("$n " . ($n == 1 ? 'reply' : 'replies') . ' collected and marked read') . "</p>\n";
        $html .= '<p class="note">' . esc('no reply yet from ' . join(', ', @{ $r->{missing} })) . "</p>\n" if @{ $r->{missing} };
        $c->result(200, "Round $thread", $html . _replies($r, $thread) . _link($project, $thread));
    });
}

1;
__END__

=head1 NAME

App::teai::Dash::Rounds - round pages

=head1 DESCRIPTION

A page module of L<App::teai::Dash> over L<App::teai::Round>, acting
as the operator session. A POST that succeeds, or fails 5xx, redirects
to C</result/ID>; a 4xx failure shows directly.

=over 4

=item C<nav($class)>, C<routes($class)>

Header links (C<Rounds>, C<New round>) and the route list.

=item C<GET /rounds>

Rounds of every project, newest first, or of C<?project=P>.

=item C<GET /round/P/T>

C<Round::status>: each member's session, state, briefs and reply, and
the replies below (bodies cut at 64 KiB). Led by the operator, the
page offers collect and per-member resend forms; else C<led by L:
shown only>. Reloads on mail on T.

=item C<POST /round/P/T/collect>

C<Round::collect> with C<ack> the operator session.

=item C<POST /round/P/T/resend>

C<Round::resend> to the members in field C<name>. A round led
elsewhere refuses both with C<400>.

=item C<GET /round/new>

The new-round form: thread, brief, live sessions as C<pick>
checkboxes, and a C<members> textarea of C<NAME=SESSION> lines.

=item C<POST /round/new>

C<Round::start> in the dashboard's project, led by the operator. No
brief stored: C<502> C<Not sent>. A bad C<members> line: C<400>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

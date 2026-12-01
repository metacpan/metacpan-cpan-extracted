package App::teai::Dash::Mail;
use v5.36;
use App::teai::Err;
use App::teai::Address ();
use App::teai::Bus ();
use App::teai::Dash ();
use App::teai::Wire ();

our $VERSION = '0.08';

BEGIN { *esc = \&App::teai::Dash::esc }

my $SEQ = qr/\A[1-9][0-9]{0,15}\z/;

sub _err ($code, $msg) { eval { App::teai::Err::fail($code, $msg) }; $@ }

sub nav ($class) { ([ 'Compose', '/compose' ], [ 'Inbox', '/inbox' ]) }

sub routes ($class) {
    return (
        [ GET => qr{\A/compose\z}, \&_compose_form ],
        [ POST => qr{\A/compose\z}, \&_compose ],
        [ GET => qr{\A/inbox\z}, \&_inbox ],
        [ POST => qr{\A/inbox/read\z}, \&_read ],
    );
}

sub _message ($m, $reply = 0) {
    my @head = ("#$m->{seq}", $m->{time} // (), $m->{from}, '->', $m->{to}, $m->{kind},
        (map { defined $m->{$_} ? "$_=$m->{$_}" : () } qw(re thread via)));
    return '<article id="m' . esc($m->{seq}) . '"><p class="head">' . esc("@head")
        . ($reply && ($m->{kind} eq 'ask' || $m->{kind} eq 'msg')
            ? ' <a href="/compose?re=' . esc($m->{seq}) . '">reply</a>' : '')
        . '</p><pre>' . esc($m->{body}) . "</pre></article>\n";
}

sub _compose_form ($c) {
    my $re = $c->param('re');
    if (defined $re && length $re) {
        return $c->fail(_err(2, "invalid seq '$re'")) unless $re =~ $SEQ;
        $c->bus->message($re + 0, $c->cb(sub ($m, $e = undef) {
            return $c->fail($e) if defined $e;
            $c->page(200, "Reply to #$re", _message($m)
                . $c->form('/compose', { re => $re + 0 }, '<label>Reply <textarea name="body"></textarea></label>', 'send the reply'));
        }));
        return;
    }
    my $inner = '<label>To <input type="text" name="to" value="' . esc($c->param('to')) . '"'
        . ' placeholder="session:ID, live:P, role:P/R or project:P"></label>'
        . '<label>Kind <select name="kind"><option value="msg">msg</option>'
        . '<option value="ask">ask: its reply comes to the inbox</option></select></label>'
        . '<label>Thread <input type="text" name="thread" value="' . esc($c->param('thread')) . '"></label>'
        . '<label>Body <textarea name="body"></textarea></label>';
    $c->page(200, 'Compose', $c->form('/compose', {}, $inner, 'send'));
}

sub _sent ($c, $html) { $c->result(200, 'Sent', $html . qq{<p><a href="/inbox">inbox</a> <a href="/compose">compose</a></p>}) }

sub _compose ($c) { $c->own_inbox(sub { _send($c) }) }

sub _send ($c) {
    my $bus = $c->bus;
    my $body = ($c->param('body') // '') =~ s/\r\n?/\n/gr;
    my %base = (body => $body, project => $c->project, agent => 'shell', role => 'operator');
    my $re = $c->param('re');
    if (defined $re && length $re) {
        return $c->fail(_err(2, "invalid seq '$re'")) unless $re =~ $SEQ;
        my $payload = { %base, kind => 'reply', re => $re + 0 };
        eval { App::teai::Wire::encode_payload($payload); 1 } or return $c->fail($@);
        App::teai::Address::reply($bus, $re + 0, $payload, $c->operator, $c->cb(sub ($seq, $e = undef) {
            return $c->fail_after($e) if defined $e;
            _sent($c, '<p>' . esc("#$seq: the reply to #$re") . "</p>\n");
        }));
        return;
    }
    my $addr = eval { App::teai::Address::parse($c->param('to') // '') } or return $c->fail($@);
    my $kind = $c->param('kind') // 'msg';
    return $c->fail(_err(2, "invalid kind '$kind'")) unless $kind eq 'msg' || $kind eq 'ask';
    my $thread = $c->param('thread');
    $thread = undef if defined $thread && !length $thread;
    return $c->fail(_err(2, "invalid thread '$thread'")) if defined $thread && !App::teai::Wire::valid_id($thread);
    my $fan = $addr->{type} eq 'live' || $addr->{type} eq 'role';
    my $payload = { %base, kind => $kind, thread => $thread,
        $fan ? (via => App::teai::Wire::address_text($addr)) : () };
    eval { App::teai::Wire::encode_payload($payload); 1 } or return $c->fail($@);
    my $send = sub ($warn = undef) {
        App::teai::Address::deliver($bus, $addr, $payload, $c->operator, $c->cb(sub ($copies, $e = undef) {
            return $c->fail_after($e) if defined $e;
            my @lines = map { defined $_->{seq} ? "#$_->{seq} to $_->{to}" : "not sent to $_->{to}: $_->{error}" } @$copies;
            my @notes = grep { defined } $warn, map { App::teai::Address::note($_) } @$copies;
            push @notes, 'the reply comes to the inbox of ' . $c->operator if $kind eq 'ask';
            my $html = '<ul>' . join('', map { '<li>' . esc($_) . '</li>' } @lines) . "</ul>\n"
                . join('', map { '<p class="note">' . esc($_) . "</p>\n" } @notes);
            return _sent($c, $html) if grep { defined $_->{seq} } @$copies;
            $c->result(502, 'Not sent', $html);
        }));
    };
    return $send->() unless $addr->{type} eq 'session';
    App::teai::Address::inbox_note($bus, $addr->{id}, $c->cb($send));
}

sub _inbox ($c) { $c->own_inbox(sub { _list($c) }) }

sub _list ($c) {
    my ($bus, $op) = ($c->bus, $c->operator);
    $bus->consumer_info($op, $c->cb(sub ($info, $e = undef) {
        return $c->fail($e) if defined $e;
        return $c->fail(_err(1, "no session $op")) unless $info;
        my $floor = ref $info->{ack_floor} eq 'HASH' ? $info->{ack_floor}{stream_seq} // 0 : 0;
        my $pending = ($info->{num_pending} // 0) + ($info->{num_ack_pending} // 0);
        my @mail;
        $c->hold(sub ($done) {
            $bus->scan(filter => "teai.s.$op.>", from => $floor + 1, label => 'dash inbox',
                record => sub ($r) { push @mail, $r; 0 }, done => $done);
        }, sub ($n, $err = undef) {
            return $c->fail($err) if defined $err;
            my $html = '<p class="pending">' . esc("pending $pending") . "</p>\n";
            $html .= @mail ? join('', map { _message($_, 1) } @mail)
                . $c->form('/inbox/read', { upto => $mail[-1]{seq} }, '', "mark these read") : "<p>no unread mail</p>\n";
            $c->page(200, 'Inbox', $html, watch => "to:$op");
        });
    }));
}

sub _read ($c) {
    my ($bus, $op) = ($c->bus, $c->operator);
    my $upto = $c->param('upto') // '';
    return $c->fail(_err(2, "invalid seq '$upto'")) unless $upto =~ $SEQ;
    my $lease;
    $lease = $bus->collect(
        session => $op, deadline => App::teai::Bus::now(), drain => 1,
        keep => sub ($r) { $r->{seq} <= $upto },
        $c->cb(sub ($res) {
            if (!$res->{settle}) {
                undef $lease;
                return $c->fail($res->{busy} ? _err(4, "session $op is being read by another process")
                    : _err(3, $res->{error} // 'cancelled'));
            }
            my $n = @{ $res->{records} };
            $res->{settle}->($res->{records}, $c->cb(sub ($e = undef) {
                undef $lease;
                return $c->fail_result(_err(3, App::teai::Bus::_text($e))) if defined $e;
                $c->result(200, 'Inbox', '<p>' . esc("marked $n read") . qq{</p>\n<p><a href="/inbox">inbox</a></p>});
            }));
        }),
    );
    $c->on_close(sub { my $l = $lease; undef $lease; $l->cancel if $l });
}

1;
__END__

=head1 NAME

App::teai::Dash::Mail - compose and inbox pages

=head1 DESCRIPTION

A page module of L<App::teai::Dash>, acting as the operator session.
A POST that succeeds, or fails 5xx, redirects to C</result/ID>; a 4xx
failure shows directly.

=over 4

=item C<nav($class)>, C<routes($class)>

Header links (C<Compose>, C<Inbox>) and the route list.

=item C<GET /compose>

The form; C<?to=> fills the address, C<?re=SEQ> shows SEQ with a reply
form.

=item C<POST /compose>

With C<re>, a reply through C<Address::reply>; else C<to>, C<kind>
(C<msg> or C<ask>), C<thread> and C<body> through C<Address::deliver>.
Lists each copy's seq, plus the C<Address::inbox_note> or
C<Address::note> warning. An ask is not waited for. No copy sent:
C<502> C<Not sent>. Bad input: C<400>.

=item C<GET /inbox>

The operator's mail past its ack floor (C<Bus::scan>) and its pending
count. Reloads on mail to the operator.

=item C<POST /inbox/read>

Takes the inbox (C<Bus::collect>), acks mail at or below C<upto>,
hands the rest back. Busy inbox: C<409>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

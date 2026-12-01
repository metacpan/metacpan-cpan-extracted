package App::teai::Dash::Threads;
use v5.36;
use Encode ();
use App::teai::Err;
use App::teai::Dash ();
use App::teai::Wire ();

our $VERSION = '0.08';

BEGIN { *esc = \&App::teai::Dash::esc }

my $DAY = 86400;
my $CUT = 65536;

sub _err ($code, $msg) { eval { App::teai::Err::fail($code, $msg) }; $@ }

sub nav ($class) { ([ 'Threads', '/threads' ]) }

sub routes ($class) {
    return (
        [ GET => qr{\A/threads\z}, \&_list ],
        [ GET => qr{\A/thread/([^/]+)\z}, \&_thread ],
    );
}

sub _plural ($n, $word) { "$n $word" . ($n == 1 ? '' : 's') }

sub _body ($m) {
    my $text = $m->{body} // '';
    my $octets = Encode::encode('UTF-8', $text);
    return '<pre>' . esc($text) . '</pre>' if length $octets <= $CUT;
    my $head = substr $octets, 0, $CUT;
    my $kept = Encode::decode('UTF-8', $head, Encode::FB_QUIET);
    my $where = defined $m->{thread} ? "; teai log --thread $m->{thread} shows it all" : '';
    return '<pre>' . esc($kept) . '</pre><p class="note">' . esc('cut at 64 KiB of ' . length($octets) . " bytes$where") . '</p>';
}

sub article ($m, %o) {
    my $page = $o{page} // '';
    my @head = (
        esc("#$m->{seq}"), (defined $o{label} ? esc("$o{label}:") : ()), (defined $m->{time} ? esc($m->{time}) : ()),
        esc($m->{from}), '-&gt;', esc($m->{to}), esc($m->{kind}),
        (defined $m->{re} ? '<a href="' . esc("$page#m$m->{re}") . '">' . esc("re=$m->{re}") . '</a>' : ()),
        (map { defined $m->{$_} ? esc("$_=$m->{$_}") : () } qw(thread via)),
    );
    my $html = '<article id="m' . esc($m->{seq}) . '"><p class="head">' . join(' ', @head) . '</p>' . _body($m);
    if (my $replies = $o{replies}) {
        $html .= @$replies
            ? '<p class="replies">replies: ' . join(', ', map { '<a href="#m' . esc($_) . '">' . esc("#$_") . '</a>' } @$replies) . '</p>'
            : $m->{kind} eq 'ask' ? '<p class="replies">no reply yet</p>' : '';
    }
    return "$html</article>\n";
}

sub _list ($c) {
    my (%t, %ask_of);
    my $record = sub ($r) {
        if ($r->{kind} eq 'reply' && defined $r->{re} && defined(my $of = delete $ask_of{ $r->{re} })) {
            $t{$of}{open}--;
        }
        my $thread = $r->{thread} // return 0;
        my $e = $t{$thread} //= { n => 0, open => 0 };
        $e->{n}++;
        @$e{qw(seq time)} = @$r{qw(seq time)};
        if ($r->{kind} eq 'ask') { $e->{open}++; $ask_of{ $r->{seq} } = $thread }
        return 0;
    };
    my $from = { time => App::teai::Wire::iso_time((time - $DAY) . '000000000') };
    $c->hold(sub ($done) {
        $c->bus->scan(filter => 'teai.>', label => 'dash threads', from => $from, record => $record, done => $done);
    }, sub ($n, $e = undef) {
        return $c->fail($e) if defined $e;
        my @names = sort { $t{$b}{seq} <=> $t{$a}{seq} } keys %t;
        my $rows = join '', map {
            '<tr id="thread-' . esc($_) . '"><td><a href="/thread/' . esc($_) . '">' . esc($_) . '</a></td><td>'
                . esc(_plural($t{$_}{n}, 'message') . ", $t{$_}{open} open") . '</td><td>' . esc($t{$_}{time}) . "</td></tr>\n";
        } @names;
        my $html = '<p class="counts">' . esc(_plural(scalar @names, 'thread') . ' with mail in the last 24 hours') . "</p>\n"
            . ($rows ? qq{<div class="scroll"><table><thead><tr><th>thread</th><th>mail</th><th>last</th></tr></thead>\n}
                . "<tbody>\n$rows</tbody></table></div>\n" : '');
        $c->page(200, 'Threads', $html, watch => 'any');
    });
}

sub _thread ($c, $thread) {
    return $c->fail(_err(2, "invalid thread '$thread'")) unless App::teai::Wire::valid_id($thread);
    $c->hold(sub ($done) { $c->bus->thread_log($thread, $done) }, sub ($mail, $e = undef) {
        return $c->fail($e) if defined $e;
        my %replies;
        push @{ $replies{ $_->{re} } }, $_->{seq} for grep { $_->{kind} eq 'reply' && defined $_->{re} } @$mail;
        my $html = @$mail ? join('', map { article($_, replies => $replies{ $_->{seq} } // []) } @$mail)
            : "<p>no mail on this thread</p>\n";
        $c->page(200, "Thread $thread", $html, watch => "thread:$thread");
    });
}

1;
__END__

=head1 NAME

App::teai::Dash::Threads - thread pages

=head1 DESCRIPTION

A page module of L<App::teai::Dash>. L<App::teai::Dash::Rounds> also
uses C<article>. Scans are cancelled when the connection closes first.

=over 4

=item C<nav($class)>, C<routes($class)>

Header link (C<Threads>) and the route list.

=item C<GET /threads>

Threads with mail in the last 24 hours, latest first: message count,
open asks and latest time. Reloads on any mail.

=item C<GET /thread/T>

The transcript (C<Bus::thread_log>): every message in seq order under
C<id="mSEQ">, replies linked both ways, C<no reply yet> on an
unanswered ask. Reloads on mail on T. A bad thread id is C<400>.

=item C<article($m, %o)>

One message as HTML under C<id="mSEQ">: C<re> links C<page#mRE>, the
body cut at 64 KiB with its size noted, C<label> after the seq, and
C<replies> listed. Every value escaped. C<%o> is C<replies>, C<page>
and C<label>.

=back

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

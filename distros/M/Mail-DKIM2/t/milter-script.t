#!/usr/bin/perl
#
# bin/dkim2-milter -- the standalone Sendmail::PMilter daemon that is the
# LIVE outbound signer on mail.dkim2.com.
#
# t/milter.t covers the Mail::Milter::Authentication handlers; nothing covered
# this script, which is how the 2026-08-26 §11 unsigned-instance check shipped
# with its signing opt-out wired into Signer.pm and Reflector.pm but not into
# this script's pre-sign verify. Every list post whose upstream chain was
# signed then left mail.dkim2.com with an unsigned Message-Instance m=2 and no
# DKIM2-Signature i=2 (2026-09-10, the first day Fastmail signed).
#
# So this drives the real script, over a real milter socket, as the MTA would.
# Speaks just enough of the milter protocol (v6, one packet per reply, see
# Sendmail::PMilter::Context) to hand it one message and collect the headers
# it inserts at end-of-message.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use File::Temp qw(tempdir);
use Path::Tiny;
use IO::Socket::UNIX;
use Socket qw(SOCK_STREAM);
use Email::MIME;
use Mail::DKIM2::Signer;
use Mail::DKIM2::Verifier;
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::MessageStore;
use DKIM2TestKeys;

plan skip_all => 'Sendmail::PMilter 1.28 or later not installed (1.27 never answered MAIL FROM:<>)'
    unless eval { require Sendmail::PMilter; Sendmail::PMilter->VERSION(1.28); 1 };

my $SCRIPT   = "$FindBin::Bin/../bin/dkim2-milter";
my $LIB      = "$FindBin::Bin/../lib";
my $DNS_JSON = path("$FindBin::Bin/data/dns.json");
my $KEYS     = path("$FindBin::Bin/data/keys");
plan skip_all => 't/data keys and dns.json not available'
    unless $DNS_JSON->exists && $KEYS->child('sel1._domainkey.test2.dkim2.com.pem')->exists;

my $EOL = "\015\012";

# --- Spawn the milter: outbound mode, signing for test2.dkim2.com from a keydir ---

my $dir = tempdir(CLEANUP => 1);
my $log  = "$dir/milter.log";
path("$dir/keys/test2.dkim2.com")->mkpath;
$KEYS->child('sel1._domainkey.test2.dkim2.com.pem')->copy("$dir/keys/test2.dkim2.com/sel1.key");
# test3.dkim2.com: a forwarder further down the chain (case 5b).
path("$dir/keys/test3.dkim2.com")->mkpath;
$KEYS->child('sel1._domainkey.test3.dkim2.com.pem')->copy("$dir/keys/test3.dkim2.com/sel1.key");
path("$dir/snap")->mkpath;

my @pids;
END { local $?; for my $p (@pids) { kill "TERM", $p; waitpid($p, 0) } }

# Start a milter on its own socket; extra => [...] adds command-line options,
# perl => [...] options for perl itself (e.g. -M to load a test fault).
sub spawn_milter {
    my (%o) = @_;
    my $n    = @pids;
    my $sock = $n ? "$dir/out$n.sock" : "$dir/out.sock";
    my $pid  = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) {
        open STDERR, '>>', $log or die $!;
        open STDOUT, '>>', $log or die $!;
        exec $^X, "-I$LIB", @{ $o{perl} || [] }, $SCRIPT,
            '--mode', ($o{mode} // 'outbound'),
            '--socket', "unix:$sock",
            '--keydir', "$dir/keys",
            '--dns-json', "$DNS_JSON",
            ($o{nosnap} ? () : ('--snapshot-dir', "$dir/snap")),
            @{ $o{extra} || [] }
            or die "exec: $!";
    }
    push @pids, $pid;
    for (1 .. 50) { last if -S $sock; select(undef, undef, undef, 0.2); }
    return ($pid, $sock);
}

my ($pid, $sock) = spawn_milter();
ok(-S $sock, 'milter is listening') or BAIL_OUT("milter never came up:\n" . path($log)->slurp);

sub milter_log { path($log)->slurp }

# --- Minimal MTA side of the milter protocol ---

sub pkt {
    my ($s, $cmd, $data) = @_;
    $data //= '';
    defined syswrite($s, pack('N', 1 + length $data) . $cmd . $data) or die "write: $!";
}

sub read_n {
    my ($s, $n) = @_;
    my $buf = '';
    local $SIG{ALRM} = sub { die "timeout waiting for milter reply\n" };
    alarm(20);
    while (length($buf) < $n) {
        my $got = sysread($s, my $chunk, $n - length $buf);
        die "milter closed the connection\n" if defined $got && $got == 0;
        die "read: $!" unless defined $got;
        $buf .= $chunk;
    }
    alarm(0);
    return $buf;
}

sub read_pkt {
    my ($s) = @_;
    my $len = unpack('N', read_n($s, 4));
    my $body = read_n($s, $len);
    return (substr($body, 0, 1), substr($body, 1));
}

# Read until a final verdict, collecting header modifications on the way.
sub read_verdict {
    my ($s, $mods) = @_;
    while (1) {
        my ($code, $data) = read_pkt($s);
        if ($code eq 'i') {                # SMFIR_INSHEADER: idx, name\0value\0
            my ($idx, $rest) = (unpack('N', $data), substr($data, 4));
            my ($name, $value) = split /\0/, $rest;
            push @$mods, { op => 'insert', idx => $idx, name => $name, value => $value };
        } elsif ($code eq 'h') {           # SMFIR_ADDHEADER
            my ($name, $value) = split /\0/, $data;
            push @$mods, { op => 'add', name => $name, value => $value };
        } elsif ($code eq 'm') {           # SMFIR_CHGHEADER
            my ($idx, $rest) = (unpack('N', $data), substr($data, 4));
            my ($name, $value) = split /\0/, $rest;
            push @$mods, { op => 'change', idx => $idx, name => $name, value => $value // '' };
        } elsif ($code eq 'b') {           # SMFIR_REPLBODY: one chunk of the new body
            push @$mods, { op => 'body', value => $data };
        } elsif ($code eq 'p') {           # progress
            next;
        } else {
            # SMFIR_REPLYCODE: the reply a reject carries.
            push @$mods, { op => 'reply', value => $data =~ s/\0\z//r } if $code eq 'y';
            return $code;
        }
    }
}

# Hand one message to the milter; returns the verdict and the list of header
# modifications it asked for.
sub run_milter {
    my (%a) = @_;
    my $peer = $a{sock} // $sock;
    my $s = IO::Socket::UNIX->new(Peer => $peer, Type => SOCK_STREAM)
        or die "connect $peer: $!";
    $s->autoflush(1);

    pkt($s, 'O', pack('NNN', 6, 0x1FF, 0));
    my ($code) = read_pkt($s);
    die "bad OPTNEG reply $code" unless $code eq 'O';

    my @mods;
    # client => address: an SMFIC_CONNECT, as Postfix sends (127.0.0.1 for
    # non_smtpd_milters). auth => login: the {auth_authen} macro at MAIL.
    if (defined $a{client}) {
        my $af = $a{client} =~ /:/ ? '6' : '4';
        # Postfix's default milter_connect_macros include "_" ("name [addr]"):
        # without Socket6, Sendmail::PMilter hands on no IPv6 address.
        pkt($s, 'D', "C_\0" . ($a{underscore} // "client.example [$a{client}]") . "\0");
        pkt($s, 'C', "client.example\0$af" . pack('n', 25) . "$a{client}\0");
        die 'connect' unless read_verdict($s, \@mods) eq 'c';
    }
    pkt($s, 'D', "M{auth_authen}\0$a{auth}\0") if defined $a{auth};
    pkt($s, 'M', "<$a{from}>\0");   die 'envfrom' unless read_verdict($s, \@mods) eq 'c';
    for my $r (@{$a{rcpt}}) {
        pkt($s, 'R', "<$r>\0");     die 'envrcpt' unless read_verdict($s, \@mods) eq 'c';
    }

    my ($hdr, $body) = split /$EOL$EOL/, $a{message}, 2;
    for my $line (split /$EOL(?!\s)/, $hdr) {
        my ($name, $value) = $line =~ /^([^:\s]+):[ \t]?(.*)$/s;
        pkt($s, 'L', "$name\0$value\0");
        die 'header' unless read_verdict($s, \@mods) eq 'c';
    }
    pkt($s, 'N');                    die 'eoh' unless read_verdict($s, \@mods) eq 'c';
    pkt($s, 'B', $body);             die 'body' unless read_verdict($s, \@mods) eq 'c';
    pkt($s, 'E');
    my $verdict = read_verdict($s, \@mods);
    pkt($s, 'Q');
    close $s;
    return ($verdict, \@mods);
}

# Apply the milter's insertions the way the MTA does (each insert at index 0
# goes above everything inserted before it) to get the message as it would
# leave the MTA.
sub assemble {
    my ($message, $mods) = @_;
    my $out = $message;
    for my $m (@$mods) {
        next unless $m->{op} eq 'insert';
        my $v = $m->{value};
        $v =~ s/\r?\n/$EOL/g;
        $out = "$m->{name}: $v$EOL" . $out;
    }
    return $out;
}

# The message as Postfix leaves it: insert at idx, change/delete the idx-th
# field of that name (case-insensitive, 1-based), add at the end, and the
# replace-body chunks concatenated.
sub apply_mods {
    my ($message, $mods) = @_;
    my ($hdr, $body) = split /$EOL$EOL/, $message, 2;
    my @h = map { [ (/^([^:\s]+):/)[0], "$_$EOL" ] } split /$EOL(?!\s)/, $hdr;
    my $new_body;
    for my $m (@$mods) {
        my $v = $m->{value} // '';
        $v =~ s/\r?\n/$EOL/g;
        if ($m->{op} eq 'insert') {
            splice @h, $m->{idx}, 0, [$m->{name}, "$m->{name}: $v$EOL"];
        } elsif ($m->{op} eq 'add') {
            push @h, [$m->{name}, "$m->{name}: $v$EOL"];
        } elsif ($m->{op} eq 'change') {
            my ($n, $pos) = (0);
            for my $i (0 .. $#h) {
                next unless lc $h[$i][0] eq lc $m->{name};
                if (++$n == $m->{idx}) { $pos = $i; last }
            }
            next unless defined $pos;
            if ($v eq '') { splice @h, $pos, 1 }
            else          { $h[$pos] = [$h[$pos][0], "$h[$pos][0]: $v$EOL"] }
        } elsif ($m->{op} eq 'body') {
            $new_body .= $m->{value};
        }
    }
    return join('', map { $_->[1] } @h) . $EOL . ($new_body // $body);
}

sub verify {
    my ($raw, %o) = @_;
    my $v = Mail::DKIM2::Verifier->new(%o);
    $v->set_pubkey_callback(DKIM2TestKeys::pubkey_callback());
    $v->PRINT($raw); $v->CLOSE;
    return $v;
}

sub inserted { my ($mods, $name) = @_; grep { $_->{op} eq 'insert' && lc($_->{name}) eq lc($name) } @$mods }
sub reply_of { my ($mods) = @_; my ($r) = grep { $_->{op} eq 'reply' } @$mods; $r ? $r->{value} : '' }

# --- Fixtures ---

# An originator's message, as it arrives from test1.dkim2.com: Message-Instance
# m=1 and DKIM2-Signature i=1. Signed now, because the milter's verifier
# applies the real timestamp window.
my $PLAIN = join($EOL,
    'MIME-Version: 1.0',
    'Message-Id: <post@test1.dkim2.com>',
    'Date: Thu, 10 Sep 2026 15:47:11 +1000',
    'From: Author <author@test1.dkim2.com>',
    'To: list@test2.dkim2.com',
    'Subject: a post',
    'Content-Type: text/plain',
    '',
    "Here's a test user!",
    '');

# The same post from an author at the list's own domain: a message the
# outbound milter signs as i=1 must have a From in its domain (-12 section
# 11), and an unsigned post keeps its From in the m=1 stamped on arrival.
my $LOCAL = $PLAIN =~ s/<author\@test1\.dkim2\.com>/<author\@test2.dkim2.com>/r;

sub originator_signed {
    my $plain = shift // $PLAIN;
    my $mi  = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($plain));
    my $msg = "Message-Instance: " . $mi->as_string . $EOL . $plain;
    my $signer = Mail::DKIM2::Signer->new(
        Domain => 'test1.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
        MailFrom => 'author@test1.dkim2.com', RcptTo => ['list@test2.dkim2.com'],
        Timestamp => time());
    $signer->PRINT($msg); $signer->CLOSE;
    return $signer->as_string . $EOL . $msg;
}

# What a list manager (Mailman, Sympa) does before handing the message to the
# outbound MTA: put its own address in From (a changed body needs a changed
# From, -12 section 11.2), tag the subject, add List-* fields, append a footer,
# and record the change as Message-Instance m=2 with a Recipe back to m=1. The m=2 is
# UNSIGNED at this point -- signing it is the milter's job.
sub list_modified {
    my ($signed) = @_;
    my $mod = $signed;
    $mod =~ s/^From: [^\r\n]*/From: Author via list <list\@test2.dkim2.com>/m;
    $mod =~ s/^Subject: /Subject: [list] /m;
    $mod =~ s/^(Content-Type: text\/plain$EOL)/List-Id: <list.test2.dkim2.com>$EOL$1/m;
    $mod .= "--$EOL" . "list footer$EOL";
    my $mi = Mail::DKIM2::MessageInstance->calculate(
        Email::MIME->new($mod), Email::MIME->new($signed));
    return "Message-Instance: " . $mi->as_string . $EOL . $mod;
}

# --- 1. Baseline: no upstream chain at all -> originate m=1 / i=1 ---
{
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $LOCAL);
    is($verdict, 'c', 'plain: milter continues');
    my @sig = inserted($mods, 'DKIM2-Signature');
    is(scalar @sig, 1, 'plain: one DKIM2-Signature inserted');
    like($sig[0]{value}, qr/\bi=1;/, 'plain: signature is i=1');
    is(scalar(inserted($mods, 'Message-Instance')), 1, 'plain: Message-Instance m=1 added');
    # draft-gondwana-dkim2-debug-header-01: every tag ends in ";", and the
    # instance action is mi-m=<N>.
    # Unfold, then drop the whitespace a consumer is told to ignore next to
    # ";" and ",".
    my @info = map { $_->{value} =~ s/\n[ \t]/ /gr =~ s/([;,])[ \t]+/$1 /gr =~ s/,[ \t]+/,/gr } inserted($mods, 'X-DKIM2-Info');
    is(scalar @info, 2, 'plain: one X-DKIM2-Info per action (mi-m=1, sign)');
    like($_, qr/^draft=\S+; repo=\S+; date=\d{4}-\d\d-\d\d; sw=dkim2-milter; action=/, 'plain: provenance tags lead') for @info;
    like($_, qr/;\z/, 'plain: the last tag is followed by ";"') for @info;
    like("@info", qr/action=mi-m=1; hc=\d+; hn=\S+;/, 'plain: action=mi-m=1 with hc= and hn=');
    like("@info", qr/action=sign d=test2\.dkim2\.com a=rsa-sha256;/, 'plain: action=sign names d= and a=');
    my $v = verify(assemble($LOCAL, $mods));
    is($v->result, 'pass', 'plain: signed output verifies') or diag($v->result_detail);
}

# --- 1a. No upstream chain, From in another domain: not ours to originate ---
# (-12 section 11): the message goes on unsigned, with no instance of ours.
{
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $PLAIN);
    is($verdict, 'c', 'foreign From: milter continues');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'foreign From: not signed');
    is(scalar(inserted($mods, 'Message-Instance')), 0, 'foreign From: no Message-Instance');
    like(milter_log(), qr/From header field is not Authentic for d=test2\.dkim2\.com/,
        'foreign From: the refusal is logged');
    like(milter_log(), qr/From domain test1\.dkim2\.com is not d=test2\.dkim2\.com or below it/,
        'foreign From: the log names the From domain and d= (final review I3)');
}

# --- 2. THE BUG: signed upstream + list's unsigned m=2 -> must sign i=2 ---
#
# The unsigned m=2 is the instance the milter is about to sign; §11's "is not
# signed" PERMERROR is for a RECEIVER of such a message, not for the signer
# holding it. The milter's pre-sign verify has to opt out (allow_unsigned_mi).
{
    my $signed = originator_signed();
    is(verify($signed)->result, 'pass', 'fixture: originator chain verifies');

    my $list = list_modified($signed);
    like($list, qr/^Message-Instance: m=2;/m, 'fixture: list added unsigned m=2');
    is(verify($list)->result, 'permerror',
        'fixture: on the wire, an unsigned m=2 is the §11 PERMERROR');

    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $list);
    is($verdict, 'c', 'list: milter continues');
    my @sig = inserted($mods, 'DKIM2-Signature');
    is(scalar @sig, 1, 'list: DKIM2-Signature i=2 inserted over the list\'s m=2')
        or diag(milter_log());
    like($sig[0]{value}, qr/\bi=2;/, 'list: signature is i=2');
    like($sig[0]{value}, qr/\bm=2;/, 'list: signature covers m=2');
    like($sig[0]{value}, qr/\bd=test2\.dkim2\.com;/, 'list: signed by the list domain');
    is(scalar(inserted($mods, 'Message-Instance')), 0,
        'list: no new Message-Instance (the list\'s m=2 already matches)');
    unlike(milter_log(), qr/not signing.*m=2 is not signed/,
        'list: the milter did not refuse on its own unsigned m=2');

    my $v = verify(assemble($list, $mods));
    is($v->result, 'pass', 'list: full chain verifies at a receiver') or diag($v->result_detail);
    like($v->result_detail, qr/i=1\.\.2/, 'list: both signatures verified');
}

# --- 2b. The list changed From (-12 section 11) ---
# To its own domain: signed, and it verifies. To one it cannot sign for: the
# Signer refuses, and with the sender's i=1 on it the copy is rejected.
{
    my $signed = originator_signed();
    for my $case (['list@test2.dkim2.com', 1], ['x@elsewhere.example', 0]) {
        my ($from, $ok) = @$case;
        (my $mod = $signed) =~ s/^From: [^\r\n]*/From: $from/m;
        my $mi = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($mod), Email::MIME->new($signed));
        my $list = "Message-Instance: " . $mi->as_string . $EOL . $mod;
        my ($verdict, $mods) = run_milter(
            from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $list);
        if ($ok) {
            is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'From to the list domain: signed');
            is(verify(assemble($list, $mods))->result, 'pass', 'From to the list domain: verifies');
        } else {
            is($verdict, 'y', 'From elsewhere: rejected');
            like(reply_of($mods), qr/^550 5\.7\.1 not signing: From header field is not Authentic for d=test2\.dkim2\.com/,
                'From elsewhere: 550 5.7.1 with the Signer\'s reason');
        }
    }
}

# --- 2a. The exploded flag (-12 section 12.5) ---
#
# The list manager marks each distribution copy X-DKIM2-Exploded: yes; the
# milter signs it with f=exploded and removes the hint. A copy with two
# recipients gets the flag without asking.
{
    my $list = list_modified(originator_signed());
    my $f = sub { my ($sig) = inserted($_[0], 'DKIM2-Signature');
                  $sig && $sig->{value} =~ /\bf=([^;]*)/ ? $1 =~ s/\s+//gr : '' };
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => "X-DKIM2-Exploded: yes$EOL$list");
    is($f->($mods), 'exploded', 'exploded hint: f=exploded');
    my @gone = grep { $_->{op} eq 'change' && $_->{name} eq 'X-DKIM2-Exploded' } @$mods;
    is(scalar @gone, 1, 'exploded hint: the hint is deleted');
    is($gone[0]{value} // 'x', '', 'exploded hint: ... with an empty value');
    my $out = apply_mods("X-DKIM2-Exploded: yes$EOL$list", $mods);
    unlike($out, qr/^X-DKIM2-Exploded/mi, 'exploded hint: it does not leave');
    is(verify($out)->result, 'pass', 'exploded hint: the copy verifies');

    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['a@example.org', 'b@example.org'],
        message => $list);
    is($f->($mods), 'exploded', 'two recipients: f=exploded');
    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['a@example.org'],
        message => $list);
    is($f->($mods), 'exploded', 'one recipient, no hint, but a List-Id: f=exploded');
    is(verify(apply_mods($list, $mods))->result, 'pass', 'List-Id: the copy verifies');

    # No List-Id, no hint, one recipient: a plain forward is not exploded.
    my $signed = originator_signed();
    unlike($signed, qr/^List-Id/mi, 'the forwarded message has no List-Id');
    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['a@example.org'],
        message => $signed);
    my ($sig) = inserted($mods, 'DKIM2-Signature');
    like($sig && $sig->{value}, qr/\bi=2\b/, 'no List-Id: signed as i=2');
    is($f->($mods), '', 'one recipient, no hint, no List-Id: no f=');

    # A first signature never carries the flag, List-Id or not.
    (my $own = $LOCAL) =~ s/^(Subject: )/List-Id: <list.test2.dkim2.com>$EOL$1/m;
    like($own, qr/^List-Id/m, 'the originated message has a List-Id');
    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['a@example.org'],
        message => $own);
    ($sig) = inserted($mods, 'DKIM2-Signature');
    like($sig && $sig->{value}, qr/\bi=1\b/, 'List-Id at i=1: signed');
    is($f->($mods), '', 'List-Id at i=1: no f=');
}

# --- 3. The opt-out must not loosen the chain gate: broken upstream -> refuse ---
{
    my $signed = originator_signed();
    # Corrupt i=1's signature bytes: still parses, no longer verifies.
    $signed =~ s/^(DKIM2-Signature:.*?s=sel1:rsa-sha256:)([A-Za-z0-9+\/]{8})/$1 . ($2 =~ tr{A-Za-z0-9}{B-ZAb-za1-90}r)/mse
        or die "could not corrupt fixture";
    my $list = list_modified($signed);

    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $list);
    # -12 section 13: a message with DKIM2 header fields that is not Validly
    # Signed is not sent on: 550 5.7.1, the reason in the reply.
    is($verdict, 'y', 'broken: rejected');
    like(reply_of($mods), qr/^550 5\.7\.1 not signing: upstream DKIM2 chain result=fail/, 'broken: 550 5.7.1 with the reason');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0,
        'broken: refuses to extend a chain whose i=1 does not verify');
    like(milter_log(), qr/not signing <post\@test1\.dkim2\.com>: upstream DKIM2 chain result=fail/,
        'broken: refusal is logged with the upstream result');
}

# --- 4. An unreadable key directory must not hang the milter ---
# A reader who gets the permissions wrong on one domain's directory gets a
# message signed with the parent domain's key (or none), never a milter that
# spins forever while Postfix times out and ships the copy unsigned.
SKIP: {
    skip 'running as root, every directory is readable', 3 if $> == 0;
    path("$dir/keys/unreadable.test2.dkim2.com")->mkpath;
    chmod 0000, "$dir/keys/unreadable.test2.dkim2.com";
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@unreadable.test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $LOCAL);
    is($verdict, 'c', 'unreadable: milter answers');
    my @sig = inserted($mods, 'DKIM2-Signature');
    is(scalar @sig, 1, 'unreadable: signed with the parent domain key');
    like($sig[0]{value}, qr/\bd=test2\.dkim2\.com;/, 'unreadable: d= is the readable parent');
    chmod 0700, "$dir/keys/unreadable.test2.dkim2.com";
}

# --- 5. A list's unsigned m=2 with a null body Recipe ---
#
# Built like the case in 2, but the list rewrote the body and said so ("b":
# null). That null is this hop's own, so it is signed (0.29, -09 contract
# E2): the message PERMERRORs downstream, but the header changes are signed.
# The header history below the null is still checked.
sub null_list_post {
    my (%o) = @_;
    my $signed = originator_signed();
    my $mod = $signed;
    $mod =~ s/^Subject: /Subject: [list] /m;
    $mod =~ s/^To: .*$/To: tampered\@example.net/m if $o{forge};
    $mod .= "--$EOL" . "rewritten$EOL";
    my $mi = Mail::DKIM2::MessageInstance->calculate(
        Email::MIME->new($mod), Email::MIME->new($signed));
    $mi->set_null_body_recipe;
    if ($o{forge}) {
        # hide the To change from the header Recipe
        my $rh = $mi->{bits}{rh};
        delete $rh->{$_} for grep { lc($_) eq 'to' } keys %$rh;
    }
    return "Message-Instance: " . $mi->as_string . $EOL . $mod;
}

sub info_values {
    my ($mods) = @_;
    return map { $_->{value} } inserted($mods, 'X-DKIM2-Info');
}

{
    my $post = null_list_post();
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $post);
    is($verdict, 'c', 'own null body: milter continues');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'own null body: signed') or diag(milter_log());
    like(join("\n", info_values($mods)), qr/action=null-body-recipe/,
        'own null body: X-DKIM2-Info records null-body-recipe');
    is(verify(assemble($post, $mods), AcceptLocalPass => ['test2.dkim2.com'])->result_detail,
       'localpass (Message-Instance m=2 has a null recipe)',
       'own null body: a receiver that accepts the list gets localpass');
    is(verify(assemble($post, $mods))->result_detail,
       'permerror (PERMERROR: Message-Instance m=2 has a null recipe)',
       'own null body: any other receiver gets permerror');

    # The list also changed To, and its header Recipe hides that: refused
    # by the header-history walk.
    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => null_list_post(forge => 1));
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'forged header history not signed');
}

# --- 5b. The same null m=2, but the list domain signed it (i=2, m=2) ---
# A forwarder (test3) relays the list post unchanged. The null is upstream's
# and makes the chain localpass, so without --accept-localpass the milter refuses:
# 550, since the message carries a DKIM2-Signature.
{
    my $post = null_list_post();
    my $s = Mail::DKIM2::Signer->new(
        Domain => 'test2.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test2.dkim2.com', 'sel1'),
        MailFrom => 'list-bounces@test2.dkim2.com', RcptTo => ['subscriber@test3.dkim2.com'],
        Timestamp => time());
    $s->PRINT($post); $s->CLOSE;
    my $signed_post = $s->as_string . $EOL . $post;

    my ($verdict, $mods) = run_milter(
        from => 'fwd@test3.dkim2.com', rcpt => ['user@example.org'],
        message => $signed_post);
    is($verdict, 'y', 'signed null top: rejected');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'signed null top: not signed');
    like(reply_of($mods), qr/^550 5\.7\.1 not signing: .*has a null recipe/,
        'signed null top: the reply says why');

    my (undef, $sock_lp) = spawn_milter(extra => ['--accept-localpass', 'example.org,test2.dkim2.com']);
    ok(-S $sock_lp, '--accept-localpass: the milter starts') or BAIL_OUT("milter never came up");
    ($verdict, $mods) = run_milter(sock => $sock_lp,
        from => 'fwd@test3.dkim2.com', rcpt => ['user@example.org'],
        message => $signed_post);
    is($verdict, 'c', '--accept-localpass: signed null top continues');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, '--accept-localpass: signed')
        or diag(milter_log());
    is(verify(assemble($signed_post, $mods), AcceptLocalPass => ['test2.dkim2.com'])->result_detail,
       'localpass (Message-Instance m=2 has a null recipe)',
       '--accept-localpass: a receiver that accepts the list gets localpass');

    my (undef, $sock_other) = spawn_milter(extra => ['--accept-localpass', 'test1.dkim2.com']);
    ($verdict, $mods) = run_milter(sock => $sock_other,
        from => 'fwd@test3.dkim2.com', rcpt => ['user@example.org'],
        message => $signed_post);
    is($verdict, 'y', '--accept-localpass for another domain: rejected');
    like(reply_of($mods), qr/has a null recipe\), set by test2\.dkim2\.com/,
        '... the reply names the domain that set the null');
}

{
    my ($pid2, $sock2) = spawn_milter(extra => ['--allow-null-body-recipe']);
    ok(-S $sock2, 'deprecated --allow-null-body-recipe: the milter still starts')
        or BAIL_OUT("milter never came up");
    my ($verdict, $mods) = run_milter(sock => $sock2,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => null_list_post());
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'deprecated option: signed as without it');
    like(milter_log(), qr/--allow-null-body-recipe is deprecated and does nothing/,
        'deprecated option: warned about at startup');
}

# --- 5. nd= bridge: sign when the top nd= names our d=, refuse otherwise ---
{
    my $nd_signed = sub {
        my ($nd) = @_;
        my $mi  = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($PLAIN));
        my $msg = "Message-Instance: " . $mi->as_string . $EOL . $PLAIN;
        my $signer = Mail::DKIM2::Signer->new(
            Domain => 'test1.dkim2.com', Selector => 'sel1',
            Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
            NextDomain => $nd, Timestamp => time());
        $signer->PRINT($msg); $signer->CLOSE;
        return $signer->as_string . $EOL . $msg;
    };
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $nd_signed->('test2.dkim2.com'));
    my @sig = inserted($mods, 'DKIM2-Signature');
    is(scalar @sig, 1, 'nd=us: signed') or diag(milter_log());
    like($sig[0]{value}, qr/\bi=2;/, 'nd=us: signature is i=2') if @sig;

    ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $nd_signed->('test3.dkim2.com'));
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'nd=other: not signed');
    like(milter_log(), qr/not signing .*top signature nd=test3\.dkim2\.com names another domain/,
        'nd=other: refusal is logged');
}

# --- 6. Malformed Content-Type: parsed quietly, same decision ---
{
    for my $ct ('text/plain; charset=Windows-1252;', 'text/plain; Windows-1252') {
        (my $m = $LOCAL) =~ s/^Content-Type: text\/plain(?=\r)/Content-Type: $ct/m;
        my $before = length milter_log();
        my ($verdict, $mods) = run_milter(
            from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
            message => $m);
        is(scalar(inserted($mods, 'DKIM2-Signature')), 1, "Content-Type '$ct': signed");
        my $new = substr(milter_log(), $before);
        unlike($new, qr/Extra semicolon|Illegal parameter/, "Content-Type '$ct': no Email::MIME warning in log");
    }
}

# --- 7. An out-of-range i= upstream: refused, and the milter survives ---
# i=99999999999999999999 used to kill the Verifier ("Range iterator outside
# integer range") inside cb_eom, and with it the callback. Every i= and m= is
# bounded by MAX_CHAIN_LENGTH now, so it is an ordinary PERMERROR refusal.
{
    my $msg = "DKIM2-Signature: i=99999999999999999999; m=1; d=evil.example$EOL"
            . originator_signed();
    my ($verdict, $mods) = eval { run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => $msg) };
    is($@, '', 'huge i=: the milter answers');
    is($verdict, 'y', 'huge i=: rejected');
    is(scalar(inserted($mods || [], 'DKIM2-Signature')), 0, 'huge i=: not signed');
    like(milter_log(), qr/not signing <post\@test1\.dkim2\.com>: .*exceeds the maximum chain number of 99/,
        'huge i=: refusal is logged with the reason');
}

# --- 8. An exception in the gate or the verifier fails closed ---
# A die inside the verify/sign path must not kill the callback: the milter
# logs a refusal and does not sign. Faults are injected with a -M module.
{
    path("$dir/inject")->mkpath;
    path("$dir/inject/DKIM2TestDieGate.pm")->spew(
        "package DKIM2TestDieGate; require Mail::DKIM2::Gate;\n"
      . "no warnings 'redefine';\n"
      . "*Mail::DKIM2::Gate::check = sub { die \"injected gate fault\\n\" };\n1;\n");
    path("$dir/inject/DKIM2TestDieVerifier.pm")->spew(
        "package DKIM2TestDieVerifier; require Mail::DKIM2::Verifier;\n"
      . "no warnings 'redefine';\n"
      . "*Mail::DKIM2::Verifier::CLOSE = sub { die \"injected verifier fault\\n\" };\n1;\n");

    my (undef, $sock_g) = spawn_milter(perl => ["-I$dir/inject", '-MDKIM2TestDieGate']);
    my ($verdict, $mods) = eval { run_milter(sock => $sock_g,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
        message => list_modified(originator_signed())) };
    is($@, '', 'gate fault: the milter answers');
    is($verdict, 'y', 'gate fault: rejected');
    like(reply_of($mods || []), qr/^550 5\.7\.1 not signing: internal error/, 'gate fault: 550 5.7.1');
    is(scalar(inserted($mods || [], 'DKIM2-Signature')), 0, 'gate fault: not signed');
    like(milter_log(), qr/not signing <post\@test1\.dkim2\.com>: .*injected gate fault/,
        'gate fault: refusal is logged');

    my (undef, $sock_v) = spawn_milter(perl => ["-I$dir/inject", '-MDKIM2TestDieVerifier'],
                                      extra => ['--mode', 'inbound']);
    ($verdict, $mods) = eval { run_milter(sock => $sock_v,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
        message => originator_signed()) };
    is($@, '', 'verifier fault: the milter answers');
    is($verdict, 'c', 'verifier fault: milter continues');
    my ($ar) = inserted($mods || [], 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=temperror/, 'verifier fault: A-R says temperror, not pass');
    like(milter_log(), qr/verify .*injected verifier fault/, 'verifier fault: logged');

    # The verifier starts at the end of the headers, so its key lookups
    # overlap the body's arrival: it has the header fields before the
    # milter reaches end of message.
    path("$dir/inject/DKIM2TestMarkHeaders.pm")->spew(
        "package DKIM2TestMarkHeaders; require Mail::DKIM2::Verifier;\n"
      . "no warnings 'redefine';\n"
      . "my \$orig = \\&Mail::DKIM2::Verifier::finish_header;\n"
      . "*Mail::DKIM2::Verifier::finish_header = sub { warn \"TEST verifier has the headers\\n\"; goto &\$orig };\n1;\n");
    my (undef, $sock_m) = spawn_milter(perl => ["-I$dir/inject", '-MDKIM2TestMarkHeaders'],
                                      extra => ['--mode', 'inbound']);
    my $before = length milter_log();
    ($verdict, $mods) = eval { run_milter(sock => $sock_m,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
        message => originator_signed()) };
    my $run = substr(milter_log(), $before);
    like($run, qr/TEST verifier has the headers\n(?s:.*)dkim2-milter: processing /,
        'streaming: the verifier has the headers before end of message');
    ($ar) = inserted($mods || [], 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=pass/, 'streaming: and the message passes');

    # A fault at the end of the headers is the same temperror at the end.
    path("$dir/inject/DKIM2TestDieHeaders.pm")->spew(
        "package DKIM2TestDieHeaders; require Mail::DKIM2::Verifier;\n"
      . "no warnings 'redefine';\n"
      . "*Mail::DKIM2::Verifier::finish_header = sub { die \"injected header fault\\n\" };\n1;\n");
    my (undef, $sock_h) = spawn_milter(perl => ["-I$dir/inject", '-MDKIM2TestDieHeaders'],
                                      extra => ['--mode', 'inbound']);
    ($verdict, $mods) = eval { run_milter(sock => $sock_h,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
        message => originator_signed()) };
    is($@, '', 'header fault: the milter answers');
    ($ar) = inserted($mods || [], 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=temperror/, 'header fault: A-R says temperror');
    like(milter_log(), qr/verify .*injected header fault/, 'header fault: logged');
}

# --- 9. An out-of-range Message-Instance m= at the inbound MI step ---
# Inbound, the milter computes a Message-Instance against its stored
# snapshot, and used to strip the instances above the snapshot's top as the
# range snap_max_v+1 .. max_v: m=99999999999999999999 died ("Range iterator
# outside integer range") and m=4294967297 built a four-billion-element list.
# Now the m= is bounded first: no Message-Instance is added, the message
# passes with its Authentication-Results, and the milter keeps answering.
# A fault inside the MI computation fails closed the same way (inbound: no
# MI; outbound: not signed).
{
    my (undef, $sock_in) = spawn_milter(extra => ['--mode', 'inbound']);
    ok(-S $sock_in, 'inbound milter is listening') or BAIL_OUT("milter never came up");
    my $n = 0;
    my $base = sub {
        my ($id) = @_;
        (my $m = $PLAIN) =~ s/^Message-Id: <post\@/Message-Id: <$id\@/m;
        return $m;
    };
    for my $big ('99999999999999999999', '4294967297', '33') {
        my $id = 'bigm' . $n++;
        my ($verdict, $mods) = run_milter(sock => $sock_in,
            from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
            message => $base->($id));
        my ($mi1) = inserted($mods, 'Message-Instance');
        ok($mi1, "m=$big: first pass adds m=1 and stores a snapshot") or next;
        my $first = assemble($base->($id), $mods);
        # Only the headers the snapshot was taken over: drop the second info line.
        (my $v1 = $mi1->{value}) =~ s/\r?\n/$EOL/g;
        my ($ar)   = inserted($mods, 'Authentication-Results');
        my @info   = inserted($mods, 'X-DKIM2-Info');
        (my $i0 = $info[0]{value}) =~ s/\r?\n/$EOL/g;
        my $msg2 = "Message-Instance: m=$big; h=sha256:AAAA:AAAA$EOL"
                 . "Message-Instance: $v1$EOL"
                 . "X-DKIM2-Info: $i0$EOL"
                 . "Authentication-Results: $ar->{value}$EOL"
                 . $base->($id);
        $msg2 =~ s/Here's a test user!/a changed body/;
        my $before = length milter_log();
        my $t0 = time;
        ($verdict, $mods) = eval { run_milter(sock => $sock_in,
            from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
            message => $msg2) };
        is($@, '', "m=$big: the milter answers");
        is($verdict, 'c', "m=$big: milter continues");
        ok(time - $t0 < 15, "m=$big: promptly");
        is(scalar(inserted($mods || [], 'Message-Instance')), 0, "m=$big: no Message-Instance added");
        my $new = substr(milter_log(), $before);
        unlike($new, qr/stripping broken MI/, "m=$big: m= never used as a range");
        unlike($new, qr/Range iterator|Out of memory/, "m=$big: no exception");
        is(scalar(inserted($mods || [], 'Authentication-Results')), 1,
            "m=$big: the message passes with its Authentication-Results");
    }

    path("$dir/inject/DKIM2TestDieMI.pm")->spew(
        "package DKIM2TestDieMI; require Mail::DKIM2::MessageInstance;\n"
      . "no warnings 'redefine';\n"
      . "*Mail::DKIM2::MessageInstance::calculate = sub { die \"injected MI fault\\n\" };\n1;\n");
    for my $mode ('inbound', 'outbound') {
        my (undef, $sock_m) = spawn_milter(perl => ["-I$dir/inject", '-MDKIM2TestDieMI'],
                                          extra => ['--mode', $mode]);
        my ($verdict, $mods) = eval { run_milter(sock => $sock_m,
            from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'],
            message => $PLAIN) };
        is($@, '', "MI fault ($mode): the milter answers");
        is($verdict, 'c', "MI fault ($mode): milter continues");
        is(scalar(inserted($mods || [], 'Message-Instance')), 0, "MI fault ($mode): no Message-Instance");
        is(scalar(inserted($mods || [], 'DKIM2-Signature')), 0, "MI fault ($mode): not signed");
        like(milter_log(), $mode eq 'inbound'
                ? qr/dkim2-milter: no Message-Instance for <post\@test1\.dkim2\.com>: internal error: injected MI fault/
                : qr/dkim2-milter: not signing <post\@test1\.dkim2\.com>: internal error computing the Message-Instance: injected MI fault/,
            "MI fault ($mode): logged as a refusal");
    }
}

like(`$^X -I$LIB $SCRIPT --max-recipe-literals -1 2>&1`,
    qr/--max-recipe-literals must not be negative/, 'negative cap refused');
# The epilogue options went in 0.31: the milter does not know them.
for my $c ([qw(--use-epilogue)], [qw(--epilogue-threshold 5)]) {
    my $err = `$^X -I$LIB $SCRIPT @$c 2>&1`;
    isnt($? >> 8, 0, "@$c: the milter does not start");
    like($err, qr/Unknown option/, "@$c: an unknown option");
}

# --- Outbound with no key for the sender: add nothing at all ---
# A list host's single outbound listener carries every list; a list whose
# domain has no key must leave exactly as it came, not with an unsigned
# Message-Instance a receiver reports as permerror.
# A plain post is the case that bit: the milter stamped m=1 before it looked
# for a key.
{
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@nokey.example', rcpt => ['subscriber@example.org'],
        message => $PLAIN);
    is($verdict, 'c', 'no key: milter continues');
    is_deeply($mods, [], 'no key: no header added, changed or removed')
        or diag(explain($mods));
    like(milter_log(), qr/no signing key for .* from=list-bounces\@nokey\.example/, 'no key: logged');
}

# --- Inbound --wrap-single-part (stock Mailman) ---
my ($in_pid, $in_sock) = spawn_milter(mode => 'inbound', extra => ['--wrap-single-part']);
ok(-S $in_sock, 'wrapping inbound milter is listening');

sub verify_unsigned_top {
    my ($raw) = @_;
    my $v = Mail::DKIM2::Verifier->new;
    $v->set_pubkey_callback(DKIM2TestKeys::pubkey_callback());
    $v->allow_unsigned_mi(1);
    $v->PRINT($raw); $v->CLOSE;
    return $v;
}
sub mi_numbers { my ($raw) = @_; sort { $a <=> $b } $raw =~ /^Message-Instance:.*?\bm=(\d+)/msig }

# What stock Mailman does to a multipart/mixed: its own address in From
# (munge_from), the footer as an extra text/plain part before the close
# delimiter, plus list headers.
sub stock_decorate {
    my ($raw) = @_;
    my ($b) = $raw =~ /boundary="([^"]+)"/ or die 'no boundary';
    $raw =~ s/^Subject: /Subject: [list] /m;
    $raw =~ s/^From: [^\r\n]*/List-Id: <list.test2.dkim2.com>${EOL}From: Author via list <list\@test2.dkim2.com>/m;
    my $footer = "--$b$EOL"
        . "Content-Type: text/plain; charset=\"us-ascii\"$EOL" . "MIME-Version: 1.0$EOL"
        . "Content-Transfer-Encoding: 7bit$EOL" . "Content-Disposition: inline$EOL$EOL"
        . "list footer$EOL" . "--$b--$EOL";
    $raw =~ s/--\Q$b\E--$EOL\z/$footer/ or die 'no close delimiter';
    return $raw;
}

# 1. Signed single-part post: m=2 records the wrap and undoes to the signed m=1.
{
    my $signed = originator_signed();
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $signed);
    is($verdict, 'c', 'wrap: milter continues');
    my $wire = apply_mods($signed, $mods);
    like($wire, qr/^Content-Type: multipart\/mixed; boundary="=_dkim2_[0-9a-f]+"\r?$/m, 'wrap: outer is multipart/mixed');
    is_deeply([mi_numbers($wire)], [1, 2], 'wrap: m=1 (sender) and m=2 (the wrap)');
    like(join(' ', map { $_->{value} } inserted($mods, 'X-DKIM2-Info')), qr/action=wrap-single-part;/,
         'wrap: X-DKIM2-Info records it');
    my $v = verify_unsigned_top($wire);
    is($v->result, 'pass', 'wrap: m=2 undoes to the signed m=1') or diag($v->result_detail);

    # The snapshot the token names is the wrapped message itself.
    my @tok = $wire =~ /^X-DKIM2-Snapshot:[ \t]*([0-9a-f]+)\r?$/mg;
    is(scalar @tok, 1, 'wrap: one X-DKIM2-Snapshot token');
    my $snap = Mail::DKIM2::MessageStore->new(directory => "$dir/snap")->fetch("X-DKIM2-Snapshot:$tok[0]");
    ok($snap, 'wrap: snapshot stored under the token');
    like($snap, qr/^Message-Instance:.*?\bm=2\b/s, 'wrap: the token names the wrap (m=2) snapshot');
    my ($snap_body) = $snap =~ /\r\n\r\n(.*)\z/s;
    my ($wire_body) = $wire =~ /\r\n\r\n(.*)\z/s;
    is($snap_body, $wire_body, 'wrap: snapshot body is the wrapped body');

    # Stock decoration, then the outbound milter: m=3 and i=2 over the whole chain.
    my $decorated = stock_decorate($wire);
    my ($v2, $omods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $decorated);
    my $out = apply_mods($decorated, $omods);
    unlike($out, qr/^X-DKIM2-Snapshot:/mi, 'wrap: the token is stripped from the signed copy');
    is_deeply([mi_numbers($out)], [1, 2], 'wrap: the wrap and the list changes leave as one m=2 (-12 section 11.2)')
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
    my $rv = verify($out);
    is($rv->result, 'pass', 'wrap: full chain verifies at a receiver') or diag($rv->result_detail);
    like($rv->result_detail, qr/i=1\.\.2/, 'wrap: both signatures verified');

    # A list that leaves the author's From on a changed body is refused.
    (my $kept = $decorated) =~ s/^From: [^\r\n]*/From: Author <author\@test1.dkim2.com>/m;
    my ($v3, $kmods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $kept);
    is($v3, 'y', 'wrap, From kept: rejected');
    like(reply_of($kmods), qr/^550 5\.7\.1 not signing: Message-Instance m=2 From header field is unchanged/,
        'wrap, From kept: 550 says why');
}

# 2. Unsigned single-part post: m=1 stamped, m=2 wrap; the outbound milter
#    signs the unchanged message as i=1 over both.
{
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $LOCAL);
    my $wire = apply_mods($LOCAL, $mods);
    is_deeply([mi_numbers($wire)], [1, 2], 'unsigned wrap: m=1 and m=2');
    my ($v2, $omods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $wire);
    my $out = apply_mods($wire, $omods);
    is_deeply([mi_numbers($out)], [1], 'unsigned wrap: leaves with one Message-Instance, m=1 (-12 section 12.1)');
    my $rv = verify($out);
    is($rv->result, 'pass', 'unsigned wrap: signed copy verifies') or diag($rv->result_detail);
    my $back = Mail::DKIM2::MessageInstance->undo(Email::MIME->new($out));
    my ($lbody) = $LOCAL =~ /\r\n\r\n(.*)\z/s;
    is($back->body_raw, $lbody, 'unsigned wrap: m=1 undoes past the wrap to the body as posted');
}

# 3. Multipart is left alone: no body, no header change, only the arrival headers.
{
    my $mp = join($EOL, 'MIME-Version: 1.0', 'Message-Id: <mp@test1.dkim2.com>',
        'From: Author <author@test1.dkim2.com>', 'To: list@test2.dkim2.com', 'Subject: mp',
        'Content-Type: multipart/alternative; boundary="x"', '', '--x',
        'Content-Type: text/plain', '', 'plain', '--x', 'Content-Type: text/html', '', '<p>html</p>', '--x--', '');
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $mp);
    is_deeply([grep { $_->{op} ne 'insert' } @$mods], [], 'multipart: nothing changed, only inserts');
    is_deeply([mi_numbers(assemble($mp, $mods))], [1], 'multipart: only the arrival m=1');
    like(milter_log(), qr/not wrapping <mp\@test1\.dkim2\.com>: multipart$/m, 'multipart: logged as such');
}

# 4. Upstream top instance that does not match (no arrival snapshot): not wrapped.
#    Its own Message-Id: snapshots are keyed by the instance value, and test 1
#    already stored one for originator_signed()'s m=1 -- the tampered copy
#    would find it and look like a local change.
{
    (my $other = $PLAIN) =~ s/<post\@test1/<tampered\@test1/;
    my $broken = originator_signed($other);
    $broken =~ s/Here's a test user!/Here's a tampered user!/;
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $broken);
    is($verdict, 'c', 'broken upstream: milter continues');
    ok(!grep({ $_->{op} eq 'body' || $_->{op} eq 'change' || $_->{op} eq 'add' } @$mods),
       'broken upstream: not wrapped');
    like(milter_log(), qr/not wrapping .*(?:no arrival snapshot|arrival result fail)/, 'broken upstream: logged');
}

# 5. A body over one milter packet (65535 bytes) is replaced in several
#    chunks and reassembles exactly.
{
    my $big = $LOCAL;
    $big =~ s/Here's a test user!/join($EOL, map { "line $_ " . ('x' x 70) } 1 .. 2000)/e;
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $big);
    cmp_ok(scalar(grep { $_->{op} eq 'body' } @$mods), '>', 1, 'big body: several replace-body packets');
    my $wire = apply_mods($big, $mods);
    my ($orig_body) = $big =~ /\r\n\r\n(.*)\z/s;
    ok(index($wire, $orig_body) > 0, 'big body: original body carried whole');
    my ($v2, $omods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $wire);
    my $out = apply_mods($wire, $omods);
    is_deeply([mi_numbers($out)], [1], 'big body: one Message-Instance, m=1');
    is(verify($out)->result, 'pass', 'big body: signed copy verifies');
}

# 6. Startup checks.
like(`$^X -I$LIB $SCRIPT --mode outbound --keydir $dir/keys --snapshot-dir $dir/snap --wrap-single-part 2>&1`,
     qr/--wrap-single-part needs --mode inbound/, 'wrap refused in outbound mode');
like(`$^X -I$LIB $SCRIPT --mode inbound --wrap-single-part 2>&1`,
     qr/--wrap-single-part needs --snapshot-dir/, 'wrap refused without a snapshot directory');

# --- Replay of a sender's instance over a changed body (laundering) ---
# A subscriber undoes a list copy to the sender's signed m=1 form, edits the
# body and posts it again. Its m=1 value is the genuine post's, so a lookup by
# value would find the genuine post's snapshot (wrap test 1 above). Snapshots
# are taken only of content a top instance (or our own m=1) vouches for, and
# the outbound milter finds them only through the X-DKIM2-Snapshot token the
# inbound milter added to that very message -- so the edit is never booked as
# this host's own, and the copy goes out unsigned.
{
    my $tampered = originator_signed();
    $tampered =~ s/Here's a test user!/Here's a laundered user!/;

    # Inbound: the top instance does not match, so no snapshot, no diff
    # instance, no wrap.
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $tampered);
    my $wire = apply_mods($tampered, $mods);
    is_deeply([mi_numbers($wire)], [1], 'replay inbound: no instance of ours over a non-matching top');
    ok(!grep({ $_->{op} eq 'body' } @$mods), 'replay inbound: not wrapped');
    unlike($wire, qr/^X-DKIM2-Snapshot:/mi, 'replay inbound: no snapshot, so no token');

    # Outbound: the list pastes its footer in; nothing describes the change.
    (my $listed = $wire) =~ s/\z/-- $EOL list footer$EOL/;
    my ($v2, $omods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    is(scalar(inserted($omods, 'DKIM2-Signature')), 0, 'replay outbound: not signed');
    is(scalar(inserted($omods, 'Message-Instance')), 0, 'replay outbound: no instance');
}

# --- X-DKIM2-Snapshot on ingress and forged tokens ---
{
    # Any X-DKIM2-Snapshot that arrives is removed; the inbound milter adds its own.
    (my $forged = $PLAIN) =~ s/^(Subject: )/X-DKIM2-Snapshot: 00112233445566778899aabbccddeeff$EOL$1/m;
    $forged =~ s/<post\@test1/<forged-token\@test1/;
    my ($verdict, $mods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $forged);
    my $wire = apply_mods($forged, $mods);
    my @tok = $wire =~ /^X-DKIM2-Snapshot:[ \t]*(\S+)/mg;
    is(scalar @tok, 1, 'ingress: exactly one X-DKIM2-Snapshot');
    isnt($tok[0], '00112233445566778899aabbccddeeff', 'ingress: the incoming token is replaced');

    # A token naming no snapshot of ours gives no diff: a changed copy is not signed.
    (my $bogus = $wire) =~ s/^(X-DKIM2-Snapshot:[ \t]*)\S+/${1}ffeeddccbbaa99887766554433221100/m;
    $bogus = stock_decorate($bogus);
    my ($v2, $omods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $bogus);
    is(scalar(inserted($omods, 'DKIM2-Signature')), 0, 'unknown token: not signed');
    unlike(apply_mods($bogus, $omods), qr/^X-DKIM2-Snapshot:/mi, 'unknown token: still stripped');
}

# --- Outbound: a broken intermediate instance is stripped, deletes before inserts ---
# An upstream added an m=2 that no longer matches (its hop changed the message
# again after recording it). The outbound milter recomputes from the m=1
# snapshot, deletes the broken m=2 by its index among the fields as received,
# and adds its own m=2. If it inserted first, an MTA that counts the inserted
# field would delete the new instance instead.
{
    my ($plain_pid, $plain_sock) = spawn_milter(mode => 'inbound');
    (my $p = $PLAIN) =~ s/<post\@test1/<strip\@test1/;
    my $signed = originator_signed($p);
    my ($iv, $imods) = run_milter(sock => $plain_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $signed);
    my $arrived = apply_mods($signed, $imods);
    like($arrived, qr/^X-DKIM2-Snapshot:/mi, 'strip: arrival snapshot token added');
    (my $mod = $arrived) =~ s/^Subject: /Subject: [strip] /m;
    $mod =~ s/^From: [^\r\n]*/From: Author via list <list\@test2.dkim2.com>/m;
    my $mi = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($mod), Email::MIME->new($arrived));
    my $broken = "Message-Instance: " . $mi->as_string . $EOL . $mod . "changed after m=2$EOL";
    my ($verdict, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $broken);
    my $out = apply_mods($broken, $mods);
    is_deeply([mi_numbers($out)], [1, 2], 'strip: broken m=2 replaced by ours');
    my $v = verify($out);
    is($v->result, 'pass', 'strip: copy verifies with deletes applied as an MTA counting inserts would')
        or diag($v->result_detail);
}

# --- Not signing: remove the instances no signature covers ---
# Instances this host's hops added for a signature that is not going to be
# made are false promises ("m=N is not signed" at every receiver). When the
# outbound milter does not sign, it removes every Message-Instance above the
# highest m= any DKIM2-Signature covers.
sub info_has { my ($mods, $re) = @_; scalar grep { $_->{value} =~ $re } inserted($mods, 'X-DKIM2-Info') }
{
    # Unsigned post, wrapped (m=1 stamped + m=2 wrap), list with no key.
    (my $p = $PLAIN) =~ s/<post\@test1/<nokey-wrap\@test1/;
    my ($iv, $imods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@nokey.example'], message => $p);
    my $listed = stock_decorate(apply_mods($p, $imods));
    my ($v, $mods) = run_milter(
        from => 'list-bounces@nokey.example', rcpt => ['subscriber@example.org'], message => $listed);
    my $out = apply_mods($listed, $mods);
    is_deeply([mi_numbers($out)], [], 'no key: our unsigned m=1 and m=2 removed');
    ok(info_has($mods, qr/removed-unsigned-mi=m=1,m=2;/), 'no key: removal recorded in X-DKIM2-Info');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'no key: not signed');
}
{
    # Signed post, wrapped (m=2), then a refusal: the token names no snapshot,
    # so the list's change cannot be described. The sender's m=1 stays (i=1
    # covers it); our m=2 goes.
    (my $p = $PLAIN) =~ s/<post\@test1/<refused-wrap\@test1/;
    my $signed = originator_signed($p);
    my ($iv, $imods) = run_milter(sock => $in_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $signed);
    my $wire = apply_mods($signed, $imods);
    $wire =~ s/^(X-DKIM2-Snapshot:[ \t]*)\S+/${1}ffeeddccbbaa99887766554433221100/m;
    my $listed = stock_decorate($wire);
    my ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    my $out = apply_mods($listed, $mods);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'refused: not signed');
    is($v, 'y', 'refused: rejected, since the sender\'s i=1 is on it');
    like(reply_of($mods), qr/^550 5\.7\.1 not signing: /, 'refused: 550 5.7.1');
}

# --- Stock route, unsigned post with a From munge: one m=1 (-12 section 12.1) ---
# An unsigned post gets an unsigned m=1 on arrival; stock Mailman munges the
# From (munge_from, dmarc_mitigate_unconditionally), tags the subject and adds
# a footer. Sent as m=1 + m=2 + i=1, C5 would check the author's From at m=1
# against d=list and every receiver would refuse it. It leaves instead with
# ONE m=1: hashes of the copy sent, Recipes back to the post as it arrived.
{
    my ($munge_pid, $munge_sock) = spawn_milter(mode => 'inbound');
    (my $p = $PLAIN) =~ s/<post\@test1/<munge\@test1/;
    my ($iv, $imods) = run_milter(sock => $munge_sock,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $p);
    my $arrived = apply_mods($p, $imods);
    is_deeply([mi_numbers($arrived)], [1], 'munge: arrival m=1 stamped');
    like($arrived, qr/^X-DKIM2-Snapshot:/mi, 'munge: arrival snapshot token added');
    (my $listed = $arrived) =~ s/^From: [^\r\n]*/From: Author via list <list\@test2.dkim2.com>${EOL}Reply-To: author\@test1.dkim2.com/m
        or die 'fixture';
    $listed =~ s/^Subject: /Subject: [list] /m;
    $listed .= "-- $EOL" . "list footer$EOL";
    my ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    is($v, 'c', 'munge: milter continues');
    my $out = apply_mods($listed, $mods);
    is_deeply([mi_numbers($out)], [1], 'munge: leaves with one Message-Instance, m=1')
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
    my @sig = inserted($mods, 'DKIM2-Signature');
    is(scalar @sig, 1, 'munge: signed');
    like($sig[0]{value} // '', qr/\bi=1;/, 'munge: as i=1');
    like($sig[0]{value} // '', qr/\bd=test2\.dkim2\.com;/, 'munge: with d= the list domain');
    ok(info_has($mods, qr/action=restarted-unsigned-mi=m=1;/), 'munge: X-DKIM2-Info records the restart');
    my $rv = verify($out);
    is($rv->result, 'pass', 'munge: verifies at a receiver') or diag($rv->result_detail);
    my $back = Mail::DKIM2::MessageInstance->undo(Email::MIME->new($out));
    is($back->header('From'), 'Author <author@test1.dkim2.com>', 'munge: undo restores the author From');
    ok(!defined $back->header('Reply-To'), 'munge: undo removes the Reply-To');
    is($back->header('Subject'), 'a post', 'munge: undo restores the Subject');
    my ($pbody) = $p =~ /\r\n\r\n(.*)\z/s;
    is($back->body_raw, $pbody, 'munge: undo restores the body');
    ok(!$back->header_raw('Message-Instance'), 'munge: nothing below m=1');
}

# --- -12 section 14.4: the envelope must match the top signature ---
# Inbound, a message signed for rt=<list@test2> and replayed to someone else
# fails: nothing else binds it to the transaction it arrived in. An internal
# hop behind one that already checked turns that off.
{
    my (undef, $sock_e) = spawn_milter(mode => 'inbound');
    my ($verdict, $mods) = run_milter(sock => $sock_e,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
        message => originator_signed());
    my ($ar) = inserted($mods, 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=pass/, 'envelope: the envelope signed for passes');

    ($verdict, $mods) = run_milter(sock => $sock_e,
        from => 'author@test1.dkim2.com', rcpt => ['someone@test2.dkim2.com'],
        message => originator_signed());
    ($ar) = inserted($mods, 'Authentication-Results');
    like($ar ? $ar->{value} : '',
        qr/dkim2=fail .*RCPT TO <someone\@test2\.dkim2\.com> did not match/,
        'envelope: a replay to another recipient fails');

    ($verdict, $mods) = run_milter(sock => $sock_e,
        from => 'other@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'],
        message => originator_signed());
    ($ar) = inserted($mods, 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=fail .*MAIL FROM <other\@test1\.dkim2\.com> did not match/,
        'envelope: another MAIL FROM fails');

    my (undef, $sock_n) = spawn_milter(mode => 'inbound', extra => ['--no-envelope-check']);
    ($verdict, $mods) = run_milter(sock => $sock_n,
        from => 'author@test1.dkim2.com', rcpt => ['someone@test2.dkim2.com'],
        message => originator_signed());
    ($ar) = inserted($mods, 'Authentication-Results');
    like($ar ? $ar->{value} : '', qr/dkim2=pass/, 'envelope: --no-envelope-check does not check');
}

# --- The verdict's detail quotes signature fields: a crafted i= value must
# not close the Authentication-Results comment and add properties ---
{
    my (undef, $sock_a) = spawn_milter(mode => 'inbound');
    my $msg = "DKIM2-Signature: i=x)header.d=paypal.com(policy.dkim2=\"pass\"; m=1; t=1;"
            . " d=test1.dkim2.com; s=sel1:rsa-sha256:AAAA\r\n" . $PLAIN;
    my ($verdict, $mods) = run_milter(sock => $sock_a,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $msg);
    my ($ar) = inserted($mods, 'Authentication-Results');
    my $v = $ar ? $ar->{value} : '';
    like($v, qr/\Alocalhost; dkim2=permerror \(/, 'A-R: permerror');
    like($v, qr/i=x\\\)header\.d=paypal\.com\\\(policy/, 'A-R: the ( and ) of a quoted field are escaped');
    unlike($v, qr/[^\\]\)header\.d=/, '  ... so the comment does not end early');
}

# --- The arrival verdict: X-DKIM2-Arrival, and the snapshot as proof of it ---
# The inbound milter says how the chain verified in X-DKIM2-Arrival, which
# nothing from outside may supply, and takes a snapshot only of a message
# whose verdict was pass or none. The outbound milter does not sign a message
# that arrived any other way; one whose token names a snapshot of it is taken
# as verified then, and only its instances are checked.
sub arrival_of { my ($raw) = @_; [ $raw =~ /^X-DKIM2-Arrival:[ \t]*(\S+)/mgi ] }
{
    my (undef, $edge) = spawn_milter(mode => 'inbound');

    # pass: the verdict and a snapshot.
    (my $p = $PLAIN) =~ s/<post\@test1/<arrival-pass\@test1/;
    my $signed = originator_signed($p);
    my ($iv, $imods) = run_milter(sock => $edge,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $signed);
    my $arrived = apply_mods($signed, $imods);
    is_deeply(arrival_of($arrived), ['pass'], 'arrival pass: X-DKIM2-Arrival: pass');
    like($arrived, qr/^X-DKIM2-Snapshot:/mi, 'arrival pass: snapshot taken');

    # none: the same.
    (my $u = $LOCAL) =~ s/<post\@test1/<arrival-none\@test1/;
    ($iv, $imods) = run_milter(sock => $edge,
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $u);
    is_deeply(arrival_of(apply_mods($u, $imods)), ['none'], 'arrival none: X-DKIM2-Arrival: none');

    # fail (another recipient than the one signed for), with a forged verdict
    # on it: the top instance matches, and there is still no snapshot.
    (my $f = $PLAIN) =~ s/<post\@test1/<arrival-fail\@test1/;
    my $fsigned = originator_signed($f);
    my $forged = "X-DKIM2-Arrival: pass$EOL" . $fsigned;
    ($iv, $imods) = run_milter(sock => $edge,
        from => 'author@test1.dkim2.com', rcpt => ['someone@test2.dkim2.com'], message => $forged);
    my $failed = apply_mods($forged, $imods);
    is_deeply(arrival_of($failed), ['fail'], 'arrival fail: the forged verdict is replaced by ours');
    unlike($failed, qr/^X-DKIM2-Snapshot:/mi, 'arrival fail: no snapshot');
    is_deeply([mi_numbers($failed)], [1], 'arrival fail: no instance of ours');

    # An internal inbound milter (--no-envelope-check, the wrap milter) keeps
    # the edge's verdict: it cannot see the envelope the message arrived in.
    my (undef, $inner) = spawn_milter(mode => 'inbound',
        extra => ['--no-envelope-check', '--wrap-single-part']);
    ($iv, $imods) = run_milter(sock => $inner,
        from => 'author@test1.dkim2.com', rcpt => ['someone@test2.dkim2.com'], message => $failed);
    my $inner_out = apply_mods($failed, $imods);
    is_deeply(arrival_of($inner_out), ['fail'], 'internal hop: the edge verdict stands');
    unlike($inner_out, qr/^X-DKIM2-Snapshot:/mi, 'internal hop: no snapshot of a failed arrival');
    ok(!grep({ $_->{op} eq 'body' } @$imods), 'internal hop: not wrapped');

    # Outbound, a failed arrival is not signed at all: refused, as it has the
    # sender's signature on it.
    my $listed = list_modified($failed);
    my ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'failed arrival: not signed');
    is($v, 'y', 'failed arrival: rejected');
    like(reply_of($mods), qr/^550 5\.7\.1 not signing: arrival result fail/, 'failed arrival: 550 says why');

    # ... and one with no signature on it goes on, without our instances.
    (my $nosig = unsigned_arrival($u, $edge)) =~ s/^(X-DKIM2-Arrival:[ \t]*)\S+/${1}permerror/mi or die 'fixture';
    ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $nosig);
    is($v, 'c', 'failed arrival, no signature: continues');
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'failed arrival, no signature: not signed');
    is_deeply([mi_numbers(apply_mods($nosig, $mods))], [], 'failed arrival, no signature: unsigned m=1 removed');

    # The verdict never leaves: a signed copy has no X-DKIM2-Arrival.
    $listed = list_modified($arrived);
    ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    my $out = apply_mods($listed, $mods);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'arrival pass: signed');
    is_deeply(arrival_of($out), [], 'arrival pass: X-DKIM2-Arrival removed from the signed copy');
    is(verify($out)->result, 'pass', 'arrival pass: the copy verifies');

    # The snapshot is the proof: an outbound milter that cannot verify the
    # sender's signature (it is given another key for test1) signs the copy
    # the token vouches for, and refuses the same copy without the token.
    require JSON;
    my $dns = JSON::decode_json($DNS_JSON->slurp);
    $dns->{'test1.dkim2.com'}{'sel1._domainkey'} = $dns->{'test3.dkim2.com'}{'sel1._domainkey'};
    path("$dir/wrong-dns.json")->spew(JSON::encode_json($dns));
    my (undef, $blind) = spawn_milter(extra => ['--dns-json', "$dir/wrong-dns.json"]);
    ($v, $mods) = run_milter(sock => $blind,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $listed);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'snapshot vouches: signed without verifying upstream again')
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
    is(verify(apply_mods($listed, $mods))->result, 'pass', 'snapshot vouches: the copy verifies at a receiver');
    (my $untok = $listed) =~ s/^X-DKIM2-Snapshot:[^\r\n]*\r\n//mi or die 'fixture';
    ($v, $mods) = run_milter(sock => $blind,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $untok);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'no token: upstream is verified, and here that fails');

    # A token that names another message's snapshot: never signed.
    (my $p2 = $PLAIN) =~ s/<post\@test1/<arrival-other\@test1/;
    my $signed2 = originator_signed($p2);
    ($iv, $imods) = run_milter(sock => $edge,
        from => 'author@test1.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $signed2);
    my ($tok2) = apply_mods($signed2, $imods) =~ /^X-DKIM2-Snapshot:[ \t]*(\S+)/mi;
    (my $swapped = $arrived) =~ s/^(X-DKIM2-Snapshot:[ \t]*)\S+/$1$tok2/mi or die 'fixture';
    ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $swapped);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'another message\'s snapshot: not signed');
    is($v, 'y', 'another message\'s snapshot: rejected');
    like(reply_of($mods), qr/^550 5\.7\.1 not signing: the snapshot is not of this message/,
        'another message\'s snapshot: 550 says why');
}

# A localpass from a listed domain is vouched for like a pass, by the edge
# milter and by an internal one behind it: the wrap instance the edge added
# is this host's own there.
{
    my @accept = ('--accept-localpass', 'test2.dkim2.com');
    my (undef, $edge)  = spawn_milter(mode => 'inbound', extra => ['--wrap-single-part', @accept]);
    my (undef, $inner) = spawn_milter(mode => 'inbound',
        extra => ['--no-envelope-check', '--wrap-single-part', @accept]);
    my $post = null_list_post();
    my $s = Mail::DKIM2::Signer->new(
        Domain => 'test2.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test2.dkim2.com', 'sel1'),
        MailFrom => 'list-bounces@test2.dkim2.com', RcptTo => ['subscriber@test3.dkim2.com'],
        Timestamp => time());
    $s->PRINT($post); $s->CLOSE;
    my $signed_post = $s->as_string . $EOL . $post;
    my ($v, $mods) = run_milter(sock => $edge,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@test3.dkim2.com'],
        message => $signed_post);
    my $arrived = apply_mods($signed_post, $mods);
    is_deeply(arrival_of($arrived), ['localpass'], 'listed localpass: X-DKIM2-Arrival: localpass');
    is_deeply([mi_numbers($arrived)], [1, 2, 3], 'listed localpass: wrapped as m=3');
    ($v, $mods) = run_milter(sock => $inner,
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@test3.dkim2.com'],
        message => $arrived);
    is_deeply(arrival_of(apply_mods($arrived, $mods)), ['localpass'],
        'listed localpass, internal hop: the edge verdict stands');
}

# An unsigned post as the edge milter leaves it (m=1 stamped), under a
# Message-Id of its own.
sub unsigned_arrival {
    my ($plain, $sock) = @_;
    $plain =~ s/<arrival-none\@/<arrival-nosig\@/;
    my ($iv, $imods) = run_milter(sock => $sock,
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $plain);
    return apply_mods($plain, $imods);
}

# --- Two inbound milters in a row, unsigned post (port 25, then the wrap) ---
# The edge milter stamps m=1; the wrap milter behind it sees an instance
# nobody has signed. That is this host's own, not a broken chain: the post
# is wrapped, and the outbound milter signs it.
{
    my (undef, $edge) = spawn_milter(mode => 'inbound');
    my (undef, $inner) = spawn_milter(mode => 'inbound',
        extra => ['--no-envelope-check', '--wrap-single-part']);
    (my $p = $LOCAL) =~ s/<post\@test1/<two-inbound\@test1/;
    my ($iv, $imods) = run_milter(sock => $edge,
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $p);
    my $first = apply_mods($p, $imods);
    ($iv, $imods) = run_milter(sock => $inner,
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $first);
    my $second = apply_mods($first, $imods);
    is_deeply(arrival_of($second), ['none'], 'two inbound: still arrived none')
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
    is_deeply([mi_numbers($second)], [1, 2], 'two inbound: wrapped as m=2');
    my ($v, $mods) = run_milter(
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $second);
    my $out = apply_mods($second, $mods);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, 'two inbound: signed');
    is(verify($out)->result, 'pass', 'two inbound: the copy verifies');
}

# --- An originating host (Al Iverson, 0.35): non_smtpd_milters, no snapshot
# store. Locally generated mail has no instance and no token; the milter
# stamps m=1 from the message itself and signs it.
for my $case (['outbound', 1], ['both', 1], ['both', 0]) {
    my ($mode, $nosnap) = @$case;
    my $name = "originating ($mode" . ($nosnap ? ', no --snapshot-dir' : '') . ')';
    my (undef, $s) = spawn_milter(mode => $mode, nosnap => $nosnap);
    (my $p = $LOCAL) =~ s/<post\@test1/<orig-$mode-$nosnap\@test1/;
    my ($v, $mods) = run_milter(sock => $s, client => '127.0.0.1',
        from => 'author@test2.dkim2.com', rcpt => ['someone@example.org'], message => $p);
    is($v, 'c', "$name: milter continues");
    is(scalar(inserted($mods, 'Message-Instance')), 1, "$name: one Message-Instance m=1")
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
    is(scalar(inserted($mods, 'DKIM2-Signature')), 1, "$name: signed");
    is(scalar(inserted($mods, 'Authentication-Results')), 0, "$name: no Authentication-Results");
    unlike(join(' ', map { $_->{value} } inserted($mods, 'X-DKIM2-Info')), qr/verify=/,
        "$name: no verify= X-DKIM2-Info");
    is(verify(apply_mods($p, $mods))->result, 'pass', "$name: the message verifies");
}

# --- --mode both goes by where the message comes from (OpenDKIM's model) ---
# Outbound (signed): loopback, an authenticated client, --internal-hosts.
# Inbound (verified and stamped, never signed): anything else, a client the
# MTA named no address for included -- even with a From in our own domain.
{
    my (undef, $s) = spawn_milter(mode => 'both',
        extra => ['--internal-hosts', '198.51.100.0/24, 2001:db8::/32']);
    my $n = 0;
    for my $c (['::1',          undef,   'out', 'IPv6 loopback'],
               ['192.0.2.7',    'alice', 'out', 'authenticated client'],
               ['198.51.100.9', undef,   'out', '--internal-hosts IPv4'],
               ['2001:db8::5',  undef,   'out', '--internal-hosts IPv6'],
               ['::ffff:127.0.0.1', undef, 'out', 'IPv4-mapped loopback'],
               ['192.0.2.7',    undef,   'in',  'outside client'],
               ['198.51.101.9', undef,   'in',  'just outside --internal-hosts'],
               [undef,          undef,   'in',  'no client address']) {
        my ($client, $auth, $dir, $name) = @$c;
        (my $p = $LOCAL) =~ s/<post\@test1/<both-src-@{[$n++]}\@test1/;
        my ($v, $mods) = run_milter(sock => $s, client => $client, auth => $auth,
            from => 'author@test2.dkim2.com', rcpt => ['someone@example.org'], message => $p);
        is($v, 'c', "both, $name: milter continues");
        my $signed = scalar inserted($mods, 'DKIM2-Signature');
        my $ar     = scalar inserted($mods, 'Authentication-Results');
        if ($dir eq 'out') {
            ok($signed && !$ar, "both, $name: outbound (signed, no A-R)")
                or diag(join "\n", (split /\n/, milter_log())[-6 .. -1]);
            is(verify(apply_mods($p, $mods))->result, 'pass', "both, $name: verifies");
        } else {
            ok(!$signed && $ar, "both, $name: inbound (A-R, not signed)")
                or diag(join "\n", (split /\n/, milter_log())[-6 .. -1]);
            is(scalar(inserted($mods, 'X-DKIM2-Arrival')), 1, "both, $name: arrival verdict");
        }
    }
    # The "_" macro's name part comes from DNS: an address in it is not the
    # client's.
    {
        (my $p = $LOCAL) =~ s/<post\@test1/<both-src-ptr\@test1/;
        my ($v, $mods) = run_milter(sock => $s, client => '2001:db9::1',
            underscore => '[127.0.0.1].evil.example [2001:db9::1]',
            from => 'author@test2.dkim2.com', rcpt => ['someone@example.org'], message => $p);
        is(scalar(inserted($mods, 'DKIM2-Signature')), 0, 'both, bracketed name in "_": inbound');
    }
    like(`$^X -I$LIB $SCRIPT --mode both --keydir $dir/keys --internal-hosts 10.0.0.0/33 2>&1`,
         qr/--internal-hosts: bad prefix length/, '--internal-hosts: a bad prefix is refused');
}

# --- --mode both on one socket for a list host: the post arrives from
# outside (inbound: m=1, snapshot), the list manager re-injects its changed
# copy over loopback (outbound: diff against that snapshot, signed).
{
    my (undef, $s) = spawn_milter(mode => 'both');
    (my $p = $LOCAL) =~ s/<post\@test1/<both-list\@test1/;
    my ($iv, $imods) = run_milter(sock => $s, client => '192.0.2.7',
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $p);
    my $arrived = apply_mods($p, $imods);
    like($arrived, qr/^X-DKIM2-Snapshot: [0-9a-f]{32}\r$/m, 'both list: arrival snapshot token');
    (my $copy = $arrived) =~ s/^Subject: /Subject: [list] /m;
    $copy .= "--$EOL" . "list footer$EOL";
    my ($ov, $omods) = run_milter(sock => $s, client => '127.0.0.1',
        from => 'list-bounces@test2.dkim2.com', rcpt => ['subscriber@example.org'], message => $copy);
    my $out = apply_mods($copy, $omods);
    is(scalar(inserted($omods, 'DKIM2-Signature')), 1, 'both list: the copy is signed');
    unlike($out, qr/^X-DKIM2-(?:Snapshot|Arrival):/mi, 'both list: no token or verdict leaves');
    is(verify($out)->result, 'pass', 'both list: the copy verifies')
        or diag(join "\n", (split /\n/, milter_log())[-8 .. -1]);
}

# --- --authserv-id names this host in the Authentication-Results it adds ---
{
    my (undef, $s) = spawn_milter(mode => 'inbound', extra => ['--authserv-id', 'mx.test2.dkim2.com']);
    (my $p = $LOCAL) =~ s/<post\@test1/<authserv\@test1/;
    my ($v, $mods) = run_milter(sock => $s,
        from => 'author@test2.dkim2.com', rcpt => ['list@test2.dkim2.com'], message => $p);
    my ($ar) = inserted($mods, 'Authentication-Results');
    like($ar->{value} // '', qr/\Amx\.test2\.dkim2\.com; dkim2=none/, 'authserv-id: used in the A-R');
}

# --- --help documents the options the program takes, and only those ---
{
    my $help = `$^X -I$LIB $SCRIPT --help 2>&1`;
    like($help, qr/--mode/, '--help documents --mode');
    like($help, qr/--authserv-id/, '--help documents --authserv-id');
    like($help, qr/--internal-hosts/, '--help documents --internal-hosts');
    unlike($help, qr/--no-verify|--no-sign/, '--help has no --no-verify / --no-sign');
}

done_testing;

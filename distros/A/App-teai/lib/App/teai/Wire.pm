package App::teai::Wire;
use v5.36;
use Exporter 'import';
use Cpanel::JSON::XS ();
use Cpanel::JSON::XS::Type ();
use Encode ();
use Time::HiRes ();
use Time::Local ();
use App::teai::Err;

our $VERSION = '0.08';
our @EXPORT_OK = qw(valid_id MAX_PAYLOAD ns session_subject parse_subject encode_payload
    decode_payload parse_ack iso_time utc_time utc_now text_in new_msg_id pub_header format_human format_json
    parse_address address_text project_subject utc_epoch);

use constant MAX_PAYLOAD => 1047552;

my @PAYLOAD_KEYS = qw(kind re thread via body project agent role status);
my @NOT_NULL     = qw(re thread body status);
my @JSON_KEYS    = qw(seq time from to kind re thread via body project agent role status);
my %KINDS        = map { $_ => 1 } qw(msg ask reply);
my $ID           = qr/[A-Za-z0-9_-]{1,64}/;

my $bytes_json = Cpanel::JSON::XS->new->utf8->canonical;
my $chars_json = Cpanel::JSON::XS->new->canonical;

sub valid_id ($s) { defined $s && !ref $s && $s =~ /\A[A-Za-z0-9_-]{1,64}\z/ }

sub ns ($seconds) { $seconds * 1_000_000_000 }

sub session_subject ($to, $from) {
    for my $id ($to, $from) {
        App::teai::Err::fail(2, 'invalid id ' . ($id // '')) unless valid_id($id);
    }
    "teai.s.$to.$from";
}

sub project_subject ($project, $from) {
    for my $id ($project, $from) {
        App::teai::Err::fail(2, 'invalid id ' . ($id // '')) unless valid_id($id);
    }
    "teai.p.$project.$from";
}

sub parse_subject ($s) {
    return undef unless defined $s && $s =~ /\Ateai\.([sp])\.($ID)\.($ID)\z/;
    return { type => 'p', project => $2, to => "project:$2", from => $3 } if $1 eq 'p';
    { type => $1, to => $2, from => $3 };
}

sub parse_address ($text) {
    return undef unless defined $text && !ref $text;
    return { type => 'session', id => $1 } if $text =~ /\Asession:($ID)\z/;
    return { type => 'live', project => $1 } if $text =~ /\Alive:($ID)\z/;
    return { type => 'role', project => $1, role => $2 } if $text =~ m{\Arole:($ID)/($ID)\z};
    return { type => 'project', project => $1 } if $text =~ /\Aproject:($ID)\z/;
    return undef;
}

sub address_text ($addr) {
    my $type = $addr->{type} // '';
    return "session:$addr->{id}" if $type eq 'session';
    return "live:$addr->{project}" if $type eq 'live';
    return "role:$addr->{project}/$addr->{role}" if $type eq 'role';
    return "project:$addr->{project}" if $type eq 'project';
    die "unknown address type '$type'\n";
}

sub encode_payload ($p) {
    my %h = map { defined $p->{$_} ? ($_ => $p->{$_}) : () } @PAYLOAD_KEYS;
    my $bytes = $bytes_json->encode(\%h);
    my $n = length $bytes;
    App::teai::Err::fail(2, "message too large ($n bytes, limit " . MAX_PAYLOAD . ")") if $n > MAX_PAYLOAD;
    $bytes;
}

sub decode_payload ($bytes) {
    my $types;
    my $p = eval { $bytes_json->decode($bytes, $types) };
    return undef unless ref $p eq 'HASH' && defined $p->{kind} && !ref $p->{kind} && $KINDS{ $p->{kind} };
    return undef if grep { exists $p->{$_} && !defined $p->{$_} } @NOT_NULL;
    delete @$p{ grep { !defined $p->{$_} } @PAYLOAD_KEYS };
    if (exists $p->{re}) {
        return undef if ref $p->{re} || $p->{re} !~ /\A[1-9][0-9]{0,15}\z/;
        $p->{re} += 0;
    }
    return undef if exists $p->{thread} && !valid_id($p->{thread});
    return undef if exists $p->{body} && !_json_string($types->{body});
    return undef if exists $p->{status} && ref $p->{status} ne 'HASH';
    if (exists $p->{via}) {
        my $addr = parse_address($p->{via});
        delete $p->{via} unless $addr && $addr->{type} ne 'session';
    }
    $p;
}

sub _json_string ($type) {
    defined $type && !ref $type && $type == Cpanel::JSON::XS::Type::JSON_TYPE_STRING()
}

sub parse_ack ($subject) {
    my @t = split /\./, $subject, -1;
    return undef unless @t == 9 && $t[0] eq '$JS' && $t[1] eq 'ACK';
    return undef if grep { !/\A[0-9]+\z/ } @t[4 .. 8];
    my ($stream, $consumer, $delivered, $seq, $cseq, $time_ns, $pending) = @t[2 .. 8];
    {
        stream => $stream, consumer => $consumer, delivered => $delivered + 0, seq => $seq + 0,
        cseq => $cseq + 0, time_ns => $time_ns, pending => $pending + 0,
    };
}

sub _iso ($secs, $ms) {
    my ($S, $M, $H, $d, $m, $y) = gmtime $secs;
    sprintf '%04d-%02d-%02dT%02d:%02d:%02d.%sZ', $y + 1900, $m + 1, $d, $H, $M, $S, $ms;
}

sub iso_time ($ns) {
    $ns = sprintf '%012s', $ns =~ s/\A0+(?=\d)//r;
    $ns =~ tr/ /0/;
    my $secs = substr $ns, 0, length($ns) - 9;
    my $ms   = substr $ns, -9, 3;
    _iso($secs + 0, $ms);
}

sub utc_time ($t) {
    my ($y, $mo, $d, $h, $mi, $s, $frac, $zone, $sign, $oh, $om) = ($t // '') =~
        /\A(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d+))?(?:(Z)|([+-])(\d\d):(\d\d))\z/
        or return $t;
    my $secs = eval { Time::Local::timegm_modern($s, $mi, $h, $d, $mo - 1, $y) } // return $t;
    $secs -= ($sign eq '-' ? -1 : 1) * ($oh * 3600 + $om * 60) unless $zone;
    _iso($secs, substr(($frac // '') . '000', 0, 3));
}

sub utc_epoch ($t) {
    my ($y, $mo, $d, $h, $mi, $s, $ms) = ($t // '') =~ /\A(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)\.(\d{3})Z\z/
        or return undef;
    my $secs = eval { Time::Local::timegm_modern($s, $mi, $h, $d, $mo - 1, $y) } // return undef;
    return $secs + $ms / 1000;
}

sub utc_now () {
    my $t = Time::HiRes::time();
    my $s = int $t;
    _iso($s, sprintf '%03d', int(($t - $s) * 1000));
}

sub text_in ($bytes) {
    my $src = $bytes;
    my $s = eval { Encode::decode('UTF-8', $src, Encode::FB_CROAK | Encode::LEAVE_SRC) };
    return ($s, 0) if defined $s;
    ($s) = Encode::decode('UTF-8', $bytes, Encode::FB_DEFAULT | Encode::LEAVE_SRC);
    ($s, 1);
}

sub new_msg_id () {
    my $raw = '';
    if (open my $fh, '<:raw', '/dev/urandom') {
        read $fh, $raw, 16;
    }
    $raw .= pack 'C', int rand 256 while length $raw < 16;
    unpack 'H32', $raw;
}

sub pub_header ($msg_id) { "NATS/1.0\r\nNats-Msg-Id: $msg_id\r\n\r\n" }

sub format_human ($r) {
    my $h = "--- #$r->{seq} $r->{time} $r->{from} -> $r->{to} $r->{kind}";
    $h .= " re=$r->{re}"           if defined $r->{re};
    $h .= " thread=$r->{thread}"   if defined $r->{thread};
    $h .= " via=$r->{via}"         if defined $r->{via};
    $h .= " delivered=$r->{delivered}" if ($r->{delivered} // 0) > 1;
    $h .= ' status=' . $chars_json->encode($r->{status}) if defined $r->{status};
    my $body = $r->{body} // '';
    $body =~ s/\n+\z//;
    "$h\n$body\n";
}

sub format_json ($r) {
    my %h = map { defined $r->{$_} ? ($_ => $r->{$_}) : () } @JSON_KEYS;
    $chars_json->encode(\%h);
}

1;
__END__

=head1 NAME

App::teai::Wire - subjects, payloads and record formatting

=head1 DESCRIPTION

Pure helpers with no connection, exported on request. Failures are
L<App::teai::Err> objects; code 2 for a bad id or oversize payload.

=over 4

=item C<valid_id($s)>

True for 1 to 64 characters of C<A-Za-z0-9_>: session, project, role
and thread ids.

=item C<session_subject($to, $from)>

C<teai.s.TO.FROM>.

=item C<project_subject($project, $from)>

C<teai.p.P.FROM>.

=item C<parse_subject($s)>

The subject back as C<{type =E<gt> 's', to, from}> or C<{type =E<gt>
'p', project, to =E<gt> 'project:P', from}>; undef for anything else.

=item C<parse_ack($subject)>

A JetStream ack subject as C<{stream, consumer, delivered, seq, cseq,
time_ns, pending}>; undef for anything else.

=item C<parse_address($text)>

C<session:ID>, C<live:P>, C<role:P/R> or C<project:P> as a hash, each
part a valid id; undef for anything else. See L<App::teai/send>.

=item C<address_text($addr)>

Such a hash back as text. Dies with C<unknown address type 'TYPE'>.

=back

=head2 Payloads and text

=over 4

=item C<MAX_PAYLOAD>

1047552 bytes.

=item C<encode_payload($p)>

The defined C<kind>, C<re>, C<thread>, C<via>, C<body>, C<project>,
C<agent>, C<role> and C<status> fields of C<$p> as JSON bytes.

=item C<decode_payload($bytes)>

The payload hash, or undef for a bad one. A bad C<via> is dropped.

=item C<new_msg_id()>

32 random hex digits: the C<Nats-Msg-Id> of a publish.
C<pub_header($msg_id)> is its header block.

=item C<text_in($bytes)>

C<($text, $had_bad_bytes)>: UTF-8 decoded, bad sequences as U+FFFD.

=back

=head2 Time

UTC, C<YYYY-MM-DDTHH:MM:SS.mmmZ>.

=over 4

=item C<utc_now()>

The current time. C<iso_time($ns)> converts nanoseconds since the
epoch; C<ns($seconds)> seconds to nanoseconds. C<utc_time($t)>
normalises an RFC 3339 timestamp, else returns it unchanged;
C<utc_epoch($t)> parses one to epoch seconds, else undef.

=back

=head2 Records

A stored message: C<seq>, C<time>, C<from>, C<to>, C<kind> and the
payload fields. C<format_human($r)> is the text the read commands
print (header C<--- #SEQ TIME FROM -E<gt> TO KIND>, present detail
lines, body); C<format_json($r)> one canonical JSON object.

=head1 AUTHOR


vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut

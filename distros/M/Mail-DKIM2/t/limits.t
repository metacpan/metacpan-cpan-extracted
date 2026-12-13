#!/usr/bin/perl -w
# No header field over MAX_FIELD_LENGTH (65536) octets (2026-12-11, Bron):
# counted from the start of the name to the end of the last line, the
# folds included and the final line break not. Anything longer is no real
# mail, and every field is parsed and hashed.
#
#  - Verifier: "PERMERROR: header field too long" for a message with a
#    DKIM2 field (after "malformed header field"); still none without one.
#  - Signer: refuses ("header field too long"), and refuses to emit a
#    DKIM2-Signature that long.
#  - MAX_RECIPIENTS (100): no rt= of more, from the Verifier (PERMERROR)
#    or the Signer (refuses; sign_for_recipient croaks).
#  - MessageInstance->calculate: a Message-Instance that would be longer
#    takes the null body Recipe; if that is still too long, it dies.
use 5.020;
use strict;
use warnings;
use Test::More;
use lib 'lib', 't/lib';
use DKIM2TestKeys;
use Mail::DKIM2::Common qw(MAX_FIELD_LENGTH);
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::Signer;
use Mail::DKIM2::Verifier;
use MIME::Base64 ();

is(MAX_FIELD_LENGTH, 65536, 'the limit is 64 KB');

my $LONG = 'PERMERROR: header field too long';

sub signer {
    Mail::DKIM2::Signer->new(
        Domain => 'test1.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
        MailFrom => 'a@test1.dkim2.com', RcptTo => ['b@test2.dkim2.com'],
        Timestamp => 1740000000);
}

sub signed {
    my ($raw) = @_;
    my $mi  = Mail::DKIM2::MessageInstance->calculate($raw);
    my $msg = $mi->as_header . "\r\n$raw";
    my $s = signer();
    $s->PRINT($msg); $s->CLOSE;
    return ($s->result, $s->details) unless $s->result eq 'signed';
    (my $sig = $s->as_string) =~ s/\r?\n\z//;
    return "$sig\r\n$msg";
}

sub verify {
    my ($msg) = @_;
    my $v = Mail::DKIM2::Verifier->new(PubkeyCallback => DKIM2TestKeys::pubkey_callback());
    $v->skip_timestamp_check(1);
    $v->PRINT($msg); $v->CLOSE;
    return ($v->result, $v->details);
}

# A field of exactly $n octets, name to the end of its last line, folded
# every 70 octets (folds count).
sub field {
    my ($n) = @_;
    my $f = 'Keywords: ';
    while (length($f) < $n) {
        my $line = 'x' x 68;
        $f .= length($f) + 3 + 68 <= $n ? "\r\n $line" : 'x' x ($n - length $f);
    }
    die length($f) unless length($f) == $n;
    return "$f\r\n";
}

my $head = "From: a\@test1.dkim2.com\r\nTo: b\@test2.dkim2.com\r\nSubject: hi\r\n";

{
    my $ok = signed($head . field(65536) . "\r\nbody\r\n");
    is((verify($ok))[0], 'pass', 'a 65536-octet field: signed and verified');

    my @r = signed($head . field(65537) . "\r\nbody\r\n");
    is_deeply(\@r, ['fail', 'header field too long'], 'a 65537-octet field: the signer refuses');

    (my $long = $ok) =~ s/^(Subject: hi\r\n)/$1 . field(65537)/me or die;
    is_deeply([verify($long)], ['permerror', $LONG], 'verifier: one octet over is a PERMERROR');

    (my $unfolded = $ok) =~ s/^(Subject: hi\r\n)/$1X-Big: @{['y' x 70000]}\r\n/m or die;
    is_deeply([verify($unfolded)], ['permerror', $LONG], 'verifier: an unfolded X- field counts too');

    (my $both = $long) =~ s/^(Subject: hi\r\n)/${1}NoColonHere\r\n/m or die;
    is_deeply([verify($both)], ['permerror', 'PERMERROR: malformed header field'],
              'verifier: malformed comes first');

    is((verify("From: a\@x\r\n" . field(70000) . "\r\nbody\r\n"))[0], 'none',
       'no DKIM2 fields: none');
}

# A message held as characters is hashed as the octets they stand for, one
# each (0.34): the limit counts them the same way, however Perl holds them.
{
    my $f = "Comments: " . ("\x{e9}" x 65526) . "\r\n";    # 65536 octets
    utf8::upgrade(my $at = $head . $f . "\r\nbody\r\n");
    my $v = Mail::DKIM2::Signer->new(Domain => 'test1.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
        MailFrom => 'a@test1.dkim2.com', RcptTo => ['b@test2.dkim2.com']);
    my $mi = Mail::DKIM2::MessageInstance->calculate($at);
    $v->PRINT($mi->as_header . "\r\n" . $at); $v->CLOSE;
    is($v->result, 'signed', 'characters at the limit: signed');
    (my $over = $at) =~ s/Comments: /Comments: \x{e9}/;
    my @r = signed($over);
    is_deeply(\@r, ['fail', 'header field too long'], 'characters one over: refused');
}

# MAX_RECIPIENTS: 100 addresses in one rt=, at most.
{
    my $raw = "$head\r\nbody\r\n";
    my $mi  = Mail::DKIM2::MessageInstance->calculate($raw);
    my $msg = $mi->as_header . "\r\n$raw";
    my @rcpt = map { "r$_\@test2.dkim2.com" } 1 .. 101;
    my $mk = sub { Mail::DKIM2::Signer->new(Domain => 'test1.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
        MailFrom => 'a@test1.dkim2.com', Timestamp => 1740000000, RcptTo => $_[0]) };

    my $s100 = $mk->([ @rcpt[0 .. 99] ]);
    $s100->PRINT($msg); $s100->CLOSE;
    is($s100->result, 'signed', '100 recipients: signed');
    (my $sig = $s100->as_string) =~ s/\r?\n\z//;
    is((verify("$sig\r\n$msg"))[0], 'pass', '  ... and verified');

    my $s101 = $mk->(\@rcpt);
    $s101->PRINT($msg); $s101->CLOSE;
    is_deeply([$s101->result, $s101->details], ['fail', 'more than 100 recipients'],
              '101 recipients: the signer refuses');
    ok(!eval { $s100->sign_for_recipient(\@rcpt); 1 }, 'sign_for_recipient with 101 croaks');
    like($@, qr/\Asign_for_recipient: more than 100 recipients/, '  ... saying why');
    ok(eval { $s100->sign_for_recipient('c@test2.dkim2.com'); 1 }, '  ... and the next recipient still signs');

    # A verifier's view of 101: rt= rewritten after signing (the limit comes
    # before any key is fetched, so the broken signature never matters).
    my $rt101 = join ',', map { MIME::Base64::encode_base64("<$_>", '') } @rcpt;
    (my $bad = $sig) =~ s/\brt=[^;]*;/rt=$rt101;/ or die;
    is_deeply([verify("$bad\r\n$msg")],
              ['permerror', 'PERMERROR: DKIM2-Signature i=1 has more than 100 recipients'],
              'verifier: 101 rt= addresses is a PERMERROR');

    # Where the limit sits: after every syntax error, the tag checks and
    # the exploded flag; before the duplicate Selector and the item limit.
    my $p = 'PERMERROR: DKIM2-Signature i=1 ';
    my %order = (
        'an s= value that is not base64' => [ sub { s/(s=sel1:rsa-sha256:)[^;]*;/$1!!!!;/ }, 'syntax error' ],
        'the exploded flag on i=1'       => [ sub { s/; m=1;/; m=1; f=exploded;/ }, 'has an exploded flag' ],
        'a duplicate Selector'           => [ sub { s/(s=)(sel1:rsa-sha256:[^;]*);/$1$2,$2;/ }, 'has more than 100 recipients' ],
        'nine s= items'                  => [ sub { s/(s=)/$1 . join('', map { "x$_:x-alg:AAAA," } 1 .. 8)/e }, 'has more than 100 recipients' ],
    );
    for my $what (sort keys %order) {
        my ($edit, $want) = @{ $order{$what} };
        local $_ = $bad;
        $edit->() or die $what;
        is_deeply([verify("$_\r\n$msg")], ['permerror', $p . $want], "101 rt= and $what: $want");
    }
}

# The Signer's own field: one absurd address makes it longer than 64 KB.
{
    my $raw = "$head\r\nbody\r\n";
    my $mi  = Mail::DKIM2::MessageInstance->calculate($raw);
    my $s = Mail::DKIM2::Signer->new(Domain => 'test1.dkim2.com', Selector => 'sel1',
        Key => DKIM2TestKeys::private_key('test1.dkim2.com', 'sel1'),
        MailFrom => 'a@test1.dkim2.com', RcptTo => [ ('l' x 50000) . '@test2.dkim2.com' ]);
    $s->PRINT($mi->as_header . "\r\n$raw"); $s->CLOSE;
    is_deeply([$s->result, $s->details], ['fail', 'DKIM2-Signature would be longer than 65536 octets'],
              'a DKIM2-Signature over 64 KB: refused at CLOSE');
    ok(!eval { $s->as_string; 1 }, '  ... and as_string croaks');
}

# --- the generator --------------------------------------------------
{
    my $prev_raw = "$head\r\n" . join('', map { "line $_ " . ('z' x 90) . "\r\n" } 1 .. 900);
    my $prev = signed($prev_raw);
    (my $cur = $prev) =~ s/\r\n\r\n.*\z/\r\n\r\nall new\r\n/s;
    my $mi = Mail::DKIM2::MessageInstance->calculate($cur, $prev);
    ok($mi->unrecoverable, 'a body Recipe over 64 KB becomes the null Recipe');
    cmp_ok(length $mi->as_header, '<=', MAX_FIELD_LENGTH, '  ... and the field fits');

    (my $small = $prev) =~ s/line 1 /line one /;
    my $mi2 = Mail::DKIM2::MessageInstance->calculate($small, $prev);
    ok(!$mi2->unrecoverable, 'a small change keeps its diff Recipe');
}
{
    # Header Recipes alone over 64 KB: 80 removed fields of 1 KB each.
    my $prev = signed($head . join('', map { "Comments: $_ " . ('c' x 1000) . "\r\n" } 1 .. 80)
                      . "\r\nbody\r\n");
    (my $cur = $prev) =~ s/^Comments: [^\r\n]*\r\n//mg;
    my $mi = eval { Mail::DKIM2::MessageInstance->calculate($cur, $prev) };
    like($@, qr/\AMessage-Instance would be longer than 65536 octets\n\z/,
         'header Recipes over 64 KB: calculate dies');
}

done_testing;

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use DKIM2TestKeys;
use MIME::Base64 qw(encode_base64 decode_base64);
use Crypt::PK::ECC;
use Mail::DKIM2;
use Mail::DKIM2::Common qw(fold_header parse_dkim_key_record signature_algorithm
                           signature_algorithm_for_key load_private_key
                           load_private_key_data);

# -11 section 3.4, DKIMKEYS -04 sections 4.2 and 4.3: nistp384-sha384 is
# ECDSA on P-384 over the SHA-384 of the signing input, the signature the 96
# octets r || s; a k=nistp384 key is the 97-octet uncompressed point.

my $DOMAIN = 'test1.dkim2.com';
my $pem    = DKIM2TestKeys::keys_dir() . "/nistp384._domainkey.$DOMAIN.pem";
my $record = DKIM2TestKeys::dns_txt($DOMAIN, 'nistp384');
my $key    = load_private_key($pem);
my $point  = $key->export_key_raw('public');

sub rec {
    my ($k, $octets) = @_;
    my ($got, $err) = parse_dkim_key_record("v=DKIM1; k=$k; p=" . encode_base64($octets, ''));
    return $err // ref $got;
}

subtest 'the key record' => sub {
    is(rec(nistp384 => $point), 'Crypt::PK::ECC', 'the 97-octet point');
    my ($pub) = parse_dkim_key_record($record);
    is(ref $pub, 'Crypt::PK::ECC', 'the shared dns.json record');
    is(rec(nistp384 => substr($point, 0, 96)), 'is malformed', '96 octets');
    is(rec(nistp384 => $point . "\0"), 'is malformed', '98 octets');
    is(rec(nistp384 => $key->export_key_raw('public_compressed')), 'is malformed',
        'the compressed point');
    is(rec(nistp384 => "\x02" . substr($point, 1)), 'is malformed',
        '97 octets, first not 0x04');
    my $off = $point;
    substr($off, 96, 1) = chr(ord(substr($off, 96, 1)) ^ 1);
    is(rec(nistp384 => $off), 'is malformed', 'a point not on the curve');
    is(rec(nistp384 => "\x04" . ("\0" x 96)), 'is malformed', 'all zero coordinates');
    is(rec(nistp384 => $key->export_key_der('public')), 'is malformed',
        'a SubjectPublicKeyInfo');
    is(rec(rsa => $point), 'is malformed', 'the point under k=rsa');
};

subtest 'the registry' => sub {
    is(signature_algorithm('nistp384-sha384')->{key_class}, 'Crypt::PK::ECC', 'nistp384-sha384');
    is(signature_algorithm_for_key($key), 'nistp384-sha384', 'a P-384 key');
    my $p256 = Crypt::PK::ECC->new;
    $p256->generate_key('secp256r1');
    is(signature_algorithm_for_key($p256), undef, 'a P-256 key signs with nothing we implement');
    my $text = do { open my $fh, '<', $pem or die $!; local $/; <$fh> };
    is(ref load_private_key_data($text), 'Crypt::PK::ECC', 'load_private_key_data reads the PEM');
    (my $bare = $text) =~ s/-----[^\n]+-----//g;
    is(ref load_private_key_data($bare), 'Crypt::PK::ECC', 'and bare base64');
};

my $message = "From: a\@$DOMAIN\r\nSubject: x\r\n\r\nbody\r\n";
$message = fold_header('Message-Instance: '
    . Mail::DKIM2::MessageInstance->calculate($message)->as_string) . "\r\n" . $message;

sub signer {
    return Mail::DKIM2::Signer->new(
        Domain => $DOMAIN, Selector => 'nistp384',
        MailFrom => "<a\@$DOMAIN>", RcptTo => ['<b@example.net>'], @_);
}

sub verify {
    my ($raw, @opts) = @_;
    return Mail::DKIM2::Verifier->new(@opts)->load($raw);
}

subtest 'sign and verify' => sub {
    my $s = signer(KeyFile => $pem)->load($message);
    is($s->result, 'signed', 'a P-384 key signs with no Algorithm given');
    is($s->signature->algorithm, 'nistp384-sha384', 'as nistp384-sha384');
    is(length decode_base64($s->signature->signature_value(0)), 96, 'a 96-octet signature');
    my $raw = $s->as_string . "\r\n" . $message;

    is(verify($raw, Resolver => DKIM2TestKeys::resolver())->result_detail =~ s/ .*//r,
        'pass', 'verifies with the key record from DNS');
    is(verify($raw, PubkeyCallback => DKIM2TestKeys::pubkey_callback())->result,
        'pass', 'and with a PubkeyCallback');

    (my $other = $raw) =~ s/^Subject: x/Subject: y/m;
    is(verify($other, Resolver => DKIM2TestKeys::resolver())->result, 'fail',
        'a changed message fails');

    my $der = encode_base64($key->sign_message($message, 'SHA384'), '');
    my $v = verify(_with_signature($raw, $s, $der), Resolver => DKIM2TestKeys::resolver());
    is($v->details, 'FAIL: DKIM2-Signature i=1 selector nistp384 incorrect signature',
        'an ASN.1 DER signature is not the 96 octets');

    my $p256 = Crypt::PK::ECC->new;
    $p256->generate_key('secp256r1');
    $v = verify($raw, PubkeyCallback => sub { $p256 });
    is($v->details, 'PERMERROR: DKIM2-Signature i=1 public key nistp384 algorithm mismatch',
        'a P-256 key from a PubkeyCallback is the wrong key type');

    ok(!eval { signer(Key => $p256); 1 }, 'the Signer croaks for a P-256 key');
    ok(!eval { signer(KeyFile => $pem, Algorithm => 'rsa-sha256'); 1 },
        'and for rsa-sha256 with a P-384 key');
};

# $raw with the s= value of $signer's signature replaced by $value.
sub _with_signature {
    my ($raw, $signer, $value) = @_;
    my $old = $signer->signature->signature_value(0);
    my ($field, $rest) = $raw =~ /\A(DKIM2-Signature:.*?\r\n)(?=\S)(.*)\z/s;
    $field =~ s/\r\n(?=[ \t])//g;
    $field =~ s/[ \t]+//g;
    $field =~ s/\Q$old\E/$value/ or die 'signature value not found';
    return $field . $rest;
}

done_testing;

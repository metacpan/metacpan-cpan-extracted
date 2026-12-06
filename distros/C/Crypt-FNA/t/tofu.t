use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use lib 't/lib';
use FNATest qw(require_backend make_identities);
use Crypt::FNA 0.73;

require_backend();
my $root = tempdir(CLEANUP => 1);
make_identities($root);
my %a = (private_key => "$root/alice.pem", passphrase => 'test only passphrase');
my %b = (private_key => "$root/bob.pem");
my %c = (private_key => "$root/other.pem");
my $ha = Crypt::FNA->identity_hello('A', \%a);
my $hb = Crypt::FNA->identity_hello('B', \%b);
my $other = Crypt::FNA->identity_hello('B', \%c);
my $id = 'vm-test';
my ($calls_a, $calls_b) = (0, 0);
my $pin = sha256_hex($id) . '.pin';
my %alice = (%a, tofu => {
    directory => "$root/pins-a", peer_id => $id, peer_hello => $hb,
    accept_first => sub { ++$calls_a; return 1 },
});
my %bob = (%b, directions => 21, tofu => {
    directory => "$root/pins-b", peer_id => $id, peer_hello => $ha,
    accept_first => sub { ++$calls_b; return 1 },
});
sub rejects {
    my ($name, $re, $code) = @_;
    my $ok = eval { $code->(); 1 };
    ok(!$ok && $@ =~ $re, $name) or diag($@ || 'unexpected success');
}
sub changed_last { my $s = shift; substr($s,-1,1) ^= "\x01"; return $s }
sub der_from_pem {
    my ($path) = @_;
    open my $out, '-|', 'openssl', 'pkey', '-pubin', '-in', $path, '-outform', 'DER' or die $!;
    binmode $out;
    local $/;
    my $der = <$out>;
    close $out or die 'DER export';
    return $der;
}
is(length($hb), 1957, 'fixed length identity announcement');
is(Crypt::FNA->identity_fingerprint($hb), 'SHA256:'.sha256_hex(der_from_pem("$root/bob.pub")),
    'fingerprint matches OpenSSL canonical DER SPKI');
is(Crypt::FNA->identity_hello('B',\%b), $hb, 'public announcement stable across connections');
rejects('invalid role', qr/expects A or B/, sub { Crypt::FNA->identity_hello('C',\%a) });
rejects('wrong algorithm in local hello', qr/ML-DSA-65/, sub {
    system('openssl','genpkey','-algorithm','Ed25519','-out',"$root/ed.pem") == 0 or die 'genpkey';
    Crypt::FNA->identity_hello('B', {private_key => "$root/ed.pem"});
});
rejects('invalid fingerprint input', qr/Invalid identity hello/, sub { Crypt::FNA->identity_fingerprint($hb."\0") });
for my $bad (substr($ha,0,-1), $ha."x", $hb) {
    rejects('wrong announcement length or role', qr/Invalid handshake/, sub {
        Crypt::FNA->start_exchange({%bob, tofu=>{%{$bob{tofu}}, peer_hello=>$bad}});
    });
}
rejects('a peer cannot enroll the local key', qr/distinct/, sub {
    Crypt::FNA->start_exchange({%bob, tofu=>{%{$bob{tofu}}, peer_hello=>Crypt::FNA->identity_hello('A',\%b)}});
});
rejects('ambiguous policies', qr/exactly one trust policy/, sub {
    Crypt::FNA->start_exchange({%bob, peer_public_key=>"$root/alice.pub"});
});
rejects('contact IDs are local and cannot traverse directories', qr/Invalid local TOFU peer_id/, sub {
    Crypt::FNA->start_exchange({%bob, tofu=>{%{$bob{tofu}}, peer_id=>'../somewhere'}});
});
my ($bs, $offer) = Crypt::FNA->start_exchange(\%bob);
rejects('bad signed offer never prompts', qr/signature/, sub { Crypt::FNA->answer_exchange(changed_last($offer),\%alice) });
rejects('public announcements are bound to the signed exchange', qr/signature/, sub {
    Crypt::FNA->answer_exchange($offer,{%alice, tofu=>{%{$alice{tofu}}, peer_hello=>$other}});
});
rejects('TOFU offer cannot be used with a different trust policy', qr/signature/, sub {
    Crypt::FNA->answer_exchange($offer,{%a, peer_public_key=>"$root/bob.pub"});
});
my (undef, $v2_offer) = Crypt::FNA->start_exchange({%b, record_profile=>'fixed', peer_public_key=>"$root/alice.pub"});
rejects('no downgrade from TOFU to v2', qr/Invalid handshake/, sub { Crypt::FNA->answer_exchange($v2_offer,\%alice) });
is($calls_a, 0, 'unverified offers never reach the trust callback');
rejects('missing first-contact approval fails closed', qr/First contact not accepted/, sub {
    Crypt::FNA->answer_exchange($offer,{%alice, tofu=>{%{$alice{tofu}}, accept_first=>undef}});
});
rejects('explicit refusal fails closed', qr/First contact not accepted/, sub {
    Crypt::FNA->answer_exchange($offer,{%alice, tofu=>{%{$alice{tofu}}, accept_first=>sub { 0 }}});
});
my ($as, $reply) = Crypt::FNA->answer_exchange($offer,\%alice);
is($calls_a, 1, 'Alice was asked once after a signed offer');
ok(!-e "$root/pins-a/$pin", 'interrupted handshake does not enroll Bob');
rejects('reply tampering never prompts Bob', qr/signature/, sub { Crypt::FNA->finish_exchange($bs,changed_last($reply)) });
is($calls_b, 0, 'unsigned or invalid replies never reach the trust callback');
my ($b_session,$final) = Crypt::FNA->finish_exchange($bs,$reply);
is($calls_b, 1, 'Bob asked once after authenticating the reply');
ok(-f "$root/pins-b/$pin", 'Bob persisted the confirmed identity');
rejects('bad final does not enroll initiator', qr/key confirmation/, sub { Crypt::FNA->confirm_exchange($as,changed_last($final)) });
ok(!-e "$root/pins-a/$pin",'no responder pin after failed confirmation');
my $a_session = Crypt::FNA->confirm_exchange($as,$final);
ok(-f "$root/pins-a/$pin", 'Alice persisted Bob after final confirmation');
is((stat("$root/pins-a/$pin"))[2] & 0777, 0600, 'pin mode 0600');
is((stat("$root/pins-a"))[2] & 0777, 0700, 'store mode 0700');
is($a_session->open_message($b_session->seal_message('ciao')), 'ciao', 'TOFU session Bob to Alice');
is($b_session->open_message($a_session->seal_message('ciao')), 'ciao', 'TOFU session Alice to Bob');
my ($bs2,$o2) = Crypt::FNA->start_exchange(\%bob);
my ($as2,$r2) = Crypt::FNA->answer_exchange($o2,\%alice);
my ($b2,$f2) = Crypt::FNA->finish_exchange($bs2,$r2);
my $a2 = Crypt::FNA->confirm_exchange($as2,$f2);
is_deeply([$calls_a,$calls_b],[1,1],'returning peers skip both prompts');
rejects('fresh session has independent record keys',qr/authentication/,sub { $a2->open_message($b_session->seal_message('ciao')) });
rejects('changed Alice key rejected at Bob', qr/TOFU key changed/, sub {
    Crypt::FNA->start_exchange({%bob, tofu=>{%{$bob{tofu}}, peer_hello=>Crypt::FNA->identity_hello('A',\%c)}});
});
rejects('changed Bob key rejected at Alice', qr/TOFU key changed/, sub {
    Crypt::FNA->answer_exchange($offer,{%alice, tofu=>{%{$alice{tofu}},peer_hello=>$other}});
});
is_deeply([$calls_a,$calls_b],[1,1],'changed keys do not offer re-enrollment');
rejects('0.72 provisioned pin constrains first use',qr/configured public PEM/,sub {
    Crypt::FNA->start_exchange({%bob, tofu=>{%{$bob{tofu}},directory=>"$root/unused",expected_public_key=>"$root/other.pub"}});
});
my $migration_prompts = 0;
my %migrate = (%bob, tofu=>{%{$bob{tofu}}, directory=>"$root/migrated", expected_public_key=>"$root/alice.pub",
                             accept_first=>sub { ++$migration_prompts; return 1 }});
my ($bm,$om) = Crypt::FNA->start_exchange(\%migrate);
my ($am,$rm) = Crypt::FNA->answer_exchange($om,\%alice);
my (undef,$fm) = Crypt::FNA->finish_exchange($bm,$rm);
ok(-f "$root/migrated/$pin" && Crypt::FNA->confirm_exchange($am,$fm), 'verified PEM can constrain a new contact');
is($migration_prompts, 1, 'mapping a known PEM to a new contact still needs approval');

# Two conversations observed the same initially empty local contact. Both
# were explicitly approved; the first completed handshake owns the pin.
my $race = "$root/race";
my %a_first = (%alice, tofu=>{%{$alice{tofu}},directory=>$race});
my %a_other = (%a_first,tofu=>{%{$a_first{tofu}},peer_hello=>$other});
my %other_bob = (%bob,%c,tofu=>{%{$bob{tofu}},directory=>"$root/other-sender"});
my ($p1,$o1) = Crypt::FNA->start_exchange(\%bob);
my ($p2,$oc) = Crypt::FNA->start_exchange(\%other_bob);
my ($pa,$ra) = Crypt::FNA->answer_exchange($o1,\%a_first);
my ($pc,$rc) = Crypt::FNA->answer_exchange($oc,\%a_other);
my (undef,$fa) = Crypt::FNA->finish_exchange($p1,$ra);
my (undef,$fc) = Crypt::FNA->finish_exchange($p2,$rc);
ok(Crypt::FNA->confirm_exchange($pa,$fa), 'first complete enrollment succeeds');
rejects('concurrent competing key cannot replace first pin',qr/TOFU key changed/,sub { Crypt::FNA->confirm_exchange($pc,$fc) });
open my $bad, '>', "$race/$pin" or die $!;
print {$bad} "truncated\n"; close $bad or die $!;
rejects('malformed pin fails closed',qr/Malformed TOFU pin/,sub { Crypt::FNA->answer_exchange($offer,\%a_first) });
unlink "$race/$pin" or die $!;
symlink "$root/absent", "$race/$pin" or die $!;
rejects('dangling symlink fails closed',qr/Cannot read saved TOFU pin/,sub { Crypt::FNA->answer_exchange($offer,\%a_first) });
chmod 0777, $race or die $!;
rejects('insecure trust directory fails closed',qr/private TOFU directory/,sub { Crypt::FNA->answer_exchange($offer,\%a_first) });
done_testing();

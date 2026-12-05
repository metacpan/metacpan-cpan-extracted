use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use lib 't/lib';
use FNATest qw(require_backend make_identities);
use Crypt::FNA;

require_backend();
my $dir = tempdir(CLEANUP=>1);
make_identities($dir);
my %bob = (private_key=>"$dir/bob.pem",peer_public_key=>"$dir/alice.pub");
my %alice = (private_key=>"$dir/alice.pem",peer_public_key=>"$dir/bob.pub",passphrase=>'test only passphrase');
sub altered {
    my ($data,$where) = @_;
    substr($data,$where,1,chr(ord(substr($data,$where,1)) ^ 1));
    return $data;
}
sub rejects {
    my ($operation,$pattern,$name)=@_;
    my $ok = eval { $operation->(); 1 };
    ok(!$ok && $@ =~ $pattern,$name) or diag("exception: $@");
}

my ($sb,$offer)=Crypt::FNA->start_exchange({%bob,directions=>4});
is(length($offer),4531,'PQC offer size');
is(substr($offer,0,5),'FNA2B','protocol v2 offer');
is(ord(substr($offer,5,1)),4,'chosen count actually travels');
rejects(sub { Crypt::FNA->answer_exchange('FNA1B'.substr($offer,5),\%alice) },qr/Invalid handshake/,'no v1 fallback');
rejects(sub { Crypt::FNA->start_exchange({%bob,peer_public_key=>"$dir/bob.pub"}) },qr/distinct/,'distinct identity keys required');
rejects(sub { Crypt::FNA->answer_exchange($offer,{%alice,passphrase=>'incorrect'}) },qr/OpenSSL/,'wrong key passphrase rejected');
system('openssl','genpkey','-algorithm','Ed25519','-out',"$dir/old.pem")==0 or die 'genpkey';
system('openssl','pkey','-in',"$dir/old.pem",'-pubout','-out',"$dir/old.pub")==0 or die 'pkey';
rejects(sub { Crypt::FNA->start_exchange({%bob, private_key=>"$dir/old.pem"}) },qr/ML-DSA-65/,'reject Ed25519 private identity');
rejects(sub { Crypt::FNA->start_exchange({%bob, peer_public_key=>"$dir/old.pub"}) },qr/ML-DSA-65/,'reject Ed25519 pinned identity');
rejects(sub { Crypt::FNA->start_exchange({%bob,directions=>3}) },qr/directions/,'reject count outside profile');
rejects(sub { Crypt::FNA->answer_exchange($offer,{%alice,peer_public_key=>"$dir/other.pub"}) },qr/signature/,'trusted identity required');
rejects(sub { Crypt::FNA->answer_exchange(altered($offer,5),\%alice) },qr/signature/,'signed count');
rejects(sub { Crypt::FNA->answer_exchange(altered($offer,15),\%alice) },qr/signature/,'signed Bob salt');
rejects(sub { Crypt::FNA->answer_exchange(altered($offer,50),\%alice) },qr/signature/,'signed KEM public key');
rejects(sub { Crypt::FNA->answer_exchange(altered($offer,-1),\%alice) },qr/signature/,'reject corrupted ML-DSA offer signature');
{
    # Exercise the provider's public-key canonicality check after a genuine
    # signature by the trusted test identity, independently of the wire parser.
    my $bad_body = substr($offer,0,38) . ("\xff" x 1184);
    my $signature = Crypt::FNA::Exchange::_sign($bob{private_key},"\n",
        $sb->{prefix} . "offer\0" . $bad_body);
    rejects(sub { Crypt::FNA->answer_exchange($bad_body.$signature,\%alice) },qr/OpenSSL/,'reject signed noncanonical ML-KEM public key');
}
rejects(sub { Crypt::FNA->answer_exchange($offer."x",\%alice) },qr/Invalid handshake/,'reject trailing offer byte');
my ($sa,$answer)=Crypt::FNA->answer_exchange($offer,\%alice);
is(length($answer),4466,'PQC reply size');
is(substr($answer,0,5),'FNA2A','protocol v2 answer');
rejects(sub { Crypt::FNA->finish_exchange($sb,'FNA1A'.substr($answer,5)) },qr/Invalid handshake/,'reject v1 answer header');
rejects(sub { Crypt::FNA->finish_exchange($sb,substr($answer,0,-1)) },qr/Invalid handshake/,'reject truncated answer');
rejects(sub { Crypt::FNA->finish_exchange($sb,altered($answer,37)) },qr/signature/,'signed capsule');
rejects(sub { Crypt::FNA->finish_exchange($sb,altered($answer,1130)) },qr/signature/,'reject corrupted ML-DSA answer signature');
rejects(sub { Crypt::FNA->finish_exchange($sb,altered($answer,10)) },qr/signature/,'signed Alice salt');
rejects(sub { Crypt::FNA->finish_exchange($sb,altered($answer,-1)) },qr/signature/,'Alice signs her key confirmation');
my ($b,$final)=Crypt::FNA->finish_exchange($sb,$answer);
is(length($final),37,'final size');
is(substr($final,0,5),'FNA2F','protocol v2 final');
rejects(sub { Crypt::FNA->confirm_exchange($sa,'FNA1F'.substr($final,5)) },qr/Invalid handshake/,'reject v1 final');
rejects(sub { Crypt::FNA->finish_exchange($sb,$answer) },qr/consumed/,'Bob state consumed exactly once');
rejects(sub { Crypt::FNA->confirm_exchange($sa,altered($final,-1)) },qr/confirmation/,'explicit Bob key confirmation');
my $a=Crypt::FNA->confirm_exchange($sa,$final);
rejects(sub { Crypt::FNA->confirm_exchange($sa,$final) },qr/consumed/,'Alice state consumed exactly once');
is($a->direction_count,4,'Alice accepted Bob count');
is_deeply($b->{angles},$a->{angles},'actual FNA directions identical');
my %distinct=map {$_=>1} @{$a->{angles}};
is(scalar(keys %distinct),4,'distinct angles');
my $m="FNA\0\xFD\xFE\xFF";
my $p=$b->seal_message($m);
is($a->open_message($p),$m,'geometric binary decryption');
my $p2=$b->seal_message($m);
isnt(substr($p,5,-64),substr($p2,5,-64),'fresh FNA salt changes actual coordinates');
my @coordinates=split(/\n/,substr($p,5,-64));
is(scalar @coordinates,2*(length($m)+16),'actual sixteen-byte prefix on the curve');
is($a->open_message($b->seal_message('')),'','salted empty message');
is($b->open_message($a->seal_message($m)),$m,'Alice to Bob');
{
    local $/;
    local $\ = '#';
    my $packet = $a->seal_message($m);
    is($b->open_message($packet),$m,'record framing independent of caller IO separators');
}
rejects(sub { $b->open_message($p) },qr/authentication/,'reject reflected payload');
rejects(sub { $a->open_message(altered($p,7)) },qr/authentication/,'reject changed geometry');
rejects(sub { $a->open_message(altered($p,-1)) },qr/authentication/,'reject changed MAC');
{
    no warnings 'redefine';
    my $recover = \&Crypt::FNA::Exchange::Geometry::_recover;
    my $calls = 0;
    local *Crypt::FNA::Exchange::Geometry::_recover = sub {
        return undef if ++$calls == 1;
        return $recover->(@_);
    };
    my $retried = $b->seal_message($m);
    ok($calls >= 2,'ambiguous path is retried');
    is($a->open_message($retried),$m,'retry yields the original message');
}
{
    no warnings 'redefine';
    my $calls = 0;
    local *Crypt::FNA::Exchange::Geometry::_recover = sub { ++$calls; return undef };
    rejects(sub { $b->seal_message($m) },qr/unambiguous record/,'ambiguous geometry cannot emit a record');
    is($calls,8,'geometry retries are bounded');
}
{
    no warnings 'redefine';
    my $recover = \&Crypt::FNA::Exchange::Geometry::_recover;
    local *Crypt::FNA::Exchange::Geometry::_recover = sub { return altered($recover->(@_),-1) };
    rejects(sub { $a->open_message($p) },qr/Incompatible FNA plaintext/,'reject a divergent numerical reconstruction');
}
rejects(sub { $b->seal_message(chr(0x20ac)) },qr/octets/,'wire interface requires bytes');
my $all=pack('C*',0..255);
is($a->open_message($b->seal_message($all)),$all,'complete byte alphabet');
for my $count (16,32,undef) {
    my %opts=%bob;
    $opts{directions}=$count if defined $count;
    my ($bs,$o)=Crypt::FNA->start_exchange(\%opts);
    my ($as,$r)=Crypt::FNA->answer_exchange($o,\%alice);
    my ($bob2,$f)=Crypt::FNA->finish_exchange($bs,$r);
    my $alice2=Crypt::FNA->confirm_exchange($as,$f);
    my $n=$bob2->direction_count;
    ok(defined($count) ? $n==$count : $n>=4 && $n<=32,'requested or random count');
    isnt(substr($o,6,32),substr($offer,6,32),'fresh Bob handshake salt');
    isnt(substr($r,5,32),substr($answer,5,32),'fresh Alice handshake salt');
    isnt(substr($o,38,1184),substr($offer,38,1184),'fresh ephemeral ML-KEM public key');
    isnt(substr($r,37,1088),substr($answer,37,1088),'fresh ML-KEM capsule');
    is($alice2->open_message($bob2->seal_message($all)),$all,'binary message in new profile');
    rejects(sub { $alice2->open_message($p) },qr/authentication/,'reject previous session');
}
{
    my ($state,$o) = Crypt::FNA->start_exchange(\%bob);
    my ($pending,$r) = Crypt::FNA->answer_exchange($o,\%alice);
    my ($alt_pending,$alt_r) = Crypt::FNA->answer_exchange($o,\%alice);
    isnt(substr($r,37,1088),substr($alt_r,37,1088),'encapsulating twice to the same key makes different capsules');
    rejects(sub { Crypt::FNA->finish_exchange($state,$answer) },qr/signature/,'cannot splice a reply from another offer');
    my ($session,$f) = Crypt::FNA->finish_exchange($state,$r);
    rejects(sub { Crypt::FNA->confirm_exchange($alt_pending,$f) },qr/confirmation/,'confirmation is specific to the answer');
    ok(Crypt::FNA->confirm_exchange($pending,$f),'original signed session confirmed');
}
{
    my ($state,$o) = Crypt::FNA->start_exchange(\%bob);
    my ($pending,$r) = Crypt::FNA->answer_exchange($o,\%alice);
    my $body = altered(substr($r,0,1125),37);
    my $tag = substr($r,-32);
    my $t = Crypt::FNA::Exchange::_transcript($state->{prefix},$o,$body);
    my $signature = Crypt::FNA::Exchange::_sign($alice{private_key},$alice{passphrase}."\n",
        Crypt::FNA::Exchange::DOMAIN . "answer\0" . $t . $tag);
    rejects(sub { Crypt::FNA->finish_exchange($state,$body.$signature.$tag) },qr/key confirmation/,'valid signature with inconsistent capsule fails key confirmation');
    rejects(sub { Crypt::FNA->finish_exchange($state,$r) },qr/consumed/,'one authenticated decapsulation per ephemeral key, including failed confirmation');
}
done_testing();

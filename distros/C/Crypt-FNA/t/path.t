use strict;
use warnings;
use Test::More;
use Storable qw(dclone);
use Crypt::FNA 0.80;
use Crypt::FNA::Exchange::Path;

sub session {
    my ($send,$recv) = @_;
    return bless {count=>16, send_chain=>$send, recv_chain=>$recv,
        path=>Crypt::FNA::Exchange::Path->new}, 'Crypt::FNA::Session';
}
sub vertices {
    my $coords = substr($_[0],5,-64);
    return ($coords =~ tr/\n/\n/) / 2;
}
sub fails_unchanged {
    my ($session,$code,$re,$label) = @_;
    my $before = dclone($session);
    my $ok = eval { $code->(); 1 };
    ok(!$ok && $@ =~ $re,$label) or diag($@);
    is_deeply($session,$before,"$label preserves state");
}

my $ka = pack('C*',0..31);
my $kb = pack('C*',32..63);
my $alice = session($ka,$kb);
my $bob   = session($kb,$ka);
my (undef,$seed,$next_key) = $alice->_record_keys('send');
my $angles = $alice->_record_angles($seed,"FNM3\0");
is_deeply([map {int($_*100 + 0.5)} @$angles],
    [16832,22921,22550,5627,5987,18280,16396,11034,33116,3400,11713,11763,30175,31268,24503,29336],
    'independent hundredth-degree vector');
is(unpack('H*',$next_key),'d60f6e10732cb6d239914d9096fdc2b7c03e29f622d8fbc9bf8beab5e034deb3',
    'independent v5 chain vector');

my $plain = "payload\x00|64||\xff";
{
    no warnings 'redefine';
    my @lengths = (16,64,17,33);
    local *Crypt::FNA::Exchange::Path::_length_except = sub {
        die 'unexpected length draw' unless @lengths;
        return shift @lengths;
    };
    local *Crypt::FNA::Exchange::_random_bytes = sub { return pack('C*',0 .. $_[0]-1) };
    my $first = $alice->seal_message($plain);
    is(vertices($first),16+1+16+length($plain)+3,'one vertex per salt, size, magic, payload and trailer byte');
    my $octets = pack('C*',0..15) . chr(16) . pack('C*',0..15) . $plain . '|64';
    my $end = 0;
    $end += $_+5 for unpack('C*',$octets);
    is($alice->{path}{send}[0],$end,'absolute endpoint includes the encrypted length trailer');
    is($bob->open_message($first),$plain,'embedded pipes, NUL and 0xff survive framing');
    is($bob->{path}{requested},64,'Alice announced 64 for Bob');
    is_deeply($alice->{path}{send},$bob->{path}{recv},'both peers have the same endpoint');
    is_deeply($bob->{path}{send},[0,512,512],'reverse path has its own origin');
    {
        local *Crypt::FNA::Exchange::Path::Geometry::_recover = sub { undef };
        fails_unchanged($bob,sub { $bob->seal_message($plain) },qr/unambiguous record/,
            'failed sealing keeps the requested length, keys and cursor');
    }
    # The failed seal drew a trailer but consumed no session state.
    unshift @lengths,17;
    my $reply = $bob->seal_message($plain);
    is(vertices($reply),16+1+64+length($plain)+3,'Bob used exactly 64 magic bytes in his reply');
    my $damaged = $reply;
    substr($damaged,-1,1) ^= "\x01";
    fails_unchanged($alice,sub { $alice->open_message($damaged) },qr/authentication/,'bad tag');
    is($alice->open_message($reply),$plain,'valid reply still accepted');
    is($alice->{path}{requested},17,'Bob requested 17 bytes');
    my $again = $alice->seal_message($plain);
    is(vertices($again),16+1+17+length($plain)+3,'same payload, new vertex count on the same path');
    is($bob->open_message($again),$plain,'second leg recovers the same binary plaintext');
    fails_unchanged($bob,sub { $bob->open_message($again) },qr/authentication/,'duplicate');
    is_deeply($alice->{path}{send},$bob->{path}{recv},'second endpoint and index agree');
}

{
    # Reference walker starts at zero to build its complete angle table.
    # The path walker must produce identical coordinates when resuming at k.
    my $rho = @$angles;
    my $start = 24137;
    my ($x,$y) = (487.12345,533.89012);
    my $reference = Crypt::FNA::Session::_geometry($angles);
    $reference->set_starting_angle;
    my (undef,undef,$step) = $reference->init_geometry($rho);
    $step += 4;
    $reference->crypt_fract($rho,1,$step,512,512,$start,0);
    my @want = $reference->crypt_fract($rho,1,$step,$x,$y,291,$start);
    my $resumed = Crypt::FNA::Session::_geometry($angles,[$start,$x,$y]);
    $resumed->set_starting_angle;
    my @got = $resumed->crypt_fract($rho,1,$step,$x,$y,291,0);
    is_deeply([@got[0,1]],[@want[0,1]],'sparse walk agrees with independent full-cache FNA calculation');
    my $distant = Crypt::FNA::Session::_geometry($angles,[2**40,$x,$y]);
    $distant->set_starting_angle;
    $distant->crypt_fract($rho,1,$step,$x,$y,291,0);
    cmp_ok(scalar(keys %{$distant->{parents}}),'<',64,'far vertex uses only the parents needed for this record');
}

{
    no warnings 'redefine';
    local *Crypt::FNA::Exchange::_random_bytes = sub { return "\x01" x $_[0] };
    my $a = session($ka,$kb);
    my $b = session($kb,$ka);
    my $a1 = $a->seal_message('');
    my $b1 = $b->seal_message("x|16");
    my $a2 = $a->seal_message('');
    isnt(vertices($a1),vertices($a2),'two unprompted identical sends have different vertex counts');
    fails_unchanged($b,sub { $b->open_message($a2) },qr/authentication/,'out-of-order record');
    is($b->open_message($a1),'','empty payload received while reverse record in flight');
    is($b->open_message($a2),'','second empty payload');
    is($a->open_message($b1),"x|16",'crossed send keeps its own width');
    my $latest = $b->{path}{requested};
    my $b2 = $b->seal_message('ack');
    is(vertices($b2),3+20+$latest,'next send uses the most recently received request');
    is($a->open_message($b2),'ack','duplex cursors remain aligned');
    is_deeply($a->{path}{recv},$b->{path}{send},'reverse direction continued from its own last endpoint');
}

{
    my $path = $alice->{path};
    my $prefix = 'S' x 16 . chr(16) . 'M' x 16;
    for my $invalid ($prefix.'|99', $prefix.'|09', $prefix.';16',
                     $prefix.'|1x', substr($prefix,0,-1).'|16', 'S' x 16 . chr(65) . 'M' x 65 . '|16') {
        fails_unchanged($alice,sub { $path->received($invalid,0,0) },qr/magic envelope/,'malformed protected envelope');
    }
}
done_testing();

use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);

my $tmp = tempdir(CLEANUP=>1);
my ($santa,$guest) = ("$tmp/santa.sqlite","$tmp/guest.sqlite");

sub fetch {
    my ($machine,$query,%env) = @_;
    my $driver = "cgi-bin/$machine/ultimate/prg.cgi";
    local %ENV = (%ENV, REQUEST_METHOD=>'GET', SCRIPT_NAME=>"/$driver",
        QUERY_STRING=>$query, PATH_INFO=>'', HTTP_ACCEPT=>'application/octet-stream',
        HTTP_RANGE=>'', HTTP_X_PETSGI_LOADER=>'', CONTENT_LENGTH=>0,
        %env, PETSGI_SANTA_DB=>$santa, PETSGI_GUESTBOOK_DB=>$guest);
    open my $pipe,'-|',$^X,$driver or die "$driver: $!";
    binmode $pipe;
    my $raw = do { local $/; <$pipe> };
    close $pipe or die "failed CGI: $driver";
    my ($headers,$body)=split /\r\n\r\n/,$raw,2;
    my ($code)=$headers=~/^Status: (\d+)/m;
    my ($type)=$headers=~/^Content-Type: ([^\r\n]+)/mi;
    my ($length)=$headers=~/^Content-Length: (\d+)/mi;
    die "invalid CGI response for $driver?$query" unless defined $body && $code && $type
        && defined $length && ($ENV{REQUEST_METHOD} eq 'HEAD' ? !$body : length($body)==$length)
        && $headers=~/^Cache-Control: no-store\r?$/mi
        && $headers!~/^(?:Content-Encoding|Location):/mi;
    return ($code,$body,$type,$length);
}

# Parse the bytes independently of the compiler. Follow the BASIC links,
# check every literal and require the ten-entry resident SYS table ABI.
sub profile {
    my ($prg) = @_;
    die 'wrong address or size' if length($prg)>4096 || substr($prg,0,2) ne "\x01\x08";
    my ($pos,$last,$rows,$get)=(2,0,0,0);
    my %keys;
    while ($pos < length($prg)-2) {
        my ($next,$num)=unpack('vv',substr($prg,$pos,4));
        my $end=index($prg,"\0",$pos+4);
        die 'invalid link' unless $end>$pos+4 && $next==0x0801+$end-1 && $num>$last;
        my $line=substr($prg,$pos+4,$end-$pos-4);
        ($pos,$last)=($end+1,$num);
        if (!$get && $line =~ /\A\x99"([^"]*)"\z/) {
            my $s=$1;
            die 'first row must clear screen' if !$rows && $s !~ /^\x93/;
            $s =~ s/[\x05\x12\x92\x93\x99\x9e\x9f]//g;
            die 'bad PRINT row' if length($s)>39 || $s=~/[^\x20-\x5f]/ || ++$rows>23;
        } elsif (!$get && $line eq "\xa1K\$" && $num==500 && $rows) {
            $get=1;
        } elsif ($get && $line =~ /\A\x8bK\$\xb2"([A-Z0-9])"\xa7\x9e([0-9]{5})\z/) {
            my ($key,$slot)=($1,($2-16384)/3);
            die 'invalid jump' if exists $keys{$key} || $slot<0 || $slot>9 || int($slot)!=$slot;
            $keys{$key}=$slot;
        } elsif ($get && $line eq "\x89500" && substr($prg,$pos) eq "\0\0") {
            return \%keys;
        } else {
            die "invalid statement on BASIC line $num";
        }
    }
    die 'missing final GOTO';
}

my @titles = ('PETSGI PROGRAMS','HELLO FROM PERL!','SERVER STATUS','WHAT IS PETSGI?',
    'HOW DOES IT WORK?','WHY PERL?', "SANTA'S GOOD LIST",'CHRISTMAS GUESTBOOK');
for my $machine (qw(c64 c64u)) {
    subtest "$machine pages and navigation" => sub {
        my ($status,$html,$type)=fetch($machine,'',HTTP_ACCEPT=>'text/html',HTTP_HOST=>'untrusted.invalid');
        is_deeply [$status,$type],[200,'text/html'],'browser documentation';
        like $html,qr{href="/downloads/ultimate/PETSGI-UCI.PRG"},'launcher link';
        like $html,qr{href="/uci/$machine/prg\?p=0"},'menu PRG link';
        unlike $html,qr/untrusted/,'Host ignored';
        my (undef,$default)=fetch($machine,'');
        for my $page (0..7) {
            my ($code,$prg,$mime,$size)=fetch($machine,"p=$page",HTTP_ACCEPT=>'text/html');
            is_deeply [$code,$mime],[200,'application/octet-stream'],"binary page $page";
            is $prg,$default,'root defaults to menu' unless $page;
            my %want = $page ? (B=>0, R=>$page, Q=>8) : (1=>1,2=>2,3=>3,4=>6,5=>7,U=>9,Q=>8);
            $want{N}=$page+1 if $page==3 || $page==4;
            $want{P}=$page-1 if $page==4 || $page==5;
            is_deeply profile($prg),\%want,"safe BASIC and correct keys for page $page";
            like $prg,qr/\Q$titles[$page]\E/,"title $page";
            like $prg,($machine eq 'c64' ? qr{C64 / ULTIMATE II\+} : qr/C64 ULTIMATE/),'machine';
            like $prg,qr/POWERED BY PERL PETSGI/,'credit';
            like $prg,qr/\d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC/,'UTC clock' if $page==2;
            like $prg,qr/LIST UNAVAILABLE/,'missing DB has a way back' if $page>=6;
        }
        my ($code,$empty,undef,$n)=fetch($machine,'p=0',REQUEST_METHOD=>'HEAD');
        is_deeply [$code,$empty,$n],[200,'',length $default],'HEAD length';
    };
}
for my $bad ('p=8','p=9','p=01','p=-1','p=%31','p=1&p=2','p=2&name=OTHER','file=hello.prg') {
    is +(fetch('c64',$bad))[0],400,"reject $bad";
}
is +(fetch('c64','p=0',PATH_INFO=>'/extra'))[0],400,'no extra path';
is +(fetch('c64','p=0',HTTP_RANGE=>'bytes=0-20'))[0],400,'no partial programs';
is +(fetch('c64','p=6',REQUEST_METHOD=>'POST'))[0],405,'no writes';
ok !-e $santa && !-e $guest,'no implicit database creation';

subtest 'read-only shared data in PRINT literals' => sub {
    eval { require DBI; require DBD::SQLite; require DBD::SQLite::Constants;
        DBD::SQLite::Constants::SQLITE_OPEN_READONLY(); 1 }
        or plan skip_all=>'SQLite read-only support optional';
    require PETSGI::App::Santa;
    require PETSGI::App::Guestbook;
    my $s=PETSGI::App::Santa->new(db=>$santa);
    my $g=PETSGI::App::Guestbook->new(db=>$guest);
    $_->initialize for $s,$g;
    like +(fetch('c64','p=7'))[1],qr/NO ENTRIES YET/,'empty list';
    $s->{db}->do(q{INSERT INTO child (name,toy1,checks) VALUES ('BETH','KITE',1)});
    $g->{db}->do(q{INSERT INTO entry (alias,message1,nonce,digest) VALUES ('FIRST','OLD','a','a')});
    $g->{db}->do(q{INSERT INTO entry (alias,message1,message2,nonce,digest,platform,interface)
        VALUES (?,?,?,'b','b','c64','ultimate')},undef,'PIPER',"Hi\":SYS123\n\x12","Hello\x{2603}");
    for my $machine (qw(c64 c64u)) {
        my $letter=(fetch($machine,'p=6'))[1];
        my $card=(fetch($machine,'p=7'))[1];
        ok profile($letter) && profile($card),'both pass BASIC checks';
        like $letter,qr/BETH.*KITE.*CHECKS   1 OF 2/s,'latest Santa letter';
        like $card,qr/PIPER.*HI\?\?SYS123\?\?.*HELLO\?.*C64 \/ ULTIMATE II\+/s,
            'latest postcard with origin and printable text';
        unlike $card,qr/FIRST/,'latest only';
    }
    is $s->totals->{total},1,'no letter changes';
    is $g->listing(1)->{total},2,'no new signatures';
};
done_testing;

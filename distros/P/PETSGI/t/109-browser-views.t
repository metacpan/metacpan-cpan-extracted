use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
BEGIN {
    eval { require DBI; require DBD::SQLite; require DBD::SQLite::Constants; DBD::SQLite::Constants::SQLITE_OPEN_READONLY(); 1 }
        or plan skip_all=>'SQLite optional';
}
use PETSGI::App::Santa;
use PETSGI::App::Guestbook;
my $dir=tempdir(CLEANUP=>1);
my ($s,$g)=("$dir/santa.sqlite","$dir/guest.sqlite");
my $a=PETSGI::App::Santa->new(db=>$s);$a->initialize;$a->seed;
my $b=PETSGI::App::Guestbook->new(db=>$g);$b->initialize;
my $db=DBI->connect("dbi:SQLite:dbname=$g",'','',{RaiseError=>1});
$db->do('INSERT INTO entry(alias,message1,message2,nonce,digest) VALUES (?,?,?,?,?)',undef,'<B>','<&"','hello','a'x24,'a'x64);
$db->disconnect;
sub digest {
    my ($file)=@_;open my $f,'<:raw',$file or die $!;local $/;return sha256_hex(<$f>);
}
my ($before_s,$before_g)=(digest($s),digest($g));
sub request {
    my ($kind,$method,$q,$db)=@_;
    local %ENV=(%ENV,REQUEST_METHOD=>$method,QUERY_STRING=>$q,
        SCRIPT_NAME=>"/cgi-bin/web/$kind.cgi",GATEWAY_INTERFACE=>'CGI/1.1',
        SERVER_PROTOCOL=>'HTTP/1.0',CONTENT_LENGTH=>0,
        PETSGI_SANTA_DB=>$kind eq 'santa'?$db:$s,
        PETSGI_GUESTBOOK_DB=>$kind eq 'guestbook'?$db:$g);
    open my $fh,'-|',$^X,"cgi-bin/web/$kind.cgi" or die $!;
    binmode $fh; local $/; my $out=<$fh>;close $fh or die "CGI failed";
    my ($h,$body)=split /\r\n\r\n/,$out,2;
    return ($h, $body//'');
}
my ($h,$html)=request('santa','GET','',$s);
like $h,qr/Status: 200/,'Santa status';like $html,qr/GOOD LIST/i,'Santa title';
like $html,qr/30 children/,'actual totals';like $html,qr/ABIGAIL/,'actual names';
like $html,qr{href="\?page=2"},"page 2 link";
($h,$html)=request('santa','GET','page=2',$s);
like $html,qr/WILL/,'later page';
($h,$html)=request('guestbook','GET','',$g);
like $h,qr/Status: 200/,'Guestbook status';
like $html,qr/&lt;B&gt;/,'escaped alias';like $html,qr/&lt;&amp;&quot;/,'escaped message';unlike $html,qr/<B>/,'no raw alias';
like $html,qr{href="../x16/serialcard/guestbook.cgi">Sign Guest Book},'sign goes to native connection instructions';
like $html,qr{href="../pet40/petdisk-max/guestbook.cgi">Sign Guest Book on PET},'PET sign goes to native instructions';
($h,$html)=request('guestbook','HEAD','',$g);
like $h,qr/Status: 200/,'HEAD status';is $html,'','HEAD has no body';
($h)=request('guestbook','POST','',$g);like $h,qr/Status: 405/,'no browser signing';
($h)=request('santa','GET','page=0',$s);like $h,qr/Status: 400/,'invalid page';
($h)=request('santa','GET','page=1&page=2',$s);like $h,qr/Status: 400/,'duplicate page';
($h)=request('santa','GET','',"$dir/absent.sqlite");like $h,qr/Status: 503/,'missing DB unavailable';
ok !-e "$dir/absent.sqlite",'read-only connection creates no database';
is digest($s),$before_s,'Santa file unchanged';is digest($g),$before_g,'Guestbook file unchanged';
done_testing;

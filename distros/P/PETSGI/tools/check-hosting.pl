#!/usr/bin/env perl
use 5.016;
use strict;
use warnings;
use HTTP::Tiny;

my $url=shift // '';
die "Usage: $0 http://host/cgi-bin/hello.cgi\n"
    unless !@ARGV && $url =~ m{\Ahttps?://[a-zA-Z0-9.:-]+/[a-zA-Z0-9_./-]+\.cgi\z};
my $http=HTTP::Tiny->new(timeout=>15,max_redirect=>0,verify_SSL=>1,max_size=>65536);
my $pass=1;
sub check {
    my ($ok,$message)=@_;
    print(($ok?'PASS: ':'FAIL: '),$message,"\n");
    $pass &&= !!$ok;
}
my $opts={headers=>{'accept'=>'application/octet-stream','accept-encoding'=>'identity'}};
my $get=$http->get($url,$opts);
my $head=$http->head($url,$opts);
check($get->{status}==200 && $head->{status}==200,"native GET/HEAD status ($get->{status}/$head->{status})");
my $bytes=$get->{content}//'';
my $len=length $bytes;
check(($get->{headers}{'content-type'}//'') =~ m{\Aapplication/octet-stream(?:;|\z)}i,'binary Content-Type');
check(!grep(($_->{headers}{'content-encoding'}//'identity') !~ /\Aidentity\z/i, $get,$head), 'uncompressed GET/HEAD');
check(($get->{headers}{'content-length'}//'') eq "$len" &&
      ($head->{headers}{'content-length'}//'') eq "$len" && !length($head->{content}//''), "matching lengths ($len bytes), empty HEAD");
my $ok=0;
if ($len>=8 && $len<=4096 && substr($bytes,0,2) eq "\x01\x08") {
    my ($offset,$previous)=(2,-1);
    while ($offset+2<=$len) {
        my $link=unpack('v',substr($bytes,$offset,2));
        if (!$link) {$ok=$previous>=0 && $offset+2==$len;last}
        my $next=$link-0x0801+2;
        last if $next<$offset+6 || $next+2>$len;
        my $num=unpack('v',substr($bytes,$offset+2,2));
        last if $num<=$previous || $num>63999 || substr($bytes,$next-1,1) ne "\0"
            || index(substr($bytes,$offset+4,$next-$offset-5),"\0")>=0;
        ($offset,$previous)=($next,$num);
    }
}
check($ok,'X16 BASIC load address and linked lines');
my $html=$http->get($url,{headers=>{'accept'=>'text/html'}});
check($html->{status}==200 && ($html->{headers}{'content-type'}//'') =~ m{\Atext/html}i,'browser information page');
print $pass ? "Server checks passed; confirm LOAD and RUN on your device.\n" : "Check the hosting guide.\n";
exit($pass?0:1);

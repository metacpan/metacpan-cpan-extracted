use strict;
use IPC::Open2;
use warnings;
use Test::More tests => 56;
use File::Temp qw(tempdir);
my $dir=tempdir(CLEANUP=>1);
sub write_file {
    my ($file,$body)=@_;
    open my $fh,'>:raw',"$dir/$file" or die $!;
    print $fh $body;
    close $fh or die $!;
}
write_file('ssh',"#!$^X\n".q{$ENV{TEST_ALIAS}=$ARGV[-2]; exec '/bin/sh','-c','exec sh 2>&1';});
chmod 0755,"$dir/ssh";
local $ENV{PATH}="$dir:/usr/bin:/bin";
sub cli {
    my ($input,@args)=@_;
    my $pid=open2(my $pipe,my $in,$^X,'bin/ssh-group',@args);
    binmode $pipe, ":raw" or die $!;
    binmode $in, ":raw" or die $!;
    print $in $input;
    close $in;
    local $/;
    my $out=<$pipe>;
    close $pipe;
    waitpid($pid,0);
    return ($?>>8,$out);
}
like((cli('','--version'))[1],qr/^ssh-group 0\.03/,'version');
like((cli('','-h'))[1],qr/Usage:/,'help');
is((cli(''))[0],2,'missing hosts');
is((cli('','a','a'))[0],2,'duplicate');
is((cli('','--timeout','0','a'))[0],2,'timeout');
write_file('hosts',"# nodes\n  one  # note\n\ntwo\r\n");
is((cli('','-i',"$dir/hosts",'three'))[0],2,'mixed targets');
my ($rc,$out)=cli("cd /tmp\npwd\n:quit\n",'-i',"$dir/hosts");
is $rc,0,'inventory';
like $out,qr/Targets: one two/,'parsed aliases';
like $out,qr/\[one\] \/tmp/,'first shell';
like $out,qr/\[two\] \/tmp/,'second shell';
my $rows='';
for (1..10000) {
    my $v=$_==10000?'older':'current';
    $rows.=qq|{"host":"web$_","state":"ok","output":"$v"}\n|;
}
write_file('tenk',$rows);
($rc,$out)=cli('','--report',"$dir/tenk");
is $rc,0,'10k offline';
like $out,qr/Total 10000 .*OK 10000 .*Groups 2/,'exact counts';
like $out,qr/older \[web10000\]/,'singleton shown';
ok length($out)<400,'bounded screen';
write_file('metrics',join('',map {qq|{"host":"n$_","state":"ok","output":"$_"}\n|} 1..100).
    qq|{"host":"fail","state":"exit=1","output":"1"}\n{"host":"x","state":"unknown","output":""}\n{"host":"y","state":"not_run","output":""}\n|);
($rc,$out)=cli('','--report',"$dir/metrics",'--stats');
is $rc,1,'exceptions exit';
like $out,qr/Failed 1 .*Unknown 1 .*Not run 1 .*Groups 103/,'separate states';
like $out,qr/Mean 50.5 .*Median 50.5 .*P95 95/,'numeric stats';
is((cli('','--report',"$dir/metrics",'one'))[0],2,'no SSH in report mode');
is((cli('',map {"web$_"} 1..65))[0],2,'live limit');
write_file('dup',$rows.$rows);
is((cli('','--report',"$dir/dup"))[0],2,'duplicate record');
($rc,$out)=cli("echo ready\n:export $dir/result\nfalse\n:failed\n:resume\n:quit\n",'--group','one','two');
is $rc,0,'grouped session';
like $out,qr/Total 2 .*OK 2 .*Groups 1/,'grouped live';
like $out,qr/PAUSED.*Matches: 2/,'pause and inspect';
is((stat "$dir/result")[2]&0777,0600,'private export');
like((cli('','--report',"$dir/result"))[1],qr/ready/,'report roundtrip');

# Distinct peer labels let one mock fail while its sibling stays healthy.
($rc,$out)=cli(<<'SESSION','one','two');
cd /tmp && export SAVED="$TEST_ALIAS-$$"
echo "first $$"
echo "again $$ $SAVED $PWD"
test "$TEST_ALIAS" = one
echo MUST_NOT_RUN
:failed
:resume
echo resumed
:quit
SESSION
is $rc,0,'explicit resume restores command input';
my %pid;
for my $host (qw(one two)) {
    ($pid{$host})=$out=~/\[$host\] first (\d+)/;
    ok $pid{$host},"$host has a shell";
    like $out,qr/\[$host\] again $pid{$host} $host-$pid{$host} \/tmp\b/,"$host retains shell, environment and directory";
    like $out,qr/\[$host\] resumed/,"$host resumed";
}
isnt $pid{one},$pid{two},'independent shell processes';
like $out,qr/\[two\] exit=1.*PAUSED.*Matches: 1/s,'one failure pauses the group';
unlike $out,qr/MUST_NOT_RUN/,'neither peer received the blocked input';

# Compare a closed session's final report with its on-disk representation.
($rc,$out)=cli("test \"\$TEST_ALIAS\" = one\n:export $dir/mixed\n:quit\n",'--group','one','two');
is $rc,1,'quit while paused preserves failure';
my ($live)=$out=~/(Total [^\n]+)/;
like $live,qr/^Total 2 \| OK 1 \| Failed 1 /,'mixed live outcome';
my ($saved_rc,$saved)=cli('','--report',"$dir/mixed");
is $saved_rc,1,'replay preserves failure';
is((split /\n/,$saved)[0],$live,'live and replay counts identical');
my @states=qw(ok exit=1 unknown not_run);
write_file('states',join('',map {
    qq|{"host":"host$_","state":"$states[$_%4]","output":"same"}\n|
} 0..10000));
my ($state_rc,$report)=cli('','--report',"$dir/states");
is $state_rc,1,'incomplete report never returns success';
like $report,qr/^Total 10001 \| OK 2501 \| Failed 2500 \| Unknown 2500 \| Not run 2500 \| Groups 4\n/,
    'four states balance even with identical output';
($rc,$out)=cli("if test \"\$TEST_ALIAS\" = two; then exit 0; fi\n",'--group','one','two');
isnt $rc,0,'missing completion marker aborts session';
like $out,qr/Total 2 \| OK [01] \| Failed 0 \| Unknown [12] \| Not run 0/,'even a clean disconnect is not a confirmed success';
write_file('many',join('',map {
    my $value=$_==40 ? 'rare' : $_%20;
    qq|{"host":"srv$_","state":"ok","output":"$value"}\n|
} 0..40));
like((cli('','--report',"$dir/many"))[1],qr/Single-host group: rare \[srv40\]/,'sole singleton visible on first page');
my $page3=(cli('','--report',"$dir/many",'--page','3'))[1];
like $page3,qr/rare \[srv40\]/,'group stays on its numbered page';
unlike $page3,qr/Single-host group:/,'preview only on first page';

# Exercise core-only installations even on modern Perl.
mkdir "$dir/JSON" or die $!;
write_file('JSON/PP.pm',"die 'JSON::PP intentionally unavailable';\n");
local $ENV{PERL5LIB} = join ':', $dir, ($ENV{PERL5LIB} || ());
is((cli('',"us\xc3\xa9r\@one"))[0],2,'reject non-ASCII login');
is((cli('','-bad@one'))[0],2,'reject leading dash');
write_file('esc',q|{ "output" : "\u65e5\ud83d\ude00\"\\n", "state":"ok","host":"h"}|."\n");
($rc,$out)=cli('','--report',"$dir/esc");
is $rc,0,'read escaped Unicode without JSON::PP';
like $out,qr/\xe6\x97\xa5\xf0\x9f\x98\x80"/,'surrogate pair and quote';
for my $bad ('\ud800','\udc00','\q',"broken\tfield") {
    write_file('bad','{"host":"h","state":"ok","output":"'.$bad.'"}');
    is((cli('','--report',"$dir/bad"))[0],2,'reject invalid JSON string');
}
($rc,$out)=cli("printf '%s' '\"\\\xe6\x97\xa5'\n:export $dir/unicode\n:quit\n",'user@one');
is $rc,0,'export with core-only Perl';
like((cli('','--report',"$dir/unicode"))[1],qr/"\\\xe6\x97\xa5/,'read back escaped output');

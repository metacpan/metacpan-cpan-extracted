use strict;
use warnings;
use File::Path qw(make_path);
use PETSGI::App::IECForms;
use PETSGI::App::IECLab;
my $dir=shift or die 'output directory required';
make_path($dir);
my $s=PETSGI::App::Santa->new(db=>"$dir/santa.sqlite");$s->initialize;$s->seed;
my $g=PETSGI::App::Guestbook->new(db=>"$dir/guest.sqlite",platform=>'c128',interface=>'meatloaf');$g->initialize;
for my $i (1..20) {
    my $form=$g->sign(1)->{form};
    my $rc=PETSGI::App::IECForms->write_form($g,'guestbook',
        join(',', 'SIGN', 1, $form->{submit}{hidden}{nonce},sprintf('VISITOR %02d',$i),'MERRY CHRISTMAS','FROM C128')."\r");
    die "fixture insert failed" unless $rc==200;
}
sub save {open my $f,'>:raw',"$dir/$_[0]" or die $!;print {$f} $_[1];close $f}
for my $pair (['SANTA',$s],['GUEST',$g]) {
    my ($name,$app)=@$pair;
    my $d=PETSGI::App::IECForms->snapshot($app,'menu');
    save($name,PETSGI::Target::IECForms->render($d,target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456'));
    save('C64'.$name,PETSGI::Target::IECForms->render($app->listing(1),target=>'c64',url=>'http://example.test/form.cgi',tag=>'abcdef123456'));
}
save('LETTER',PETSGI::Target::IECForms->render($s->detail(1,1),target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456'));
save('WORKSHOP',PETSGI::Target::IECForms->render($s->workshop,target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456'));
save('BENCH',PETSGI::App::IECLab::_c128_bench()->prg);
save('REU',PETSGI::App::IECLab::_c128_reu()->prg);

# Redirect the HTTP device to a command capture and a canned status file.
# Leave the editor, PRINT# commands, GET# status parser and receipt branch intact.
my $orig=\&PETSGI::BASIC::Program::prg;
for my $spec (['ADD',$s->edit(0,1)],['EDIT',$s->edit(1,1)],['CHECK',$s->check_page(2,1)],
    ['RECEIPT',$s->error('LOCAL SANTA RECEIPT','list_1')]) {
    no warnings 'redefine';
    local *PETSGI::BASIC::Program::prg=sub {
        my $p=shift;
        for my $line (@{$p->lines}) {
            $line->[1]='ZU$="":TG$="ABCDEF123456"' if $line->[0]==6;
            $line->[1]='Z$=D$' if $line->[0]==910;
            $line->[1]='Z$="WRITE"' if $line->[0]==810;
            $line->[1]='OPEN 2,U,1,Z$:IF ST<>0 THEN 850' if $line->[0]==811;
            $line->[1]='D$="RECEIPT":GOTO 910' if $line->[0]==830;
        }
        $p->line(818,'CLOSE 2:OPEN 2,U,0,"REPLY"') if (grep {$_->[0]==816} @{$p->lines}) && !grep {$_->[0]==818} @{$p->lines};
        return $orig->($p);
    };
    save($spec->[0],PETSGI::Target::IECForms->render($spec->[1],target=>'c128',url=>'http://example.test/form.cgi',tag=>'abcdef123456'));
}

# Private disposable-image round trip, deliberately NOT a CGI resource.
# The initial known marker in all four banks must match before any STASH.
my $reu=PETSGI::BASIC::Program->new(dialect=>'basic7');
$reu->lines(<<'BASIC');
10 SLOW:TRAP 900:PRINT CHR$(147);"PRIVATE VICE REU WRITE FIXTURE"
20 PRINT "DISPOSABLE IMAGE ONLY. Y TO TEST.":GETKEY K$:IF K$<>"Y" THEN END
30 BANK 15:IF (PEEK(54534) AND 192)<>0 THEN PRINT "DMA BANK ERROR":END
40 A=00000
50 FOR RB=0 TO 3:FETCH 16,A,0,RB:BANK 0
60 FOR J=0 TO 15:IF PEEK(A+J)<>RB+1 THEN BANK 15:PRINT "NOT FIXTURE - NO WRITE":END
70 NEXT:BANK 15:NEXT
80 FOR RB=0 TO 3:BANK 0
90 FOR J=0 TO 15:POKE A+J,128+RB:NEXT:BANK 15
100 STASH 16,A,0,RB:NEXT
110 EQ=1:FOR RB=0 TO 3:FETCH 16,A,0,RB:BANK 0
120 FOR J=0 TO 15:IF PEEK(A+J)<>128+RB THEN EQ=0
130 NEXT:BANK 15:NEXT
140 FOR RB=0 TO 3:BANK 0
150 FOR J=0 TO 15:POKE A+J,RB+1:NEXT:BANK 15
160 STASH 16,A,0,RB:NEXT
170 OK=1:FOR RB=0 TO 3:FETCH 16,A,0,RB:BANK 0
180 FOR J=0 TO 15:IF PEEK(A+J)<>RB+1 THEN OK=0
190 NEXT:BANK 15:NEXT
200 BANK 0:FOR J=0 TO 15:POKE A+J,65:NEXT:BANK 15
210 IF EQ=1 AND OK=1 THEN PRINT "PASS 4 BANK WRITE AND RESTORE":END
220 PRINT "FAIL WRITE OR RESTORE":END
900 BANK 15:SLOW:PRINT "ERROR";ER;" AT";EL:END
1000 REMAAAAAAAAAAAAAAAA
BASIC
my $raw=$reu->prg;
my $offset=index($raw,"\x8f".('A'x16)."\0");
die 'REU fixture scratch missing' if $offset<0;
my ($line)=grep {$_->[0]==40} @{$reu->lines};
$line->[1]=sprintf('A=%05d',$reu->start+$offset-1);
die 'REU fixture scratch moved' unless length($reu->prg)==length($raw);
save('REUWRITE',$reu->prg);

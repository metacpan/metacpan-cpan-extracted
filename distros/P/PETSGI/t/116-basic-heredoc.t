use strict;
use warnings;
use Test::More;
use PETSGI::BASIC::Program;

for my $start (0x0401,0x0801,0x1001,0x1c01) {
    my $single=PETSGI::BASIC::Program->new(start=>$start)
        ->line(10,'GET K$:IF K$="" THEN 10')
        ->line(20,'PRINT "A  B";CHR$(34);')
        ->line(30,'REM GOTO 100 $ AND "QUOTES"')
        ->line(40,'END');
    my $block=PETSGI::BASIC::Program->new(start=>$start);
    is $block->lines(<<'ENDBASIC'),$block,'append is chainable';
        10 GET K$:IF K$="" THEN 10
        20 PRINT "A  B";CHR$(34);

        30 REM GOTO 100 $ AND "QUOTES"
ENDBASIC
    $block->line(40,'END');
    is $block->source,$single->source,'identical numbered source';
    is $block->prg,$single->prg,'identical tokenized bytes';
}
my $p=PETSGI::BASIC::Program->new;
$p->lines("  20 PRINT 1\r\n\t10 REM  KEEP  SPACES  \r\n40 \r\n");
is $p->source,"10 REM  KEEP  SPACES  \n20 PRINT 1\n40 \n",'CRLF, indentation, sorting, trailing spaces and explicit empty statement';
$p->lines("30\t PRINT 2\n");
is $p->lines->[3][0],30,'append preserves insertion order';
is $p->lines->[3][1],' PRINT 2','one separator consumed';
my $before=$p->prg;
for my $case (
    ["50 END\n10 END",qr/duplicate BASIC line number: 10/],
    ["50 END\n050 END",qr/duplicate BASIC line number: 50/],
    ["50 END\nBAD",qr/invalid BASIC source at row 2/],
    ["50 END\n64000 END",qr/invalid BASIC line number at row 2/],
    ["50 END\n60",qr/invalid BASIC source at row 2/],
    ["50 END\n60 PRINT\x00",qr/invalid BASIC source at row 2/],
    ["50 END\n60 END\r",qr/invalid BASIC source at row 2/],
    ["50 END\n-1 END",qr/invalid BASIC source at row 2/],
) {
    my ($source,$error)=@$case;
    eval { $p->lines($source) };
    like $@,$error,'invalid block rejected with diagnostics';
    is $p->prg,$before,'no partial insertion';
}
is $p->lines(" \t\n\r\n"),$p,'blank block is a no-op';
is $p->prg,$before,'blank block leaves program unchanged';
my $arr=[[50,'PRINT 2']];
is $p->lines($arr),$arr,'legacy array setter returns array reference';
is $p->lines,$arr,'legacy accessor returns same reference';
$p->lines(<<'ENDBASIC')->line(70,'END');
60 REM COEXISTS WITH SINGLE LINE CALLS
ENDBASIC
is $p->source,"50 PRINT 2\n60 REM COEXISTS WITH SINGLE LINE CALLS\n70 END\n",'array setter, bulk append and single line coexist';
for my $invalid (undef,{},sub {}) {
    eval { $p->lines($invalid) };
    like $@,qr/expects BASIC source text/,'invalid argument rejected';
}
my $d=PETSGI::BASIC::Program->new;
my $text='100% $';
$d->lines(sprintf <<'ENDBASIC', $text);
10 PRINT "%s"
20 END
ENDBASIC
is $d->source,"10 PRINT \"100% \$\"\n20 END\n",'sprintf inserts data literally, not Perl interpolation';
done_testing;

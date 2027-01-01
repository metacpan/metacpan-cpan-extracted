use strict;
use warnings;
use Test::More;
use PETSGI::BASIC::Program;
use PETSGI::App::IECLab;
my $p=PETSGI::BASIC::Program->new(dialect=>'basic7');
is $p->start,0x1c01,'native C128 BASIC start';
is $p->dialect,'basic7','explicit dialect';
# Byte strings independently checked with VICE 3.7.1 petcat -w70.
my @cases=(
    ['BANK 0','fe022030'],
    ['GETKEY K$','a1f9204b24'],
    ['WINDOW 0,0,39,24','fe1a20302c302c33392c3234'],
    ['SCNCLR:FAST:SLOW','e83afe253afe26'],
    ['IF A=1 THEN PRINT "YES":ELSE PRINT "NO"','8b2041b23120a720992022594553223ad5209920224e4f22'],
    ['DATA GOTO,PRINT,"A:B":PRINT "X"','8320474f544f2c5052494e542c22413a42223a9920225822'],
    ['REM BANK "DATA":GETKEY','8f2042414e4b202244415441223a4745544b4559'],
    ['PRINT "BANK FETCH"','99202242414e4b20464554434822'],
    ['TRAP 900:PRINT ERR$(ER)','d7203930303a9920d328455229'],
    ['DO:EXIT:LOOP UNTIL 1','eb3aed3aec20fc2031'],
    ['FETCH 16,A,0,B','fe212031362c412c302c42'],
    ['STASH 16,A,0,B:SWAP 16,A,0,B','fe1f2031362c412c302c423afe232031362c412c302c42'],
);
for my $row (@cases) {is unpack('H*',$p->_tokenize($row->[0])),$row->[1],$row->[0]}
my $common=PETSGI::BASIC::Program->new;
is $common->start,0x0401,'legacy load address unchanged';
is $common->_tokenize('BANK 0'),'BANK 0','BANK remains literal in common dialect';
is $common->_tokenize('PRINT "BANK"'),"\x99 \"BANK\"",'common quoted bytes unchanged';
ok !eval {PETSGI::BASIC::Program->new(dialect=>'invalid');1},'reject unknown dialect';
for my $method (qw(_c128_bench _c128_reu)) {
    my $code=PETSGI::App::IECLab->can($method)->();
    is unpack('v',$code->prg),0x1c01,"$method address";
    ok length($code->prg)<8192,"$method size bounded";
}
my $reu=PETSGI::App::IECLab::_c128_reu();
unlike $reu->source,qr/\b(?:STASH|SWAP)\b/,'public REU probe does not write expansion RAM';
my ($a,$b)=$reu->source=~/90 A=(\d+):B=(\d+)/;
my $bytes=$reu->prg;
is substr($bytes,$a-$reu->start+2,16),'A'x16,'scratch A fully owned';
is substr($bytes,$b-$reu->start+2,16),'B'x16,'scratch B fully owned';
done_testing;

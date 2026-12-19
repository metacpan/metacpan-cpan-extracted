package PETSGI::Target::PET40::Christmas;
use strict;
use warnings;
use Exporter 'import';
our @EXPORT_OK=qw(tree_banner jingle_bells);

# Printable PETSCII subset. Twin five-row trees leave 25 columns for text.
sub tree_banner {
    my (@labels)=@_;
    die "tree banner expects five short labels\n" unless @labels==5;
    my @trees=('   *   ','  ***  ',' ***** ','*******','   I   ');
    return map {
        my $label=$labels[$_];
        die "tree banner label too long\n" if length($label)>25;
        my $left=int((25-length($label))/2);
        $trees[$_].(' ' x $left).$label.(' ' x (25-$left-length($label))).$trees[$_]
    } 0..4;
}

# James Lord Pierpont's public-domain Jingle Bells chorus, in C major.
# PET 6522 VIA: free-running T2 shift out; pattern 15 divides the clock
# by eight. f = 62500/(period+2) for the PET's nominal 1 MHz clock.
sub jingle_bells {
    my ($ctx,$destination)=@_;
    die "invalid return filename\n" unless $destination =~ /\A[A-Z0-9_]{1,16}\z/;
    my $unit=$ctx->target->default_device;
    my $p=$ctx->basic_program;
    my %hz=(C=>261.626,D=>293.665,E=>329.628,F=>349.228,G=>391.995);
    my @score=(
        'E1 E1 E2 E1 E1 E2 E1 G1 C1 D1 E4',
        'F1 F1 F1 F1 F1 E1 E1 E1 E1 D1 D1 E1 D2 G2',
        'E1 E1 E2 E1 E1 E2 E1 G1 C1 D1 E4',
        'F1 F1 F1 F1 F1 E1 E1 E1 G1 G1 F1 D1 C4',
    );
    my @art=tree_banner('JINGLE BELLS','CHRISTMAS 2026','PET 4032 MUSIC DEMO','6522 VIA / CB2','MERRY CHRISTMAS!');
    my $n;
    $p->line(110,'V=59464:S=59466:A=59467:O=PEEK(A)');
    $p->line(120,'POKE A,(O AND 227) OR 16');
    $p->line(130,'PRINT CHR$(147);');
    # redraw the title when replaying
    $n=140;
    $p->print_line($n++,$_) for @art;
    $p->print_line(150,'');
    $p->print_line(155,'JAMES LORD PIERPONT (1857)');
    $p->print_line(160,'PLAYING JINGLE BELLS ...');
    $p->print_line(170,'B/LEFT BACK    Q QUIT');
    $p->line(180,'GOTO 1000');
    $p->line(300,'POKE V,0:POKE S,0:POKE A,O AND 227');
    $p->print_line(310,'MERRY CHRISTMAS! SONG COMPLETE.');
    $p->print_line(320,'R REPLAY       B/LEFT BACK    Q QUIT');
    $p->line(330,'GET K$:IF K$="R" THEN 120');
    $p->line(340,'IF K$="B" OR K$=CHR$(157) THEN 600');
    $p->line(350,'IF K$="Q" THEN 610');
    $p->line(360,'GOTO 330');
    $p->line(500,'T=TI');
    $p->line(510,'GET K$:IF K$="B" OR K$=CHR$(157) THEN 600');
    $p->line(520,'IF K$="Q" THEN 610');
    $p->line(530,'IF TI<T THEN T=TI');
    $p->line(540,'IF TI-T<L THEN 510');
    $p->line(550,'RETURN');
    $p->line(600,'POKE V,0:POKE S,0:POKE A,O AND 227:LOAD"'.$destination.'",'.$unit);
    $p->line(610,'POKE V,0:POKE S,0:POKE A,O AND 227:END');
    $p->line(700,'POKE V,P:POKE S,15');
    $p->line(710,'L=D*24-3:GOSUB 500');
    $p->line(720,'POKE V,0:POKE S,0:L=3:GOSUB 500');
    $p->line(730,'RETURN');
    $n=1000;
    for my $phrase (@score) {
        for my $atom (split / /,$phrase) {
            my ($note,$beats)=$atom =~ /\A([CDEFG])([124])\z/;
            my $period=int(62500/$hz{$note}-2+0.5);
            $p->line($n,"P=$period:D=$beats:GOSUB 700");
            $n+=10;
        }
    }
    $p->line($n,'GOTO 300');
    return $ctx->target->prepare_chained($p);
}
1;

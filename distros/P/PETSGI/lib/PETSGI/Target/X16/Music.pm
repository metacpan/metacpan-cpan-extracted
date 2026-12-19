package PETSGI::Target::X16::Music;
use strict;
use warnings;
use PETSGI::BASIC::Program;
use PETSGI::Target::X16 ();
use PETSGI::Target::X16::Theme ();

# A score is a list of note names and eighth-note durations (default 1).
# Keep absolute rounding so integer jiffy durations do not accumulate drift.
sub score {
    my ($tempo,$notation)=@_;
    die "invalid tempo" unless defined $tempo && $tempo =~ /\A\d+\z/ && $tempo>=40 && $tempo<=240;
    my @notes;
    my %pitch=(C=>1,D=>3,E=>5,F=>6,G=>8,A=>10,B=>12);
    my ($time,$ticks)=(0,0);
    for my $entry (split ' ', $notation//'') {
        die "invalid note: $entry" unless $entry =~ /\A([A-G])([+\-]?)([0-7])(?::([1-8]))?\z/;
        my ($name,$accidental,$octave,$units)=($1,$2,$3,$4//1);
        my $step=$pitch{$name}+($accidental eq '+'?1:$accidental eq '-'?-1:0);
        if ($step<1) {$step+=12; $octave--}
        if ($step>12) {$step-=12; $octave++}
        die "note outside PSG range" if $octave<0 || $octave>7;
        $time+=1800*$units/$tempo;
        my $end=int($time+0.5);
        push @notes,[16*$octave+$step,$end-$ticks];
        $ticks=$end;
    }
    die "invalid score length" unless @notes && @notes<=120;
    return \@notes;
}

# Native X16 BASIC; the older MML path is retained for compatibility.
# Explicit timed notes avoid the ROM PSGPLAY WAI loop, allowing the
# emulator to advance in normal instruction-sized steps.
sub render {
    my (%args)=@_;
    my $notes=$args{notes};
    if (defined $notes) {
        die "invalid timed notes" unless ref $notes eq 'ARRAY' && @$notes && @$notes<=120
            && !grep { ref $_ ne 'ARRAY' || @$_!=2 || $_->[0]!~/\A\d+\z/ || $_->[0]>124
                || $_->[0]%16<1 || $_->[0]%16>12 || $_->[1]!~/\A\d+\z/ || $_->[1]<3 || $_->[1]>360 } @$notes;
    } else {
        die "invalid melody" unless ref $args{phrases} eq 'ARRAY'
        && @{$args{phrases}} && @{$args{phrases}} <= 20
        && !grep { !defined $_ || $_ !~ /\A[A-G0-9LORTSV+<>\-. ]{1,70}\z/ } @{$args{phrases}};
    }
    die "invalid return page" unless ($args{back}//'') =~ /\A[a-z0-9_-]{1,31}\z/;
    my $playing=$args{playing}//'PLAYING JINGLE BELLS';
    die "invalid playing label" unless $playing =~ /\A[ A-Z0-9-]{1,45}\z/;
    my $p=PETSGI::BASIC::Program->new(start=>0x0801);
    my $emit=sub { $p->line(@_) };
    my $at=\&PETSGI::Target::X16::Theme::at;
    my $color=\&PETSGI::Target::X16::Theme::color;
    my $lit=\&PETSGI::Target::X16::Theme::literal;
    my $n=PETSGI::Target::X16::Theme::frame($emit,10);
    $emit->($n++, $at->(7,4).':'.$color->(7,0).':PRINT '.$lit->($args{title}).';');
    $emit->($n++, $at->(9,4).':'.$color->(1,0).':PRINT "PUBLIC DOMAIN MELODY / PERL GENERATED BASIC";');
    $emit->($n++, $at->(12,4).':'.$color->(5,0).':PRINT "       *       *       *       *       *";');
    $emit->(30, PETSGI::Target::X16::Theme::PSGINIT().':'.
        PETSGI::Target::X16::Theme::PSGWAV().' 0,128:'.
        PETSGI::Target::X16::Theme::PSGVOL().' 0,36:'.
        PETSGI::Target::X16::Theme::PSGPAN().' 0,3');
    $emit->(31,'RESTORE:'.$at->(16,4).':'.$color->(7,0).':PRINT '.$lit->($playing.'...'.(' ' x (45-length($playing)))).';');
    if (defined $notes) {
        $emit->(32,'FOR I=1 TO '.scalar(@$notes).':READ N,D');
        $emit->(33,PETSGI::Target::X16::Theme::PSGNOTE().' 0,N:T=TI');
        $emit->(34,'E=TI-T:IF E<0 THEN E=E+5184000');
        $emit->(35,'IF E<D-2 THEN 34');
        $emit->(36,PETSGI::Target::X16::Theme::PSGNOTE().' 0,0:GOSUB 70:GET K$:IF K$="B" OR K$="b" OR K$=CHR$(27) OR K$=CHR$(157) THEN 60');
        $emit->(38,'NEXT I:GOTO 39');
        $emit->(70,'E=TI-T:IF E<0 THEN E=E+5184000');
        $emit->(71,'IF E<D THEN 70');
        $emit->(72,'RETURN');
    } else {
        $emit->(32,'FOR I=1 TO '.scalar @{$args{phrases}}.':READ S$');
        $emit->(33,$at->(18,4).':'.$color->(13,0).':PRINT LEFT$(S$+"                                                                        ",70);');
        $emit->(34,PETSGI::Target::X16::Theme::PSGPLAY().' 0,S$');
        $emit->(35,'GET K$:IF K$="B" OR K$="b" OR K$=CHR$(27) OR K$=CHR$(157) THEN 60');
        $emit->(36,'NEXT I');
    }
    $emit->(39,PETSGI::Target::X16::Theme::PSGINIT().':'.$at->(16,4).':'.$color->(7,0).':PRINT "MERRY CHRISTMAS!  R REPLAY / LEFT OR B BACK";');
    $emit->(40,'GET K$:IF K$="R" OR K$="r" THEN 30');
    $emit->(41,'IF K$="B" OR K$="b" OR K$=CHR$(27) OR K$=CHR$(157) THEN 60');
    $emit->(42,'GOTO 40');
    $emit->(60,PETSGI::Target::X16::Theme::PSGINIT().':D$="'.$args{back}.'"');
    $emit->(61,'FOR J=1 TO LEN(D$):POKE 7679+J,ASC(MID$(D$,J,1)):NEXT J');
    $emit->(62,'POKE 7680+LEN(D$),0:SYS 8192:IF PEEK(7679)=1 THEN LOAD "PETSGI-TMP.PRG",8');
    $emit->(63,'PRINT "BACK FAILED. RESTART PETSGI":END');
    my $line=100;
    if (defined $notes) {
        $emit->($line++,'DATA '.join(',',@$_)) for @$notes;
    } else {
        $emit->($line++,'DATA '.$lit->($_)) for @{$args{phrases}};
    }
    my $bytes=$p->prg;
    PETSGI::Target::X16::validate_prg($bytes,'basic',4);
    return $bytes;
}
1;

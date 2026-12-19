package PETSGI::App::X16Package;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json);
use PETSGI::Target::X16 ();
use PETSGI::Target::X16::Theme ();
use PETSGI::BASIC::Program;

# Request tokens only index an immutable private manifest. They never
# become filesystem paths or arbitrary upstream URLs.
sub read_bytes {
    my ($path,$limit) = @_;
    open my $fh,'<:raw',$path or die "open $path: $!\n";
    my $n = read $fh,my $bytes,$limit+1;
    close $fh or die "close $path: $!\n";
    die "invalid file length: $path\n" unless defined $n && $n && $n <= $limit;
    return $bytes;
}
sub manifest {
    my ($root) = @_;
    my $raw = read_bytes("$root/manifest.json", 65536);
    my $m = decode_json($raw);
    die "invalid package manifest\n" unless ref $m eq 'HASH'
        && ($m->{label} // '') =~ /\A[\x20-\x7e]{1,60}\z/
        && ($m->{folder} // '') =~ /\A[A-Z0-9-]{1,12}\z/
        && ref $m->{files} eq 'ARRAY' && @{$m->{files}} && @{$m->{files}} <= 64;
    my %seen;
    for my $f (@{$m->{files}}) {
        die "invalid package file\n" unless ref $f eq 'HASH'
            && ($f->{name} // '') =~ /\A[A-Z0-9][A-Z0-9_.-]{0,29}\z/
            && !$seen{$f->{name}}++ && $f->{name} !~ /\APETSGI-/
            && ($f->{sha256} // '') =~ /\A[0-9a-f]{64}\z/
            && ($f->{size} // '') =~ /\A[1-9][0-9]*\z/ && $f->{size} <= 524288;
    }
    die "entry not in package\n" unless defined $m->{entry} && $seen{$m->{entry}};
    $m->{snapshot} = substr(sha256_hex($raw),0,12);
    return $m;
}
sub file_bytes {
    my ($root,$f) = @_;
    my $bytes = read_bytes("$root/$f->{sha256}", 524288);
    die "package file digest mismatch\n" unless length($bytes)==$f->{size}
        && sha256_hex($bytes) eq $f->{sha256};
    return \$bytes;
}
sub pages {
    my ($root,$name,$back) = @_;
    die "invalid package page name\n" unless $name =~ /\A[a-z0-9]{1,8}\z/;
    my $m = manifest($root);
    my $prefix = "p_$name" . '_' . $m->{snapshot};
    my %pages;
    my @files = @{$m->{files}};
    for my $i (0..$#files) {
        my $f = $files[$i];
        $pages{$prefix."_".$i} = sub { {asset => file_bytes($root,$f)} };
    }
    my ($entry) = grep { $_->{name} eq $m->{entry} } @files;
    $pages{$prefix."_run"} = sub {
        my $bytes = file_bytes($root,$entry);
        PETSGI::Target::X16::validate_prg($$bytes,'basic-stub',4);
        return {basic_stub => $bytes};
    };
    $pages{"install-$name"} = sub {
        my $bytes = installer($m,$prefix,$back);
        return \$bytes;
    };
    return %pages;
}

# Resident BASIC downloads each immutable asset to a fresh directory and
# then requests the executable so the bootstrap releases its memory.
sub installer {
    my ($m,$prefix,$back) = @_;
    my $program = PETSGI::BASIC::Program->new(start=>0x0801);
    my $emit = sub { $program->line(@_) };
    my $at = \&PETSGI::Target::X16::Theme::at;
    my $color = \&PETSGI::Target::X16::Theme::color;
    my $lit = \&PETSGI::Target::X16::Theme::literal;
    my $count = scalar @{$m->{files}};
    my $n = PETSGI::Target::X16::Theme::frame($emit,10);
    $emit->($n++, $at->(6,4).':'.$color->(7,0).':PRINT '.$lit->($m->{label}).';');
    $emit->($n++, $at->(8,4).':'.$color->(1,0).':PRINT "INSTALLING IN A NEW DEVICE 8 DIRECTORY";');
    $emit->($n++, $at->(10,4).':'.$color->(7,0).':PRINT "PLEASE WAIT. THE GAME WILL START AUTOMATICALLY.";');
    $emit->(20,'T=TI:IF T>5183900 THEN 25');
    $emit->(21,'IF TI-T<60 THEN 21');
    $emit->(25,'W=0:FOR N=1 TO 99');
    $emit->(26,'Z$="'.$m->{folder}.'-"+MID$(STR$(N),2):C$="MD:"+Z$:GOSUB 600');
    $emit->(27,'IF ER=0 THEN 31');
    $emit->(28,'IF ER<>63 THEN 800');
    $emit->(29,'NEXT N:GOTO 800');
    $emit->(31,'N=99:NEXT N:C$="CD:"+Z$:GOSUB 600:IF ER<>0 THEN 800');
    $emit->(32,'W=1:'.$at->(11,4).':PRINT Z$;');
    $emit->(35,"FOR I=1 TO $count:READ F\$");
    $emit->(40,$at->(13,4).':'.$color->(7,0).':PRINT "DOWNLOADING FILE";I;" OF '.$count.'        ";');
    $emit->(41,$at->(15,4).':'.$color->(1,0).':PRINT LEFT$(F$+"                                ",32);');
    $emit->(42,$at->(17,4).':'.$color->(13,0).':PRINT LEFT$("========================================",INT(40*(I-1)/'.$count.'));');
    $emit->(43,'T=TI:IF T>5183900 THEN 45');
    $emit->(44,'IF TI-T<12 THEN 44');
    $emit->(45,'D$="a_'.$prefix.'_"+MID$(STR$(I-1),2):GOSUB 500:IF PEEK(7675)<>1 THEN 70');
    $emit->(46,'C$="R:"+F$+"=PETSGI-DATA.BIN":GOSUB 600:IF ER<>0 THEN 800');
    $emit->(48,$at->(19,4).':'.$color->(1,0).':PRINT "FILE SAVED. B OR ESC TO CANCEL BETWEEN FILES";');
    $emit->(49,'GET K$:IF K$="B" OR K$="b" OR K$=CHR$(27) THEN 850');
    $emit->(50,'NEXT I');
    $emit->(51,$at->(17,4).':'.$color->(13,0).':PRINT "========================================";');
    $emit->(52,$at->(21,4).':'.$color->(7,0).':PRINT "ALL FILES SAVED. STARTING PROGRAM";');
    $emit->(55,'D$="'.$prefix.'_run":GOSUB 500:IF PEEK(7679)=2 THEN 60');
    $emit->(56,$at->(23,4).':PRINT "LAUNCH FAILED. R RETRY / B BACK";');
    $emit->(57,'GET K$:IF K$="R" OR K$="r" THEN 55');
    $emit->(58,'IF K$="B" OR K$="b" OR K$=CHR$(157) THEN 850');
    $emit->(59,'GOTO 57');
    $emit->(60,'GET K$:IF K$<>"" THEN 60');
    $emit->(61,'LOAD "PETSGI-TMP.PRG",8');
    $emit->(70,$at->(23,4).':'.$color->(2,0).':PRINT "TRANSFER FAILED. R RETRY / B BACK";');
    $emit->(71,'GET K$:IF K$="R" OR K$="r" THEN 74');
    $emit->(72,'IF K$="B" OR K$="b" OR K$=CHR$(157) OR K$=CHR$(27) THEN 850');
    $emit->(73,'GOTO 71');
    $emit->(74,$at->(23,4).':PRINT "                                          ";:GOTO 45');
    $emit->(500,'FOR J=1 TO LEN(D$):POKE 7679+J,ASC(MID$(D$,J,1)):NEXT J');
    $emit->(501,'POKE 7680+LEN(D$),0:SYS 8192:RETURN');
    $emit->(600,'OPEN 15,8,15,C$:INPUT#15,ER,E$,TR,SE:CLOSE 15:RETURN');
    $emit->(800,$at->(25,4).':'.$color->(2,0).':PRINT "DEVICE 8 ERROR";ER;E$;" - B BACK";');
    $emit->(810,'GET K$:IF K$="B" OR K$="b" OR K$=CHR$(27) OR K$=CHR$(157) THEN 850');
    $emit->(820,'GOTO 810');
    $emit->(850,'IF W=0 THEN 860');
    $emit->(851,'C$="CD:..":GOSUB 600:IF ER<>0 THEN PRINT "RETURN TO ORIGINAL DIRECTORY":END');
    $emit->(860,'D$="'.$back.'":GOSUB 500:IF PEEK(7679)=1 THEN LOAD "PETSGI-TMP.PRG",8');
    $emit->(870,'PRINT "RETURN FAILED. RESTART PETSGI":END');
    for my $i (0..$#{$m->{files}}) {
        $emit->(1000+$i, "DATA ".$lit->($m->{files}[$i]{name}));
    }
    my $bytes = $program->prg;
    PETSGI::Target::X16::validate_prg($bytes,'basic',4);
    return $bytes;
}
1;

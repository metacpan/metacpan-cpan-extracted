use strict;
use warnings;
use PETSGI::App::Guestbook;
use PETSGI::App::Santa;
use PETSGI::Target::IECForms;
use PETSGI::App::IECLab;
use PETSGI::Target::IEC;
use PETSGI::Context;
use File::Path qw(make_path);
my $orig=\&PETSGI::BASIC::Program::prg;
my $out=shift or die 'output directory required';
make_path($out);
my $model=PETSGI::App::Guestbook->new(db=>"$out/guest.sqlite");$model->initialize;
my $santa=PETSGI::App::Santa->new(db=>"$out/santa.sqlite");$santa->initialize;$santa->seed;
for my $t (qw(c64 c128)) {
    my $root="$out/$t";make_path($root);
    for my $size (257,16384) {
        my $p=PETSGI::App::IECLab::_size_probe(PETSGI::Context->new(target=>PETSGI::Target::IEC->new(id=>$t)),$size);
        open my $f,'>:raw',"$root/S$size";print {$f} $p->prg;close $f;
    }
    for my $spec (['ADD',$santa->edit(0,1)],['EDIT',$santa->edit(1,1)],['CHECK',$santa->check_page(2,1)],
                  ['MENU',$model->listing(1)],['FORM',$model->sign(1)],['RECEIPT',$model->error('LOCAL FIXTURE RECEIPT','list_1')]) {
        no warnings 'redefine';
        local *PETSGI::BASIC::Program::prg=sub {
            my $p=shift;
            # Capture the HTTP command bytes on disk and read a canned status on a second file.
            for my $line (@{$p->lines}) {
                $line->[1]='ZU$="":TG$="ABCDEF123456"' if $line->[0]==6;
                $line->[1]='D$="FORM"' if $line->[0]==900;
                $line->[1]='Z$=D$' if $line->[0]==910;
                $line->[1]='Z$="WRITE"' if $line->[0]==810;
                $line->[1]='OPEN 2,U,1,Z$:IF ST<>0 THEN 850' if $line->[0]==811;
                $line->[1]='D$="RECEIPT":GOTO 910' if $line->[0]==830;
            }
            $p->line(818,'CLOSE 2:OPEN 2,U,0,"REPLY"') if (grep {$_->[0]==816} @{$p->lines}) && !grep {$_->[0]==818} @{$p->lines};
            return $orig->($p);
        };
        my $prg=PETSGI::Target::IECForms->render($spec->[1],target=>$t,url=>'http://example.test/form.cgi',tag=>'abcdef123456');
        open my $f,'>:raw',"$root/$spec->[0]";print {$f} $prg;close $f;
    }
}

use strict;
use warnings;
use File::Path qw(make_path);
use PETSGI::App::IECForms;
use PETSGI::Target::C128Cache;
use PETSGI::App::IECLab;
my $dir=shift or die 'output directory';
make_path($dir);
my $s=PETSGI::App::Santa->new(db=>"$dir/santa.sqlite");$s->initialize;$s->seed;
my $g=PETSGI::App::Guestbook->new(db=>"$dir/guest.sqlite",platform=>'c128',interface=>'meatloaf');$g->initialize;
for my $i (1..20) {my $h=$g->sign(1)->{form}{submit}{hidden};
    die 'seed' unless PETSGI::App::IECForms->write_form($g,'guestbook',
        join(',', 'SIGN', 1,$h->{nonce},sprintf('VISITOR %02d',$i),'MERRY CHRISTMAS','FROM C128')."\r")==200}
my $orig=\&PETSGI::BASIC::Program::prg;
for my $pair (['SANTA',$s,'santa'],['GUEST',$g,'guestbook']) {
    my ($file,$app,$kind)=@$pair;my $dest="$dir/$file";make_path($dest);
    my $root=PETSGI::App::IECForms->snapshot($app,'menu',1,$kind);
    my $id=$root->{records}[1]{id};
    my $detail=($kind eq 'santa'?'child_':'entry_').$id.'_1';
    my @spec=([$file,'menu','','abcdef123456'],['C_LIST_3','list_3','abcdef123456','123456abcdef'],
      ['C_'.uc($detail),$detail,'123456abcdef','abcdefabcdef'],
      ['C_LIST_1','list_1','abcdefabcdef','fedcba654321']);
    for my $e (@spec) {
        my ($name,$selector,$incoming,$tag)=@$e;
        my $d=PETSGI::App::IECForms->snapshot($app,$selector,1,$kind);
        my $bytes;
        {
            no warnings 'redefine';
            local *PETSGI::BASIC::Program::prg=sub {
                my $p=shift;
                for my $line (@{$p->lines}) { $line->[1]='Z$=LEFT$(D$,LEN(D$)-13)' if $line->[0]==910 }
                return $orig->($p);
            };
            $bytes=PETSGI::Target::C128Cache->render($d,target=>'c128',app=>$kind,generation=>$d->{generation},
                url=>'http://example.test/form.cgi',tag=>$tag,selector=>$selector,incoming=>$incoming);
        }
        open my $f,'>:raw',"$dest/$name" or die $!;print {$f} $bytes;close $f;
    }
    # C_LIST_1 exists only for the R refresh after Back. A page 2
    # reload or ordinary detail Back cannot silently pass as a hit.
    my $d=PETSGI::App::IECForms->snapshot($app,'list_3');
    my $bytes=PETSGI::Target::IECForms->render($d,target=>'c128',url=>'http://example.test/form.cgi',tag=>'123456abcdef');
    open my $f,'>:raw',"$dest/P_LIST_3" or die $!;print {$f} $bytes;close $f;
    open $f,'>:raw',"$dest/REUCACHE" or die $!;
    print {$f} PETSGI::App::IECLab::_c128_reucache();close $f;
}

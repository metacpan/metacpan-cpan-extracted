use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);
sub slurp {
    open my $f,'<:raw',$_[0] or die "$_[0]: $!";
    local $/; return <$f>;
}
my $catalog=decode_json(slurp('web/applications.json'));
my $out=tempdir(CLEANUP=>1);
is system($^X,'tools/build-web.pl','--output',$out),0,'generate site from catalog';
my @pages=('index.html',map {"$_->{id}/index.html"} @{$catalog->{platforms}});
for my $page (@pages) {
    is slurp("$out/$page"),slurp("web/public/$page"),"$page reproducible";
}
for my $app (@{$catalog->{apps}}) {
    ok -f "cgi-bin/$app->{cgi}", "$app->{cgi} packaged";
    like slurp("$out/index.html"),qr{\Q$app->{cgi}\E},"$app->{id} on home page";
}
for my $file (qw(dist.ini cpanfile MANIFEST.SKIP AGENTS.md docs/ARCHITECTURE.md docs/BINDINGS.md docs/SHARED-HOSTING.md docs/RELEASE-HANDOFF.md docs/PETDISK-FILE-SERVICE.md docs/WEB-PORTAL.md web/templates/page.html web/public/assets/petsgi.css web/public/assets/x16-santa.png web/public/pet40/petdisk-max/PETDISK.CFG.example web/public/pet40/petdisk-max/PETDISK-WRITE.CFG.example tools/make-petdisk-demo.pl tools/test-pet-guestbook-rom.py tools/make-pet-guestbook-zip.py client/pet40/petdisk-max/README.md client/pet40/petdisk-max/guestbook-bootstrap.pl docs/PET-GUESTBOOK.md web/public/pet40/petdisk-max/PETDISK-GUESTBOOK.CFG web/public/pet40/petdisk-max/PETSGI-GUESTBOOK.bat web/public/assets/pet-guestbook.png)) {
    ok -f $file,"$file included";
}
like slurp("$out/index.html"),qr{cgi-bin/web/santa\.cgi},"Santa live view";
like slurp("$out/index.html"),qr{<a href="cgi-bin/x16/serialcard/guestbook\.cgi">Sign on X16</a>},"sign links to native instructions";
like slurp("$out/index.html"),qr{<a href="cgi-bin/pet40/petdisk-max/guestbook\.cgi">Sign on PET</a>},'PET sign links to instructions';
my $cfg=slurp("$out/pet40/petdisk-max/PETDISK-GUESTBOOK.CFG");
like $cfg,qr{^8,[^\n]+/guestbook\.cgi$}m,'Guestbook substitutes unit 8';
like $cfg,qr{^9,[^\n]+/santa-write\.cgi$}m,'Guestbook preserves writable Santa';
is scalar(grep {/^\d+,/} split /\n/,$cfg),4,'only four VICE network units';
unlike $cfg,qr{/petdisk\.cgi},'file service not double mapped';
like slurp("$out/pet40/petdisk-max/PETSGI-GUESTBOOK.bat"),qr{-petdiskmaxwrite8 -petdiskmaxwrite9},'enabled writes on both application disks';
done_testing;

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
my $devices=decode_json(slurp('web/devices.json'));
my @pages=('index.html','shared-hosting/index.html','devices/index.html',
    (map {"devices/$_->{id}/index.html"} @$devices),map {"$_->{id}/index.html"} @{$catalog->{platforms}});
for my $page (@pages) {
    is slurp("$out/$page"),slurp("web/public/$page"),"$page reproducible";
}
my %device=map { $_->{id} => $_ } @$devices;
is scalar(keys %device),3,'three current device integrations';
for my $d (@$devices) {
    my $path="devices/$d->{id}/index.html";
    my $html=slurp("$out/$path");
    like slurp("$out/index.html"),qr{href="\Q$path\E"}, "$d->{id} on homepage";
    like slurp("$out/devices/index.html"),qr{href="\Q$d->{id}\E/index[.]html"}, "$d->{id} in directory";
    like $html,qr{https://github[.]com/oodler577/p5-PETSGI/wiki/\Q$d->{wiki}\E"}, "$d->{id} links to technical wiki";
    like $html,qr{href="../../\Q$d->{demo}\E"}, "$d->{id} live CGI link";
    like $html,qr{downloads/standalone/\Q$d->{download}\E[.]cgi}, "$d->{id} standalone download";
    like $html,qr{What has been verified}, "$d->{id} evidence section";
    for my $link (@{$d->{links}}) {
        like $html,qr{\Q$link->[1]\E}, "$d->{id} upstream resource";
    }
}
for my $p (@{$catalog->{platforms}}) {
    ok exists($device{$p->{device}}), "$p->{id} has a known network device";
    like slurp("$out/$p->{id}/index.html"),qr{href="../../devices/\Q$p->{device}\E/index[.]html"}, "$p->{id} links device page";
    like slurp("$out/devices/$p->{device}/index.html"),qr{href="../../\Q$p->{id}\E/index[.]html"}, "$p->{id} linked back from device";
}
for my $app (@{$catalog->{apps}}) {
    ok -f "cgi-bin/$app->{cgi}", "$app->{cgi} packaged";
    like slurp("$out/index.html"),qr{\Q$app->{cgi}\E},"$app->{id} on home page";
    if ($app->{bootstrap}) {
        my $file="x16/meatloaf/$app->{bootstrap}";
        is slurp("$out/$file"),slurp("web/public/$file"),"$file reproducible";
        like slurp("$out/$file"),qr/\ALO[A]D"HTTP:\/\/[^"\n]+",10\nRUN\n\z/,"$file actual BASIC input lines";
    }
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
for my $shortcode (qw(X16HELLO X16PETSGI X16SANTA X16GUESTBOOK)) {
    like slurp("$out/index.html"),qr/ML:$shortcode/,"$shortcode on portal";
    like slurp("$out/x16/meatloaf/index.html"),qr/LOAD&quot;ML:$shortcode&quot;,10/,"$shortcode native commands";
}
for my $id (qw(vic20 c64 c64u c128)) {
    my $html=slurp("$out/$id/meatloaf/index.html");
    like $html,qr/Experimental/,"$id experimental label";
    like $html,qr/Powered by Perl PETSGI/,"$id attribution";
    like $html,qr{/PROBE[.]SEQ},"$id probe instructions";
}
my $standalone=decode_json(slurp('web/standalone-examples.json'));
for my $e (@$standalone) {
    like slurp("$out/shared-hosting/index.html"),qr{downloads/standalone/\Q$e->{id}\E\.cgi}, "$e->{id} downloadable";
    if ($e->{app}) {
        like slurp("$out/index.html"),qr{downloads/standalone/\Q$e->{id}\E\.cgi}, "$e->{id} homepage link";
        like slurp("$out/$e->{platform}/index.html"),qr{downloads/standalone/\Q$e->{id}\E\.cgi}, "$e->{id} platform link";
    }
}
like slurp("$out/shared-hosting/index.html"),qr{general-purpose.*planned but has not yet been released},'advanced packager status';
my $custom=tempdir(CLEANUP=>1);
is system($^X,'tools/build-web.pl','--origin','http://example.test','--output',$custom),0,'custom-host guide generated';
unlike slurp("$custom/index.html"),qr/ML:X16(?:HELLO|SANTA|GUESTBOOK|PETSGI)/,'custom portal omits demo shortcodes';
unlike slurp("$custom/x16/meatloaf/index.html"),qr/ML:X16(?:HELLO|SANTA|GUESTBOOK|PETSGI)/,'custom guide omits demo shortcodes';
unlike slurp("$custom/devices/meatloaf/index.html"),qr/ML:X16(?:HELLO|SANTA|GUESTBOOK|PETSGI)/,'custom device page omits reference shortcodes';
like slurp("$custom/devices/meatloaf/index.html"),qr{HTTP://EXAMPLE[.]TEST/CGI-BIN/X16/MEATLOAF/HELLO[.]CGI}, 'custom device page uses direct URL';
like slurp("$custom/x16/meatloaf/PETSGI-MEATLOAF-HELLO.bas"),qr/HTTP:\/\/EXAMPLE[.]TEST/,'custom host in bootstrap';
done_testing;

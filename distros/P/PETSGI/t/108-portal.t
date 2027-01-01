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
my $mailbox=slurp("$out/applications/guestbook/index.html");
for my $view (qw(40 80 postcard sign)) {
    my $asset="assets/c128-guestbook-$view.png";
    like $mailbox,qr/\Q$asset\E/,"C128 Guestbook $view preview linked";
    is substr(slurp("web/public/$asset"),0,8),"\x89PNG\r\n\x1a\n","$asset included";
}
for my $guide (qw(c64/meatloaf c128/meatloaf applications/santa applications/guestbook)) {
    like slurp("$out/$guide/index.html"),qr/SAVED SUCCESSFULLY\./,"$guide explains how to verify a save";
}
my @pages=('index.html','uci/index.html','about-for-ai.md','llms.txt','shared-hosting/index.html','devices/index.html',
    (map {"devices/$_->{id}/index.html"} @$devices),map {"$_->{id}/index.html"} @{$catalog->{platforms}});
for my $page (@pages) {
    is slurp("$out/$page"),slurp("web/public/$page"),"$page reproducible";
}
like slurp("$out/llms.txt"),qr{http://petsgi[.]org/about-for-ai[.]md},'llms.txt points to canonical guide';
like slurp("$out/about-for-ai.md"),qr{PETSGI[.]pm},'AI guide links main POD';
like slurp("$out/about-for-ai.md"),qr{standalone/meatloaf-files[.]cgi},'AI guide links bundled Meatloaf CGI';
like slurp("$out/about-for-ai.md"),qr{standalone/petdisk-files[.]cgi},'AI guide links bundled PETdisk CGI';
like slurp("$out/index.html"),qr{href="about-for-ai[.]md"},'AI guide discoverable on homepage';
like slurp("$out/devices/meatloaf/index.html"),qr{href="../../about-for-ai[.]md"},'AI guide linked on device pages';
for my $page (qw(applications/index.html applications/santa/index.html applications/guestbook/index.html
                  applications/conference/index.html applications/hello/index.html applications/status/index.html
                  applications/diagnostics/index.html develop/index.html)) {
    is slurp("$out/$page"),slurp("web/public/$page"),"$page reproducible";
}
like slurp("$out/applications/index.html"),qr{assets/filter-apps[.]js},'accessible directory filter';
like slurp("$out/applications/santa/index.html"),qr{assets/c128-santa[.]png},'actual C128 screenshot';
like slurp("$out/applications/guestbook/index.html"),qr{c64/meatloaf/guestbook[.]cgi},'C64 native guestbook setup';
for my $guide (qw(about-for-ai.md llms.txt)) {
    like slurp("$out/$guide"),qr{https?://petsgi[.]org/perl128[.]cgi}, "$guide links Perl128 downloads";
}
for my $page (qw(index.html c128/meatloaf/index.html devices/meatloaf/index.html)) {
    like slurp("$out/$page"),qr{href="/perl128[.]cgi"}, "$page links the public Perl128 CGI";
}
my $c128=slurp("$out/c128/meatloaf/index.html");
like $c128,qr{LOAD&quot;HTTP://PETSGI[.]ORG/PERL128[.]CGI&quot;,8\nRUN},'canonical native C128 menu command';
unlike $c128,qr{cgi-bin/perl128[.]cgi}i,'no internal Perl128 URLs in setup';
like $c128,qr{Perl128 menu supports 40 and 80 columns},'dual-display menu distinguished from the lab';
like $c128,qr{href="https://github[.]com/oodler577/perl128/wiki"},'Perl128 documentation';
for my $name (qw(MENU.PRG PERL128.PRG PERLDOC128.PRG PROVE128.PRG kit.d71 kit.d81 perl128.d81)) {
    like $c128,qr{href="/perl128[.]cgi/\Q$name\E"}, "Perl128 file link $name";
}
my %device=map { $_->{id} => $_ } @$devices;
is_deeply [sort keys %device],[qw(meatloaf petdisk-max ultimate x16-serialcard)],'current device integrations';
for my $d (@$devices) {
    my $path="devices/$d->{id}/index.html";
    my $html=slurp("$out/$path");
    like slurp("$out/index.html"),qr{href="\Q$path\E"}, "$d->{id} on homepage";
    like slurp("$out/devices/index.html"),qr{href="\Q$d->{id}\E/index[.]html"}, "$d->{id} in directory";
    like $html,qr{https://github[.]com/oodler577/p5-PETSGI/wiki/\Q$d->{wiki}\E"}, "$d->{id} links to technical wiki";
    like $html,qr{href="../../\Q$d->{demo}\E"}, "$d->{id} live CGI link";
    if ($d->{id} eq 'ultimate') {
        like $html,qr{downloads/ultimate/PETSGI[.]PRG},'Ultimate uses a local network client';
        unlike $html,qr{downloads/standalone/},'no standalone CGI advertised for Ultimate';
    } else {
        like $html,qr{downloads/standalone/\Q$d->{download}\E[.]cgi}, "$d->{id} standalone download";
    }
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
like slurp("$out/index.html"),qr{<a href="x16/guestbook">Sign on X16</a>},"sign links to native instructions";
like slurp("$out/index.html"),qr{<a href="pet/guestbook">Sign on PET</a>},'PET sign links to instructions';
my $cfg=slurp("$out/pet40/petdisk-max/PETDISK-GUESTBOOK.CFG");
like $cfg,qr{^8,[^\n]+/guestbook$}m,'Guestbook substitutes unit 8';
like $cfg,qr{^9,[^\n]+/santa-write$}m,'Guestbook preserves writable Santa';
is scalar(grep {/^\d+,/} split /\n/,$cfg),4,'only four VICE network units';
unlike $cfg,qr{/petdisk\.cgi},'file service not double mapped';
like slurp("$out/pet40/petdisk-max/PETSGI-GUESTBOOK.bat"),qr{-petdiskmaxwrite8 -petdiskmaxwrite9},'enabled writes on both application disks';
my @shortcode_apps=qw(hello conference status diagnostics santa guestbook);
for my $machine (qw(x16 c64 c128)) {
    my $unit=$machine eq 'x16' ? 10 : 8;
    my $guide=slurp("$out/$machine/meatloaf/index.html");
    my $conference=$machine eq 'x16' ? 'PETSGI' : 'CONF';
    my %expected;
    @expected{@shortcode_apps}=map {uc($machine).$_} ('HELLO',$conference,qw(STATUS PETSGIDIAG SANTA GUESTBOOK));
    my %actual=map {$_->{id}=>$_->{shortcode}}
        grep {$_->{platform} eq "$machine/meatloaf" && $_->{shortcode}} @{$catalog->{apps}};
    is_deeply \%actual,\%expected,"$machine registered application mappings";
    for my $id (@shortcode_apps) {
        my $code=$expected{$id};
        like slurp("$out/index.html"),qr{ML:$code</code>},"$code on portal";
        like slurp("$out/applications/$id/index.html"),qr{ML:$code</code>},"$code on application page";
        like $guide,qr{LOAD&quot;ML:$code&quot;,$unit\nRUN},"$code native commands";
    }
    unlike $guide,qr{Proposed shortcode|not registered},"$machine omits obsolete pending labels";
}
like slurp("$out/x16/meatloaf/index.html"),qr{X16HELLO.*conference[.]cgi/HELLO[.]PRG},'existing X16 Hello mapping';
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
for my $path ('index.html','devices/meatloaf/index.html',
              (map {"$_/meatloaf/index.html"} qw(x16 c64 c128)),
              (map {"applications/$_/index.html"} @shortcode_apps)) {
    unlike slurp("$custom/$path"),qr/ML:(?:X16|C64|C128)/,"custom $path omits reference shortcodes";
}
like slurp("$custom/devices/meatloaf/index.html"),qr{HTTP://EXAMPLE[.]TEST/CGI-BIN/X16/MEATLOAF/HELLO[.]CGI}, 'custom device page uses direct URL';
like slurp("$custom/x16/meatloaf/PETSGI-MEATLOAF-HELLO.bas"),qr/HTTP:\/\/EXAMPLE[.]TEST/,'custom host in bootstrap';
like slurp("$custom/c128/meatloaf/index.html"),qr{LOAD&quot;HTTP://EXAMPLE[.]TEST/PERL128[.]CGI&quot;,8},'custom host in Perl128 menu command';
like $c128,qr{id="reu-cache"},'native 1764 section anchor';
like $c128,qr{Press Y.*\$C000-\$FFFF.*16 KiB},'lease warning before opt-in';
like $c128,qr{LAST HIT TICKS.*includes redraw},'measurement boundary explained';
for my $page (qw(index.html applications/santa/index.html applications/guestbook/index.html applications/diagnostics/index.html)) {
    like slurp("$out/$page"),qr{c128/meatloaf/index[.]html#reu-cache}, "$page links to native cache and benchmarks";
}
for my $kind (qw(santa guestbook)) {
    like $c128,qr{href="http://petsgi[.]org/ml/c128/$kind/CACHE[.]PRG"}, "$kind optional cache download";
    like slurp("$custom/c128/meatloaf/index.html"),qr{LOAD&quot;HTTP://EXAMPLE[.]TEST/CGI-BIN/C128/MEATLOAF/\U$kind\E[.]CGI/CACHE[.]PRG&quot;,8\nRUN},"custom native $kind cache LOAD";
}
for my $name (qw(BENCH REU REUCACHE REUBENCH)) {
    like slurp("$out/c128/meatloaf/index.html"),qr{ml/c128/diagnostics/$name\.PRG},"native C128 $name link";
    like slurp("$custom/c128/meatloaf/index.html"),qr{http://example\.test/cgi-bin/c128/meatloaf/diagnostics\.cgi/$name\.PRG},"custom native C128 $name link";
    unlike slurp("$out/c64/meatloaf/index.html"),qr{diagnostics\.cgi/$name\.PRG},"C64 not offered native $name";
}
like slurp("$out/x16/serialcard/index.html"), qr{href="../../x16/hello"}, 'serialcard shortened hello';
like slurp("$out/x16/serialcard/index.html"), qr{href="../../x16/files"}, 'serialcard shortened files';
like slurp("$custom/x16/serialcard/index.html"), qr{href="../../cgi-bin/x16/serialcard/hello-world[.]cgi"}, 'custom host canonical URLs';
like slurp("$custom/pet40/petdisk-max/PETDISK-GUESTBOOK.CFG"),qr{8,example.test/cgi-bin/pet40/petdisk-max/guestbook[.]cgi},'custom PET config';
like slurp("$out/c128/meatloaf/index.html"), qr{HTTP://PETSGI[.]ORG/ML/C128/SANTA}, 'short C128 command';
my $uci=slurp("$out/uci/index.html");
like slurp("$out/index.html"),qr{href="uci/index[.]html"},'Ultimate hub on the portal';
like $uci,qr{src="[.][.]/assets/ultimate-menu[.]png".*VICE with simulated UCI},'menu capture states test boundaries';
is substr(slurp("web/public/assets/ultimate-menu.png"),0,8),"\x89PNG\r\n\x1a\n",'Ultimate menu capture included';
like $uci,qr{LOAD&quot;PETSGI&quot;,8\nRUN},'mount the local disk before LOAD';
like $uci,qr{LOAD&quot;PETSGI-UCI&quot;,8\nRUN},'dedicated BASIC launcher on the disk';
like $uci,qr{ftp://%ULT%/Temp/PETSGI-UCI.PRG},'FTP example uses volatile storage first';
like $uci,qr{assets/ultimate-basic[.]png},'actual generated BASIC screenshot';
my @uci_apps=qw(hello status conference santa guestbook diagnostics);
for my $page (qw(uci uci/c64u uci/c64 devices/ultimate)) {
    my $html=slurp("$out/$page/index.html");
    for my $file (qw(PETSGI-UCI.PRG PETSGI.PRG PETSGI.d64 PETSGI-0.008-Ultimate.zip PETSGI-0.008-Ultimate-Hardware.pdf)) {
        like $html,qr{downloads/ultimate/\Q$file\E"},"$page links $file";
    }
    unlike $html,qr{(?:LOAD&quot;(?:ML:|HTTP)|[?]download=1|/PROBE[.]SEQ)}, "$page distinguishes UCI data from IEC operations";
}
for my $machine (qw(c64u c64)) {
    my $guide=slurp("$out/uci/$machine/index.html");
    my $private=slurp("$custom/uci/$machine/index.html");
    my $hint=$machine eq 'c64u'?'U':'C';
    like $uci,qr{href="[.][.]/uci/$machine/index[.]html"}, "$machine profile in Ultimate hub";
    like $guide,qr{Press <kbd>$hint</kbd> for}, "$machine selects the correct profile";
    like $guide,qr{Command Interface.*Enabled}, "$machine connection setup";
    like $guide,qr{8 KiB of REU bank 0 at \$C000.+\$DFFF}, "$machine opt-in cache region";
    like $guide,qr{RETURN</kbd>.*receipt}, "$machine records how to recheck a write";
    like $guide,qr{<kbd>T</kbd>.*257 bytes.*4,096 bytes.*\$03.*<kbd>H</kbd>.*\$06}, "$machine TCP test and optional HTTP comparison";
    unlike $private,qr{href="[^"]*/uci/$machine/(?:hello|status|conference|santa|guestbook|diagnostics)"},'private hosts use canonical CGIs';
    like $private,qr{Rebuild it for your host},'no implicit custom server support in prebuilt client';
    my @records=grep {$_->{platform} eq "uci/$machine"} @{$catalog->{apps}};
    is_deeply [map {$_->{id}} @records],\@uci_apps, "$machine lists the six menu choices";
    is_deeply [map {$_->{menu_key}} @records],[1..6], "$machine menu positions";
    for my $id (@uci_apps) {
        my $prg=($id eq 'diagnostics'?'UCIDIAG':uc $id).'.PRG';
        like $guide,qr{href="../../downloads/ultimate/\Q$prg\E"}, "$machine $id individual client";
        like $guide,qr{href="../../uci/$machine/$id"}, "$machine $id short route";
        like slurp("$out/applications/$id/index.html"),qr{href="../../uci/$machine/$id"}, "$machine $id on application page";
        like $private,qr{href="../../cgi-bin/$machine/ultimate/$id[.]cgi"}, "$machine $id packaged CGI";
    }
}
my @aliases=sort(slurp("$out/index.html") =~ m{href="uci/([^"]+/[^".]+)"}g);
my @expected_uci=sort map {("c64/$_","c64u/$_")} @uci_apps;
is_deeply \@aliases,\@expected_uci,'only the twelve Ultimate data routes use /uci/';
for my $page (qw(devices/meatloaf c128/meatloaf c64/meatloaf c64u/meatloaf vic20/meatloaf x16/meatloaf)) {
    for my $dir ($out,$custom) {
        my $h=slurp("$dir/$page/index.html");
        like $h,qr{href="../../devices/meatloaf/serial-console/index[.]html"},"$page permanent setup link";
        like $h,qr{Meatloaf-Serial-Console-Setup},"$page wiki link";
    }
}
my $serial=slurp("$out/devices/meatloaf/serial-console/index.html");
like $serial,qr{<strong>Make sure your USB cable supports data transfer[.]</strong>},'prominent USB cable warning';
like $serial,qr{<pre>config devices[.]iec[.]10[.]enabled 1\nconfig load\niec</pre>},'device 10 setup fenced code';
like $serial,qr{PEEK\(186\)},'last LOAD device explained';
like $serial,qr{Start Serial Monitor},'browser primary';
like $serial,qr{115200,8,n,1,N},'PuTTY fallback';
like $serial,qr{America/Chicago},'timezone';
like $serial,qr{#10: drive +active},'actual power-cycle evidence';
like $serial,qr{https://github[.]com/idolpx/meatloaf/blob/},'upstream config references';
like $serial,qr{<table>},'rendered quick reference';
unlike $serial,qr{\x60\x60\x60},'no raw fences';
done_testing;

#!/usr/bin/env perl
use 5.016;
use strict;
use warnings;
use utf8;
use FindBin qw($Bin);
use File::Path qw(make_path);
use File::Basename qw(dirname);
use Getopt::Long qw(GetOptions);
use JSON::PP qw(decode_json);

my $web = "$Bin/../web";
my ($out,$origin) = ("$web/public", undef);
GetOptions('output=s'=>\$out,'origin=s'=>\$origin) or die "Invalid options\n";
sub read_file {
    my ($file,$mode)=@_;
    open my $fh,$mode,$file or die "$file: $!";
    local $/; return <$fh>;
}
my $data=decode_json(read_file("$web/applications.json",'<:raw'));
$origin //= $data->{origin};
$origin =~ s{/$}{};
die "Expected an HTTP origin, optionally with a site path\n"
    unless $origin =~ m{\Ahttp://[A-Za-z0-9.-]+(?::[0-9]{1,5})?(?:/[A-Za-z0-9_-]+)*\z};
(my $host=$origin)=~s{\Ahttp://}{};
my $template=read_file("$web/templates/page.html",'<:encoding(UTF-8)');
sub esc { my $v=shift // ''; $v=~s/&/&amp;/g;$v=~s/</&lt;/g;$v=~s/>/&gt;/g;$v=~s/"/&quot;/g;$v=~s/'/&#39;/g;return $v }
sub html_link { my ($href,$label,$class)=@_;return '<a href="'.esc($href).'"'.($class?' class="'.esc($class).'"':'').'>'.esc($label).'</a>' }
sub write_text {
    my ($name,$content)=@_; my $path="$out/$name";
    make_path(dirname($path));
    open my $fh,'>:encoding(UTF-8)',$path or die "$path: $!";
    print {$fh} $content; close $fh or die "$path: $!";
}
sub page {
    my ($name,$title,$body)=@_;
    my $root='../' x (()=$name =~ m{/}g);
    my %v=(title=>esc($title),root=>$root,body=>$body);
    (my $html=$template)=~s/\{\{(\w+)\}\}/$v{$1}/ge;
    write_text($name,$html);
}
sub connect_link { my ($a,$root)=@_;return html_link($root.'cgi-bin/'.$a->{cgi},'Connect / CGI','button') }
sub view_link {
    my ($a,$root)=@_;return '' unless $a->{view};
    return html_link($root.'cgi-bin/web/'.$a->{view}.'.cgi',$a->{view} eq 'santa'?"View Santa's List":"View Guest Book");
}
sub assets {
    my ($a,$root)=@_;
    return '' unless $a->{prg};
    return html_link($root.'downloads/'.$a->{zip},'ZIP').' '.'<a download href="'.esc($root.'downloads/'.$a->{prg}).'">PRG</a>';
}
sub app_table {
    my ($apps,$root)=@_;
    return '<div class="table-wrap"><table><thead><tr><th scope="col">Application</th><th scope="col">Connect and explore</th><th scope="col">Client</th></tr></thead><tbody>'.
        join('',map { '<tr><td><strong>'.esc($_->{title}).'</strong><br><small>'.esc($_->{description}).'</small></td><td class="links">'.connect_link($_,$root).' '.view_link($_,$root).'</td><td>'.($_->{prg}?assets($_,$root):$_->{unit}?'Device '.esc($_->{unit}).'<br>'.html_link($root.'cgi-bin/'.$_->{cgi}.'?file='.$_->{program}.'.PRG','Generated PRG'):'IEC client').'</td></tr>' } @$apps).
        '</tbody></table></div>';
}
my $home=qq{<section class="hero"><div><p class="kicker">Perl · Commodore · Native BASIC</p><h1>Applications for Commodore computers</h1><p class="lede">Choose a machine, download a client, and connect to live Perl CGI applications. PETSGI generates the BASIC programs your computer loads and runs.</p><div class="actions"><a class="button" href="#applications">Browse applications</a><a class="button secondary" href="#live">View live data</a></div></div><figure><img src="assets/x16-santa.png" alt="Santa's Good List running in the X16 emulator" width="624" height="464"><figcaption>A shared SQLite application running as native X16 BASIC.</figcaption></figure></section>
<section id="applications"><h2>Choose your machine and connection</h2><div class="grid">};
for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    $home.='<article class="card"><p class="status">'.esc($p->{status}).'</p><h3>'.esc($p->{machine}).'</h3><strong>'.esc($p->{interface}).'</strong><p>'.esc($p->{description}).'</p>'.html_link("$p->{id}/index.html",scalar(@apps).(@apps==1?' application':' applications').' & setup','button').'</article>';
}
$home.=q{</div></section><section id="live"><h2>Explore live applications</h2><div class="grid">
<article class="card"><h3>Santa's Good List</h3><p>Read the shared fictional ledger. Add and edit letters from the X16 or write-enabled PET client.</p><div class="actions"><a class="button" href="cgi-bin/web/santa.cgi">View Santa's List</a><a href="cgi-bin/x16/serialcard/santa.cgi">Connect on X16</a><a href="cgi-bin/pet40/petdisk-max/santa-write.cgi">Connect on PET</a></div></article>
<article class="card"><h3>Christmas Guestbook</h3><p>Read the shared community guestbook. Leave a greeting from the X16 or write-enabled PET client.</p><div class="actions"><a class="button" href="cgi-bin/web/guestbook.cgi">View Guest Book</a><a href="cgi-bin/x16/serialcard/guestbook.cgi">Sign on X16</a><a href="cgi-bin/pet40/petdisk-max/guestbook.cgi">Sign on PET</a></div></article>
</div></section><section><h2>All applications by platform</h2>};
for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    $home.='<h3>'.esc($p->{tag}).'</h3>'.app_table(\@apps,'');
}
$home.='<h2>Legacy and diagnostic URLs</h2><p class="muted">Kept for older clients. Use the platform-specific URLs for new applications.</p><ul>'.
 join('',map {'<li>'.html_link('cgi-bin/'.$_->{cgi},$_->{title}).'</li>'} @{$data->{legacy}}).'</ul></section>';
page('index.html','Application directory',$home);

for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    my $root='../../';
    my $body='<p class="kicker">'.esc($p->{interface}).'</p><h1>'.esc($p->{machine}).'</h1><p class="lede">'.esc($p->{description}).'</p><p class="status">'.esc($p->{status}).'</p>';
    if ($p->{guide} eq 'x16') {
        $body.=q{<h2>Hardware and emulator</h2><p>Use the physical Serial &amp; ESP32 Network Card, or the R49 serial-network overlay in <a href="https://github.com/retrodores/x16-for-all-time/releases">X16 For All Time</a>. Select the serial card, 8 MHz 65C02 and 2 MB banked RAM. Emulator testing covers the demo applications; physical card testing is separate.</p>
<div class="actions"><a class="button" href="../../downloads/PETSGI-X16-ALL.zip">All X16 demo clients</a><a href="../../downloads/x16net.bin">x16net.bin driver</a><a href="https://github.com/oodler577/x16-emulator/releases/tag/serial-network-v0.2.1">R49 serial-network overlay</a><a href="https://github.com/retrodores/x16net">x16net project</a></div>
<h2>Run an application</h2><ol><li>Extract the app ZIP to a writable directory with its matching x16net.bin. Use that directory as the emulator filesystem, or copy both files to your hardware SD card.</li><li>Start the application PRG. Press Return at the welcome screen. To change endpoints, press U, type the HTTP CGI URL, then Return. Return again to connect.</li><li>For the physical card, configure networking using its firmware instructions. Use the corresponding PRG on your SD card.</li></ol><pre>x16emu -rom rom.bin -serialcard -fsroot . -prg PETSGI-X16.PRG -run</pre><p class="notice">The client loads executable BASIC and needs plain HTTP with valid binary Content-Length. Connect only to trusted endpoints.</p>};
    } elsif ($p->{guide} eq 'pet') {
        my $cfg="8,$host/cgi-bin/pet40/petdisk-max/petdisk.cgi\n9,$host/cgi-bin/pet40/petdisk-max/santa.cgi\n10,$host/cgi-bin/pet40/petdisk-max/conference.cgi\n11,$host/cgi-bin/pet40/petdisk-max/pilot.cgi\nssid,Your2.4GHzNetwork\npassword,YourWifiPassword\n";
        (my $write=$cfg)=~s{/santa\.cgi}{/santa-write.cgi};
        write_text("$p->{id}/PETDISK.CFG.example",$cfg);write_text("$p->{id}/PETDISK-WRITE.CFG.example",$write);
        (my $guestbook=$write)=~s{/petdisk\.cgi}{/guestbook.cgi};
        write_text("$p->{id}/PETDISK-GUESTBOOK.CFG",$guestbook);
        write_text("$p->{id}/PETSGI-GUESTBOOK.bat",join("\r\n",
          '@echo off','cd /d "%~dp0"',
          'start "" xpet.exe -default -model 4032 -directory "." -logfile PETSGI-GUESTBOOK.log -petdiskmaxcfg PETDISK-GUESTBOOK.CFG -petdiskmaxwrite8 -petdiskmaxwrite9',''));
        $body.=q{<h2>Hardware and emulator</h2><p>Connect PETdisk MAX to a Commodore PET with IEEE-488. Follow <a href="https://github.com/bitfixer/petdisk-max">Bitfixer's original hardware, power and microSD setup</a>. Use a 40-column BASIC 4.0 PET for these generated demos. The modified VICE PET 4032 emulator integrates the device firmware.</p>
<div class="actions"><a class="button" href="https://github.com/oodler577/vice-petdisk-max/releases/download/petdisk-max-0.1.0-beta.2/VICE-PETdisk-MAX-win64.zip">Download VICE beta 2 (Windows)</a><a href="https://github.com/oodler577/vice-petdisk-max/wiki">VICE PETdisk MAX instructions</a></div>
<h2>Configure your network disks</h2><p>Save the following as PETDISK.CFG in the firmware's configuration location. Replace the Wi-Fi placeholders on real hardware. VICE ignores those entries. Network lines omit the http:// prefix. Keep your actual credentials private. VICE supports network units 8–11. The sample uses unit 8 for the file service; on physical hardware replace that line with 8,SD0 to use the local SD card instead.</p>}.
        '<pre>'.esc($cfg).'</pre>'.q{<p><a href="PETDISK.CFG.example">Download read-only configuration</a> · <a href="PETDISK-WRITE.CFG.example">Download write-enabled configuration</a></p>
<p>Restart the device or emulator. For read-only VICE use PETSGI-FIRMWARE.bat. For the writable Santa use PETDISK-WRITE.CFG and PETSGI-SANTA-WRITE.bat, enabling writes on unit 9 only. Replace the old unit 9 mapping instead of adding a second one. Verify that the packaged script points at the selected configuration.</p><pre>LOAD"$",10
LIST
LOAD"HELLO",10
RUN

LOAD"START",11
RUN

LOAD"SANTA",9
RUN

LOAD"$",8
LIST
LOAD"HELLO",8
RUN</pre><p class="notice">VICE beta 2 supports the opt-in OPEN/PRINT#/CLOSE sequential form transaction. General BASIC SAVE and physical write interoperability are not certified by this demo.</p>
<h2>Sign the Christmas Guestbook on PET</h2>
<p>Read and sign the same guestbook as the X16. Since VICE supports units 8–11, the Guestbook configuration replaces the read-only file service on unit 8 and retains Santa (write-enabled), conference and pilot on 9–11. Download and extract the complete Windows Guestbook ZIP below, then run PETSGI-GUESTBOOK.bat. The ZIP includes the VICE beta 2 PET executable, DLLs, ROMs and runtime data. No separate VICE installation is required.</p>
<div class="actions"><a class="button" href="../../downloads/PETSGI-PET-GUESTBOOK.zip">Complete PET Guestbook ZIP (Windows)</a><a href="PETSGI-GUESTBOOK.bat" download>Guestbook Windows launcher</a><a href="PETDISK-GUESTBOOK.CFG" download>Guestbook CFG</a><a href="../../cgi-bin/pet40/petdisk-max/guestbook.cgi">Guestbook connection guide</a><a href="../../cgi-bin/web/guestbook.cgi">View Guest Book</a></div>
<pre>LOAD"GUESTBOOK",8
RUN</pre>
<p>Up/down and Return read a greeting; A signs, N/P page, R reloads, Q quits. Enter a nickname and one or two greeting lines, then Y to sign. DEL erases and left-arrow cancels. The screen confirms a server receipt. Keep your real Wi-Fi credentials private on physical hardware.</p>
<figure><img class="shot" src="../../assets/pet-guestbook.png" alt="PET 4032 guestbook receipt confirming a greeting was saved" width="640" height="400"><figcaption>Verified firmware-backed VICE signing with a disposable demo database.</figcaption></figure>
<h2>Use Perl in place of petdisk.php</h2><p>The <a href="https://github.com/bitfixer/petdisk-max/blob/main/www/petdisk.php">original PHP service</a> by Bitfixer serves network files. PETSGI includes a Perl CGI work-alike for PRG, SEQ and D64 access, directory and size queries, ranged reads, TIME and writes. The public unit 8 is read-only. For your own installation point PETSGI_PETDISK_ROOT at a dedicated private file directory; explicit private write configuration is documented in the project wiki. The PHP and Perl implementations have different security checks and error handling.</p>};
    } else {
        $body.=q{<h2>Experimental access</h2><p>Use a Meatloaf-compatible IEC network device. See the <a href="https://github.com/oodler577/p5-PETSGI/wiki/Platforms-and-Access">project access-method notes</a>. The Perl service supports directory and file requests. This page intentionally lists only the existing conference endpoint. No working emulator setup or physical interoperability is claimed.</p>};
    }
    $body.='<h2>Applications</h2>'.app_table(\@apps,$root).'<h2>Build your own application</h2><p>Install <code>cpanm PETSGI</code> and read <a href="https://metacpan.org/pod/PETSGI::Manual::QuickStart">the quick start</a>. Use the matching platform CGI source in the release archive and the <a href="https://github.com/oodler577/p5-PETSGI/wiki">wiki</a> to deploy it.</p>';
    page("$p->{id}/index.html",$p->{tag},$body);
}

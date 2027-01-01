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
my $demo_shortcodes;
my ($out,$origin) = ("$web/public", undef);
GetOptions('output=s'=>\$out,'origin=s'=>\$origin,'demo-shortcodes!'=>\$demo_shortcodes) or die "Invalid options\n";
sub read_file {
    my ($file,$mode)=@_;
    open my $fh,$mode,$file or die "$file: $!";
    local $/; return <$fh>;
}
my $data=decode_json(read_file("$web/applications.json",'<:raw'));
my $devices=decode_json(read_file("$web/devices.json",'<:raw'));
my %device=map { $_->{id} => $_ } @$devices;
my $standalone=decode_json(read_file("$web/standalone-examples.json",'<:raw'));
my %by_app=map { $_->{app} => $_ } grep {$_->{app}} @$standalone;
my $reference=$data->{origin};
$demo_shortcodes //= !defined($origin) || $origin eq $data->{origin};
$origin //= $data->{origin};
delete $_->{shortcode} for grep { !$demo_shortcodes } @{$data->{apps}};
$origin =~ s{/$}{};
die "Expected an HTTP origin, optionally with a site path\n"
    unless $origin =~ m{\Ahttp://[A-Za-z0-9.-]+(?::[0-9]{1,5})?(?:/[A-Za-z0-9_-]+)*\z};
(my $host=$origin)=~s{\Ahttp://}{};
my ($perl128)=grep { $_->{id} eq 'perl128' } @{$data->{apps}};
die "Missing Perl128 portal entry\n" unless $perl128 && $perl128->{public_path} && $perl128->{menu};
# Root-mounted CGI aliases follow the public site prefix, even for --origin with a path.
(my $prefix=$origin)=~s{^http://[^/]+}{};
my $suite=$prefix.$perl128->{public_path};
my $template=read_file("$web/templates/page.html",'<:encoding(UTF-8)');
sub esc { my $v=shift // ''; $v=~s/&/&amp;/g;$v=~s/</&lt;/g;$v=~s/>/&gt;/g;$v=~s/"/&quot;/g;$v=~s/'/&#39;/g;return $v }
sub html_link { my ($href,$label,$class)=@_;return '<a href="'.esc($href).'"'.($class?' class="'.esc($class).'"':'').'>'.esc($label).'</a>' }
sub write_text {
    my ($name,$content)=@_; my $path="$out/$name";
    make_path(dirname($path));
    open my $fh,'>:encoding(UTF-8)',$path or die "$path: $!";
    print {$fh} $content; close $fh or die "$path: $!";
}
# The canonical machine-readable guides are static Markdown, not generated
# from the application catalog. Include them in alternate output roots.
for my $guide (qw(about-for-ai.md llms.txt)) {
    write_text($guide,read_file("$web/public/$guide",'<:encoding(UTF-8)'));
}
sub page {
    my ($name,$title,$body)=@_;
    my $root='../' x (()=$name =~ m{/}g);
    my %v=(title=>esc($title),root=>$root,body=>$body);
    (my $html=$template)=~s/\{\{(\w+)\}\}/$v{$1}/ge;
    write_text($name,$html);
}
# Render the deliberately small Markdown subset used by the serial guide.
# Escape all prose and code; only explicitly authored HTTP links are links.
sub guide_inline {
    my ($s)=@_;
    my $out='';
    while ($s =~ /\A(.*?)((?:\[([^\]]+)\]\((https?:\/\/[^ )]+)\))|(?:\*\*([^*]+)\*\*)|(?:`([^`]+)`))/s) {
        my ($pre,$link,$label,$href,$bold,$code)=($1,$2,$3,$4,$5,$6);
        my $len=length($pre)+length($link);
        $out.=esc($pre);
        $out.=defined($href)?html_link($href,$label):defined($bold)?'<strong>'.esc($bold).'</strong>':'<code>'.esc($code).'</code>';
        substr($s,0,$len,'');
    }
    return $out.esc($s);
}
sub serial_guide {
    my @lines=split /\n/,read_file("$Bin/../docs/MEATLOAF-SERIAL-CONSOLE.md",'<:encoding(UTF-8)');
    my $html='';
    while (@lines) {
        my $l=shift @lines;
        next if $l eq '';
        if ($l =~ /^(`{3})\w*$/) {
            my @code;push @code,shift @lines while @lines && $lines[0] ne '```';
            die 'unclosed guide fence' unless @lines;
            shift @lines;$html.='<pre>'.esc(join("\n",@code)).'</pre>';
        } elsif ($l =~ /^(#{1,3}) (.*)$/) {
            my $n=length($1);$html.="<h$n>".guide_inline($2)."</h$n>";
        } elsif ($l =~ /^\|/) {
            my @rows=($l);push @rows,shift @lines while @lines && $lines[0]=~/^\|/;
            $html.='<div class="table-wrap"><table>';
            for my $i (0..$#rows) {
                next if $rows[$i]=~/^\|[\s|:-]+$/;
                my @cells=split /\|/,$rows[$i];shift @cells;
                my $tag=$i?'td':'th';
                $html.='<tr>'.join('',map {s/^\s+|\s+$//g;"<$tag>".guide_inline($_)."</$tag>"} @cells).'</tr>';
            }
            $html.='</table></div>';
        } elsif ($l =~ /^(?:- |\d+\. )/) {
            my $list=$l =~ /^-/ ? 'ul':'ol';
            my @items=($l);push @items,shift @lines while @lines && $lines[0]=~/^(?:- |\d+\. )/;
            $html.="<$list>".join('',map {s/^(?:- |\d+\. )//;'<li>'.guide_inline($_).'</li>'} @items)."</$list>";
        } else {
            $html.='<p>'.guide_inline($l).'</p>';
        }
    }
    return $html;
}
sub serial_setup_link {
    my ($root)=@_;
    return '<section><h2>Configuring your Meatloaf</h2><p>Keep a physical floppy drive on device 8 and assign Meatloaf to device 10. Learn how to use the built-in browser serial console or PuTTY, check network settings and correct the time zone.</p>'.
        html_link($root.'devices/meatloaf/serial-console/index.html','Meatloaf Serial Console Setup','button').' '.
        html_link('https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf-Serial-Console-Setup','Wiki guide').'</section>';
}
sub device_link {
    my ($p,$root)=@_;
    my $d=$device{$p->{device}} or die "Unknown device for $p->{id}\n";
    return html_link($root.'devices/'.$d->{id}.'/index.html','About '.$d->{title});
}
# Only the reference VPS guarantees these Apache mappings.
my $short_urls=$origin eq $reference;
sub cgi_path {
    my ($cgi)=@_;
    return 'cgi-bin/'.$cgi unless $short_urls;
    if ($cgi =~ m{\A([^/]+)/meatloaf/([a-z0-9-]+)\.cgi\z}) { return "ml/$1/$2" }
    if ($cgi =~ m{\A(c64u?)/ultimate/(hello|status|conference|santa|guestbook|diagnostics)\.cgi\z}) {
        return "uci/$1/$2";
    }
    if ($cgi =~ m{\Apet40/petdisk-max/([a-z0-9-]+)\.cgi\z}) { return "pet/$1" }
    if ($cgi =~ m{\Ax16/serialcard/([a-z0-9-]+)\.cgi\z}) {
        my %short=('hello-world'=>'hello',x16files=>'files',wikipedia=>'wiki',conference=>'conf');
        return 'x16/'.($short{$1}//$1);
    }
    return 'cgi-bin/'.$cgi;
}
sub connect_link {
    my ($a,$root)=@_;
    return html_link($prefix.$a->{public_path},'Downloads and setup','button') if $a->{public_path};
    my $path=cgi_path($a->{cgi});
    my $label=$a->{menu_key} ? 'Browser guide' : 'Connect / CGI';
    my $link=html_link($root.$path,$label,'button');
    return $path eq 'cgi-bin/'.$a->{cgi} ? $link : $link.' '.html_link($root.'cgi-bin/'.$a->{cgi},'Original CGI');
}
sub view_link {
    my ($a,$root)=@_;return '' unless $a->{view};
    return html_link($root.'cgi-bin/web/'.$a->{view}.'.cgi',$a->{view} eq 'santa'?"View Santa's List":"View Guest Book");
}
sub assets {
    my ($a,$root)=@_;
    return '' unless $a->{prg};
    if ($a->{menu_key}) {
        (my $name=$a->{prg})=~s{.*/}{};
        return html_link($root.'downloads/'.$a->{prg},$name).' '.html_link($root.'downloads/'.$a->{zip},'ZIP');
    }
    return html_link($root.'downloads/'.$a->{zip},'ZIP').' '.'<a download href="'.esc($root.'downloads/'.$a->{prg}).'">PRG</a>';
}
sub shortcode {
    my ($a)=@_;
    return '' unless $a->{shortcode};
    return '<br><small>Shortcode: <code>ML:'.esc($a->{shortcode}).'</code></small>';
}
sub iec_client {
    my ($a,$root)=@_;
    return html_link("$prefix$a->{public_path}/$a->{menu}",'Menu PRG') if $a->{menu};
    return html_link($root.cgi_path($a->{cgi}).'?download=1','Generated PRG').
        ($a->{bootstrap}?' · '.html_link($root.'x16/meatloaf/'.$a->{bootstrap},'BASIC bootstrap'):'');
}
sub standalone_link {
    my ($a,$root)=@_;
    my $e=$by_app{$a->{cgi}} or return '';
    return '<br><small>'.html_link("$reference/downloads/standalone/$e->{id}.cgi",'Single-file CGI download').
        ' · '.html_link($root.'shared-hosting/index.html#examples','Deploy it').
        ($e->{configure_directory}?' (directory required)':$e->{id} eq 'x16-conference'?' (intro only)':$e->{id} eq 'x16-serial-music'?' (music only)':'').'</small>';
}
# Both Ultimate profiles use the same locally installed client. The CGI
# supplies records, so the application links point at the packaged PRGs.
sub ultimate_downloads {
    my ($root)=@_;
    my $base=$root.'downloads/ultimate/';
    my ($entry)=grep { $_->{platform} eq 'uci/c64u' && $_->{id} eq 'hello' } @{$data->{apps}};
    my $links='<div class="actions">'.
        html_link($base.'PETSGI-UCI.PRG','Download PETSGI-UCI.PRG','button').' '.
        html_link($base.'PETSGI.PRG','PETSGI.PRG for forms','button secondary').' '.
        html_link($root.'downloads/'.$entry->{zip},'ZIP with source','button secondary').' '.
        html_link($base.'PETSGI.d64','Disk image (D64)').' '.
        html_link($base.'PETSGI-0.008-Ultimate-Hardware.pdf','PETSGI.PRG test sheet (PDF)').'</div>';
    $links.='<p class="notice">The reference client connects to petsgi.org. Rebuild it for your host and CGI paths before distributing it here.</p>' unless $short_urls;
    return $links;
}
sub ultimate_loader {
    my ($prefix)=@_;
    my $guide=q{<section id="ftp"><h2>Install PETSGI-UCI.PRG without USB</h2>
<p>Use the loader to run BASIC programs generated by Perl. Every menu choice brings a fresh program into RAM. No temporary disk file is needed.</p>
<ol class="uci-steps"><li>Connect the Ultimate and PC to a trusted LAN. Open the C64U menu with <kbd>C=</kbd> + <kbd>RESTORE</kbd> or press the middle button on the Ultimate-II+. Note the IP address.</li>
<li>Press <kbd>F2</kbd>. Enable <strong>Command Interface</strong> under Memory and <strong>FTP File Service</strong> under Network Services &amp; Timezone or Network Settings. Save the settings.</li>
<li>In Windows Command Prompt change the example IP to your Ultimate’s address. If you set a Network Password, add <code>--user petsgi</code> to both FTP commands to get a password prompt.</li></ol>
<pre>set "ULT=192.168.1.64"
curl.exe -fsS -o PETSGI-UCI.PRG https://petsgi.org/downloads/ultimate/PETSGI-UCI.PRG
curl.exe -fsS --disable-epsv -T PETSGI-UCI.PRG ftp://%ULT%/Temp/PETSGI-UCI.PRG
curl.exe -fsS --disable-epsv -o CHECK.PRG ftp://%ULT%/Temp/PETSGI-UCI.PRG
fc.exe /b PETSGI-UCI.PRG CHECK.PRG</pre>
<p>Expect identical files. Open <strong>Disk File Browser</strong>, select <strong>Temp</strong>, then <strong>PETSGI-UCI.PRG</strong> and <strong>Run</strong>. Turn off FTP after transfer. It sends credentials in clear text.</p>
<p><strong>Temp clears on power loss.</strong> For a persistent copy, replace <code>/Temp/</code> with <code>/Flash/</code> in both FTP commands if Flash is listed, writable, has room and the filename is free. Check again after power cycling.</p>
<details><summary>Starting from the D64 instead</summary><p>Mount the disk image as drive 8 and type</p><pre>LOAD&quot;PETSGI-UCI&quot;,8
RUN</pre></details>
<h2>Try a BASIC page</h2><div class="uci-intro"><div>
<p>Choose <kbd>U</kbd> for C64 Ultimate or <kbd>C</kbd> for the cartridge. Look for <strong>PETSGI PROGRAMS</strong>. Use <kbd>1</kbd> for Hello, <kbd>2</kbd> for the clock and <kbd>R</kbd> to refresh the time. Use <kbd>B</kbd> for the menu.</p>
<p>Choose <kbd>3</kbd> and press <kbd>N</kbd>, <kbd>N</kbd>, <kbd>P</kbd> to return to slide two. Choose <kbd>4</kbd> or <kbd>5</kbd> to read the latest letter or postcard. Use <strong>PETSGI.PRG</strong> for writes and diagnostics.</p>
<p>Press <kbd>L</kbd> at startup or <kbd>U</kbd> in the downloaded menu for URL entry. Try <code>PETSGI.ORG/UCI/C64U/PRG?P=2</code> or <code>PETSGI.ORG/UCI/C64/PRG?P=2</code>. Press <kbd>Q</kbd> to return to BASIC, then enter <code>PRINT 2+2</code>.</p>};
    for my $m (qw(c64u c64)) {
        my $url=$short_urls?"uci/$m/prg":"cgi-bin/$m/ultimate/prg.cgi";
        $guide.=html_link($prefix.$url, $m eq 'c64u'?'C64U CGI guide':'C64 + II+ CGI guide').' ';
    }
    $guide.='</div>';
    if (-f "$web/public/assets/ultimate-basic.png") {
        $guide.='<figure><img class="shot" src="'.$prefix.'assets/ultimate-basic.png" alt="PETSGI PROGRAMS with choices from Hello World to Christmas Guestbook"><figcaption>Generated BASIC running in VICE with simulated UCI.</figcaption></figure>';
    }
    return $guide.'</div><p class="notice">The loader checks a restricted BASIC format. Plain HTTP cannot authenticate a server. Use trusted hosts only. The generated pages need the resident loader.</p></section>';
}

sub ultimate_setup {
    my ($p)=@_;
    my $built_in=$p->{id} eq 'uci/c64u';
    my ($key,$other,$label,$machine)= $built_in
        ? ('U','c64','C64 + Ultimate-II+','c64u')
        : ('C','c64u','Commodore 64 Ultimate','c64');
    my $network=$built_in
        ? q{Connect Ethernet, or open the system menu with <kbd>C=</kbd> + <kbd>RESTORE</kbd> and use <strong>Wi-Fi Network Setup</strong>. With DHCP, check that the active IP address is no longer 0.0.0.0.}
        : q{Power down the C64 before fitting the cartridge. Connect Ethernet to the Ultimate-II+ and turn the C64 on. Press the middle cartridge button to open the menu. Check for an active IP address.};
    my $body=ultimate_downloads('../../').
        html_link('../../uci/index.html#ftp','Install the BASIC loader via FTP and test it').' '.
        q{<h2>Connect and start PETSGI.PRG</h2><ol class="uci-steps"><li>}.$network.q{</li>
<li>Open the configuration menu with <kbd>F2</kbd> (<kbd>SHIFT</kbd> + <kbd>F1</kbd>). Under Memory, set <strong>Command Interface</strong> to <strong>Enabled</strong>. Leave SoftIEC and remote-control services alone. Use normal C64 speed, 1 MHz.</li>
<li>Copy <code>PETSGI.PRG</code> to a USB drive, select it in the Ultimate file browser and run it. The single file contains all six choices. Or mount <code>PETSGI.d64</code> on drive 8 and enter both lines at READY.
<pre>LOAD&quot;PETSGI&quot;,8
RUN</pre></li>}.
        qq{<li>Check the profile at startup. Press <kbd>$key</kbd> for }.esc($p->{machine}).q{. Select <kbd>1</kbd> for Hello. Look for <strong>HELLO FROM PERL!</strong> and the right machine. Use <kbd>B</kbd> to return, then <kbd>2</kbd> for Status. Press <kbd>R</kbd> to refresh the UTC clock.</li></ol>
<p>For another connection, see }.
        html_link("../$other/index.html",$label).' or '.html_link("../../$machine/meatloaf/index.html",'Meatloaf over IEC').'.</p>';
    return $body;
}
sub ultimate_tests {
    my ($root)=@_;
    return q{<section id="checks"><h2>What to try next</h2>
<p>In a list, use the cursor keys and <kbd>RETURN</kbd> to open an entry. Use <kbd>N</kbd> and <kbd>P</kbd> to page, <kbd>B</kbd> to go back and <kbd>R</kbd> to refresh. Press <kbd>Q</kbd> at the menu to quit.</p>
<p class="notice"><strong>These are public applications.</strong> The client sends data over plain HTTP. Use fictional names and public greetings only. Press <kbd>RUN/STOP</kbd> to cancel a form.</p>
<div class="grid uci-cards">
<article class="card"><h3><kbd>4</kbd> Santa’s Good List</h3><p>Press <kbd>A</kbd> to add a letter. Confirm with <kbd>Y</kbd>. On the saved letter, press <kbd>C</kbd> then <kbd>Y</kbd> for each of two checks. Edit a toy with <kbd>E</kbd> and verify that both checks reset. Visit the workshop with <kbd>W</kbd>.</p>}.
        html_link($root.'cgi-bin/web/santa.cgi','View the public list').q{</article>
<article class="card"><h3><kbd>5</kbd> Christmas Guestbook</h3><p>Press <kbd>A</kbd> to sign with a nickname. Confirm once with <kbd>Y</kbd>. Reopen the entry and check that your greeting appears once under the right machine.</p>}.
        html_link($root.'cgi-bin/web/guestbook.cgi','View the guestbook').q{</article></div>
<p>Unsure if a save worked? Press <kbd>RETURN</kbd> at the uncertain result to check the original receipt. Look in the browser before trying another submission.</p>
<h3><kbd>6</kbd> Network diagnostics</h3>
<p>Press <kbd>T</kbd> and record the ticks for Hello, 257 bytes and 4,096 bytes. Expect three <strong>PASS</strong> results over TCP ($03). If offered, <kbd>H</kbd> then <kbd>Y</kbd> repeats only Hello through the firmware’s HTTP target ($06). Older firmware may lack this option. All six apps use TCP.</p>
<h3><kbd>3</kbd> Conference and optional REU cache</h3>
<p>Browse Conference once with the cache off. Press <kbd>N</kbd>, <kbd>N</kbd>, <kbd>P</kbd>. Record the TCP ticks on page two. If your RAM expansion unit (REU) has disposable space, return to the menu and repeat with caching. The return to page two should show REU ticks. Press <kbd>R</kbd> for a fresh copy over TCP.</p>
<p class="notice"><strong>Pressing Y after K overwrites 8 KiB of REU bank 0 at $C000–$DFFF.</strong> Leave the cache off to preserve that memory. Only opt in with <kbd>K</kbd> then <kbd>Y</kbd> if you can lose those contents.</p>
<h3>When a check fails</h3><p>If the interface is missing, recheck the Memory setting. If Hello fails, verify the IP address, DNS and outbound access to TCP port 80. Note the firmware build, profile, Wi-Fi or Ethernet, last key and exact message. A working link in a modern browser checks a different path.</p></section>};
}
sub app_table {
    my ($apps,$root)=@_;
    return '<div class="table-wrap"><table><thead><tr><th scope="col">Application</th><th scope="col">Connect and explore</th><th scope="col">Client</th></tr></thead><tbody>'.
        join('',map { '<tr><td>'.($_->{menu_key}?'<kbd>'.esc($_->{menu_key}).'</kbd> ':'').'<strong>'.esc($_->{title}).'</strong><br><small>'.esc($_->{description}).'</small></td><td class="links">'.connect_link($_,$root).' '.view_link($_,$root).shortcode($_).standalone_link($_,$root).'</td><td>'.($_->{prg}?assets($_,$root):$_->{unit}?'Device '.esc($_->{unit}).'<br>'.html_link($root.'cgi-bin/'.$_->{cgi}.'?file='.$_->{program}.'.PRG','Generated PRG'):iec_client($_,$root)).'</td></tr>' } @$apps).
        '</tbody></table></div>';
}
my $home=qq{<section class="hero"><div><p class="kicker">Perl · Commodore · Native BASIC</p><h1>Applications for Commodore computers</h1><p class="lede">Choose a machine, download a client, and connect to live Perl CGI applications. Perl can send a BASIC program to run or data for a local application to display.</p><div class="actions"><a class="button" href="applications/index.html">Browse applications</a><a class="button secondary" href="uci/index.html">C64U &amp; Ultimate-II+</a><a class="button secondary" href="$suite">Perl128 for C128</a><a class="button secondary" href="#live">View live data</a><a class="button secondary" href="shared-hosting/index.html">Host your own CGI</a></div></div><figure><img src="assets/x16-santa.png" alt="Santa's Good List running in the X16 emulator" width="624" height="464"><figcaption>A shared SQLite application running as native X16 BASIC.</figcaption></figure></section>
<section id="applications"><h2>Choose your machine and connection</h2><div class="grid">};
for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    $home.='<article class="card"><p class="status">'.esc($p->{status}).'</p><h3>'.esc($p->{machine}).'</h3><strong>'.esc($p->{interface}).'</strong><p>'.esc($p->{description}).'</p>'.html_link("$p->{id}/index.html",scalar(@apps).(@apps==1?' application':' applications').' & setup','button').'<p>'.device_link($p,'').'</p></article>';
}
$home.='</div></section><section id="devices"><h2>Network devices</h2><p>Learn how PETSGI connects Commodore disk and network operations to HTTP applications, with upstream project links and test evidence.</p><div class="grid">';
for my $d (@$devices) {
    $home.='<article class="card"><h3>'.esc($d->{title}).'</h3><p>'.esc($d->{interface}).'</p><p>'.esc($d->{summary}).'</p>'.html_link("devices/$d->{id}/index.html",'Device overview','button').'</article>';
}
$home.=q{</div></section><section id="live"><h2>Explore live applications</h2><div class="grid">
<article class="card"><h3>Santa's Good List</h3><p>Read the shared fictional ledger. Add and edit letters from the X16, PET, C64, C64U or C128.</p><div class="actions"><a class="button" href="cgi-bin/web/santa.cgi">View Santa's List</a><a href="cgi-bin/x16/serialcard/santa.cgi">Connect on X16</a><a href="cgi-bin/pet40/petdisk-max/santa-write.cgi">Connect on PET</a><a href="cgi-bin/c64/meatloaf/santa.cgi">C64 / GO64</a><a href="cgi-bin/c128/meatloaf/santa.cgi">C128</a> <a href="uci/index.html">C64U or Ultimate-II+</a> <a href="c128/meatloaf/index.html#reu-cache">Optional 1764 cache</a></div></article>
<article class="card"><h3>Christmas Guestbook</h3><p>Read the shared community guestbook. Leave a greeting from the X16, PET, C64, C64U or C128. New greetings show the submitting client.</p><div class="actions"><a class="button" href="cgi-bin/web/guestbook.cgi">View Guest Book</a><a href="cgi-bin/x16/serialcard/guestbook.cgi">Sign on X16</a><a href="cgi-bin/pet40/petdisk-max/guestbook.cgi">Sign on PET</a><a href="cgi-bin/c64/meatloaf/guestbook.cgi">C64 / GO64</a><a href="cgi-bin/c128/meatloaf/guestbook.cgi">C128</a> <a href="uci/index.html">C64U or Ultimate-II+</a> <a href="c128/meatloaf/index.html#reu-cache">Optional 1764 cache</a></div></article>
</div></section><section><h2>All applications by platform</h2>};
if ($short_urls) {
    $home =~ s{href="cgi-bin/((?:x16/serialcard|pet40/petdisk-max|[^/]+/meatloaf)/[a-z0-9-]+\.cgi)"}{'href="'.cgi_path($1).'"'}ge;
    $home.='<p>Short URLs use /x16/ for the serial card, /ml/ for Meatloaf, /pet/ for PETdisk MAX and /uci/ for Ultimate networking. Original CGI paths still work. Use HTTP on vintage clients and HTTPS in your browser.</p>';
}
for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    $home.='<h3>'.esc($p->{tag}).'</h3>'.app_table(\@apps,'');
}
$home.='<h2>Legacy and diagnostic URLs</h2><p class="muted">Kept for older clients. Use the platform-specific URLs for new applications.</p><ul>'.
 join('',map {'<li>'.html_link('cgi-bin/'.$_->{cgi},$_->{title}).'</li>'} @{$data->{legacy}}).'</ul></section>';
page('index.html','Application directory',$home);

# App-first directory complements the established machine-first paths.
my %group;
for my $a (@{$data->{apps}}) {
    push @{$group{$a->{view} || $a->{id}}},$a;
}
my %platform=map {$_->{id}=>$_} @{$data->{platforms}};
my $browse=q{<h1>Application directory</h1><p class="lede">Pick an application, then the computer and network device you use. Find the setup steps and downloads for your connection.</p><div class="actions"><label for="filter-apps">Filter applications</label><input id="filter-apps" type="search" placeholder="e.g. C128, Santa, PET"><span id="filter-count" role="status"></span></div><div class="grid" id="app-cards">};
for my $id (sort keys %group) {
    my @apps=@{$group{$id}};
    my $title=$apps[0]{title};
    my $intro=$apps[0]{description};
    if ($id eq 'diagnostics') {
        $title='Network diagnostics';
        $intro='Check a Meatloaf IEC transfer or test a native Ultimate TCP connection.';
    } elsif ($id eq 'hello') {
        $intro='Make a first request and read a greeting from the server.';
    } elsif ($id eq 'conference') {
        $title='Conference demo';
        $intro='Explore the conference examples with the disk or menu for your computer.';
    }
    my $names=join(', ',map {$platform{$_->{platform}}{tag}} @apps);
    $browse.='<article class="card"><h2>'.esc($title).'</h2><p>'.esc($intro).'</p><p>'.esc($names).'</p>'.html_link("$id/index.html",'Setup and downloads','button').'</article>';
    my $body='<h1>'.esc($title).'</h1><p class="lede">'.esc($intro).'</p>';
    $body.='<div class="actions">'.view_link($apps[0],'../../').'</div>' if $apps[0]{view};
    if ($id eq 'santa') {
        $body.=q{<h2>Native program previews</h2><p>Both C64 and C128 feature a festive Good List, two-check indicators, letter stationery and a workshop progress report. The C64 cursor repaints only two rows; native C128 updates the selection and preview without clearing the entire display. Use either 40 or 80 columns in native BASIC 7. The 1764 is optional.</p><div class="screen-grid"><figure><img class="shot" src="../../assets/c128-santa-40.png" width="384" height="272" alt="Festive Santa Good List on C128 VIC-IIe"><figcaption>C128 · 40-column ledger</figcaption></figure><figure><img class="shot" src="../../assets/c128-santa.png" width="856" height="288" alt="Festive Santa Good List and side-by-side preview on C128 VDC"><figcaption>C128 · 80-column ledger and preview</figcaption></figure><figure><img class="shot" src="../../assets/c128-santa-letter.png" width="384" height="272" alt="Letter to Santa with two check marks on C128"><figcaption>C128 · Letter to Santa</figcaption></figure><figure><img class="shot" src="../../assets/c128-santa-workshop.png" width="384" height="272" alt="Santa workshop statistics and colored readiness bar on C128"><figcaption>C128 · Workshop report</figcaption></figure><figure><img class="shot" src="../../assets/c64-santa.png" width="384" height="272" alt="Santa's Good List in C64 BASIC on stock VICE"><figcaption>C64 · festive 40-column ledger</figcaption></figure></div><p class="muted">Stock VICE screenshots with fictional local fixture records.</p>};
    }
    if ($id eq 'guestbook') {
        $body.=q{<h2>Christmas post on the C128</h2>
<p>Move the cursor to read a greeting. BASIC 7 shows the postcard below the mailbox in 40 columns or beside it in 80. The mailbox keeps its stationery visible during cursor moves and cached page changes. You can browse two pages and find a nickname with <kbd>F</kbd> without another disk read. Press <kbd>RETURN</kbd> for the full card or <kbd>A</kbd> to sign. No REU is required.</p>
<div class="screen-grid">};
        for my $shot (
            ['40',384,272,'40 columns · Mailbox with a greeting below the list and a Christmas tree'],
            ['80',856,288,'80 columns · Mailbox and postcard side by side at the North Pole Post Office'],
            ['postcard',856,288,'80 columns · An open card with the sender’s computer and UTC time'],
            ['sign',384,272,'40 columns · Signing with a nickname and up to two lines of text']
        ) {
            my ($name,$w,$h,$desc)=@$shot;
            $body.=qq{<figure><img class="shot" src="../../assets/c128-guestbook-$name.png" width="$w" height="$h" alt="$desc"><figcaption>$desc</figcaption></figure>};
        }
        $body.='</div><p class="muted">Stock VICE screenshots with fictional local greetings.</p>';
    }
    if ($id eq 'guestbook' || $id eq 'santa') {
        $body.=q{<h2>Saving with Meatloaf on C64, GO64 and C128</h2><p>Load a fresh copy from the links below using the actual Meatloaf unit. C64 and native C128 capture the last LOAD unit; use device 10 to keep a physical floppy drive on 8. RUN immediately. <a href="../../devices/meatloaf/serial-console/index.html">Meatloaf Serial Console Setup</a>. Press <kbd>Y</kbd> once to confirm. Wait for <strong>SAVED SUCCESSFULLY.</strong> on the returned card or letter. If the outcome is unknown, press <kbd>RETURN</kbd> to check just the receipt. Check the list before trying again. Use fictional names and public messages only.</p>};
    }
    $body.='<h2>Choose your computer and interface</h2>';
    for my $a (@apps) {
        my $p=$platform{$a->{platform}};
        $body.='<section><h3>'.esc($p->{tag}).'</h3><p class="status">'.esc($p->{status}).'</p><p>'.esc($a->{description}).'</p><div class="actions">'.connect_link($a,'../../').' '.assets($a,'../../').' '.standalone_link($a,'../../').'</div>'.shortcode($a).'<p>'.html_link('../../'.$p->{id}.'/index.html','Platform instructions');
        if ($p->{guide} eq 'ultimate') {
            $body.=' · '.html_link('../../uci/index.html','Ultimate menu and disk image').' · Menu key <kbd>'.esc($a->{menu_key}).'</kbd>';
        }
        if ($p->{id} eq 'c128/meatloaf' && $id =~ /\A(?:santa|guestbook|diagnostics)\z/) {
            $body.=' · '.html_link('../../c128/meatloaf/index.html#reu-cache','Optional 1764 cache and benchmarks');
        }
        $body.='</p></section>';
    }
    $body.='<p><a href="../index.html">All applications</a></p>';
    page("applications/$id/index.html",$title,$body);
}
$browse.='</div><script src="../assets/filter-apps.js" defer></script>';
page('applications/index.html','Browse applications',$browse);
my $dev=q{<h1>Develop with PETSGI</h1><p class="lede">Generate native BASIC programs and implement application logic in Perl CGI. The target, binding, model and rendering layer stay separate.</p><div class="grid"><article class="card"><h2>Try a single CGI</h2><p>Upload a reviewed self-contained example to a Perl CGI host.</p><a href="../shared-hosting/index.html">Shared hosting walkthrough and downloads</a></article><article class="card"><h2>Build from CPAN</h2><pre>cpanm PETSGI</pre><a href="https://metacpan.org/pod/PETSGI::Manual::QuickStart">Quick start</a> · <a href="https://metacpan.org/pod/PETSGI::Manual::Keywords">Keywords</a></article><article class="card"><h2>Extend a real application</h2><p>Use the repository CGI, tests and model; database examples require optional DBI and DBD::SQLite.</p><a href="https://github.com/oodler577/p5-PETSGI/tree/main/cgi-bin">CGI examples</a> · <a href="https://github.com/oodler577/p5-PETSGI/wiki">Wiki</a></article><article class="card"><h2>Agent-assisted development</h2><p>Give your agent the project guide and the exact target hardware. Review generated code and verify each claim on that machine.</p><a href="../about-for-ai.md">Context for AI</a> · <a href="https://github.com/oodler577/p5-PETSGI/blob/main/AGENTS.md">AGENTS.md</a></article></div><h2>Compatibility evidence</h2><p>HTTP and PRG validation, stock emulator tests, network-enabled emulator tests and physical hardware tests are distinct. <a href="../devices/meatloaf/index.html">Meatloaf</a> · <a href="../c64/meatloaf/index.html">C64 / GO64</a> · <a href="../c128/meatloaf/index.html">C128</a> · <a href="../uci/index.html">Ultimate TCP client</a>.</p>};
page('develop/index.html','Develop',$dev);

my $device_home=q{<h1>Network devices</h1><p class="lede">PETSGI began with PETdisk MAX and Meatloaf: familiar Commodore disk commands become HTTP requests, and a Perl CGI answers with a native program or data. The X16 serialcard uses an explicit HTTP loader instead. The C64 Ultimate and Ultimate-II+ cartridge have a native TCP interface that delivers data to a local client.</p><div class="grid">};
my $wiki='https://github.com/oodler577/p5-PETSGI/wiki/';
my @ultimate=grep {$_->{guide} eq 'ultimate'} @{$data->{platforms}};
my $uci=q{<section class="uci-intro"><div><p class="kicker">PETSGI 0.008 · 40 columns · 1 MHz</p>
<h1>Get online with your Ultimate</h1>
<p class="lede">Run new BASIC programs from petsgi.org with PETSGI-UCI.PRG. Use PETSGI.PRG to sign the Guestbook, visit Santa’s workshop and test your connection.</p>}.
    ultimate_downloads('../').'</div>';
# Leave a clean single-column layout in source trees without the emulator capture.
if (-f "$web/public/assets/ultimate-menu.png") {
    $uci.='<figure><a href="../assets/ultimate-menu.png"><img class="shot" src="../assets/ultimate-menu.png" alt="The C64 menu with numbered choices from Hello World to UCI Diagnostics"></a><figcaption>Menu captured in VICE with simulated UCI.</figcaption></figure>';
}
$uci.=q{</section><p>Both programs use the Ultimate Command Interface (UCI) to call a Perl CGI over TCP. You need a working network and the Command Interface setting enabled. No second computer, Meatloaf or firmware modification is required.</p>
<h2>Which setup do you have?</h2><div class="grid uci-cards">};
for my $p (@ultimate) {
    my $key=$p->{id} eq 'uci/c64u'?'U':'C';
    my $setup=$key eq 'U'?'C64U setup':'Ultimate-II+ setup';
    $uci.='<article class="card"><h3><kbd>'.$key.'</kbd> '.esc($p->{machine}).'</h3><p>'.esc($p->{description}).'</p>'.
        html_link('../'.$p->{id}.'/index.html',$setup,'button secondary').'</article>';
}
$uci.='</div><p class="status">Experimental · Tests on both physical setups are pending.</p>'.
    ultimate_loader('../').
    '<h2>Forms and diagnostics with PETSGI.PRG</h2><p>Run PETSGI.PRG from the Ultimate file browser. If you prefer a disk, mount PETSGI.d64 on drive 8 and type these two lines.</p><pre>LOAD&quot;PETSGI&quot;,8
RUN</pre>'.
    '<p>Select your machine with <kbd>U</kbd> for C64U or <kbd>C</kbd> for C64 with the cartridge. Press <kbd>1</kbd> for a live greeting, then try <kbd>2</kbd> for server status. For a connection check, run '.
    html_link('../downloads/ultimate/UCIDIAG.PRG','UCIDIAG.PRG').' or press <kbd>6</kbd> at the menu.</p>'.
    '<p class="notice">The client uses plain HTTP. Keep private details out of the public lists. Start with the optional REU cache off.</p>'.
    '<div class="actions">'.html_link('../devices/ultimate/index.html','How UCI works').' '.
    html_link($wiki.$device{ultimate}{wiki},'Technical wiki and hardware checks').' '.
    html_link('https://github.com/oodler577/p5-PETSGI/tree/ultimate-008/client/ultimate','Client source').'</div>';
page('uci/index.html','Ultimate network applications',$uci);

for my $d (@$devices) {
    my @platforms=grep {$_->{device} eq $d->{id}} @{$data->{platforms}};
    die "No platform for $d->{id}" unless @platforms;
    $device_home.='<article class="card"><h2>'.esc($d->{title}).'</h2><p>'.esc($d->{summary}).'</p>'.html_link("$d->{id}/index.html",'Device details','button').' '.html_link($wiki.$d->{wiki},'Technical wiki').'</article>';
    my $root='../../';
    my $body='<p>'.html_link('../index.html','All network devices').'</p><p class="kicker">'.esc($d->{interface}).'</p><h1>'.esc($d->{title}).'</h1><p class="lede">'.esc($d->{summary}).'</p><div class="actions">'.
        html_link($wiki.$d->{wiki},'Technical wiki and maintainer notes','button').' '.html_link($root.$d->{demo},'Try a live CGI','button secondary').'</div>'.
        '<h2>Why PETSGI uses this device</h2><p>'.esc($d->{why}).'</p><pre>'.esc($d->{flow}).'</pre>'.
        '<h2>What crosses the HTTP boundary</h2><div class="table-wrap"><table><thead><tr><th>Client operation</th><th>HTTP request</th><th>Response</th></tr></thead><tbody>';
    for my $row (@{$d->{operations}}) {
        $body.='<tr>'.join('',map {'<td>'.esc($_).'</td>'} @$row).'</tr>';
    }
    $body.='</tbody></table></div><h2>Try it</h2><p>'.esc($d->{setup}).'</p>';
    # ML: registration belongs to the reference origin, never a custom portal.
    my $commands=$d->{commands};
    if ($d->{id} eq 'meatloaf') {
        my $direct='LOAD"'.uc($origin.'/'.cgi_path('x16/meatloaf/hello.cgi')).'",10'."\nRUN";
        $commands=$demo_shortcodes ? "$commands\n\n$direct" : $direct;
    }
    $body.='<pre>'.esc($commands).'</pre><h3>Machine-specific setup and applications</h3><ul>';
    for my $p (@platforms) {
        $body.='<li>'.html_link($root.$p->{id}.'/index.html',$p->{machine}).' — '.esc($p->{status}).'</li>';
    }
    if ($d->{id} eq 'meatloaf') {
        $body.='<li>'.html_link($suite,'Perl128 for C128').' — 40- and 80-column menu, PRGs and disk images</li>';
    }
    $body.='</ul>';
    $body.=serial_setup_link($root) if $d->{id} eq 'meatloaf';
    $body.='<h2>What has been verified</h2><p class="notice">'.esc($d->{evidence}).'</p>';
    if ($d->{id} eq 'ultimate') {
        $body.='<h2>Get the programs</h2>'.ultimate_downloads($root).
            html_link($root.'uci/index.html#ftp','Install the BASIC loader via FTP').
            '<p>'.html_link($root.'uci/index.html','Choose your Ultimate setup').'</p>';
    } else {
        $body.='<h2>Run your own CGI</h2><p>'.html_link("$reference/downloads/standalone/$d->{download}.cgi",$d->{download_name},'button').' '.html_link($root.'shared-hosting/index.html#examples','Deployment instructions').' '.html_link("$reference/cgi-bin/standalone/$d->{download}.cgi",'Live standalone information').'</p>';
    }
    if ($d->{id} eq 'meatloaf' || $d->{id} eq 'petdisk-max') {
        $body.='<p>The single-file file service uses a dedicated directory and defaults to read-only. It is an independent Perl implementation of the device-facing protocol, not a public shared disk or the original PHP code.</p>';
    }
    $body.='<h2>Upstream and developer resources</h2><ul>';
    for my $l (@{$d->{links}}) {
        $body.='<li>'.html_link($l->[1],$l->[0]).'</li>';
    }
    $body.='<li>'.html_link($wiki.$d->{wiki},'PETSGI technical wiki, protocol and test notes').'</li></ul>';
    page("devices/$d->{id}/index.html",$d->{title},$body);
}
$device_home.='</div><p>Calypsocard remains a future access method.</p>';
page('devices/index.html','Network devices',$device_home);
page('devices/meatloaf/serial-console/index.html','Meatloaf Serial Console Setup',serial_guide());
my $starter=q{<p class="kicker">Shared hosting · No shell or CPAN required</p><h1>Run your first PETSGI CGI</h1><p class="lede">Upload one Perl file to a web host that supports CGI, check its output in your browser, then LOAD and RUN it on your Commander X16.</p>
<div class="actions"><a class="button" href="http://petsgi.org/downloads/PETSGI-HELLO-CGI.zip">Download starter ZIP</a><a class="button secondary" href="http://petsgi.org/cgi-bin/starter/hello.cgi?setup=1">Try the reference setup page</a><a href="http://petsgi.org/downloads/hello.cgi.txt" download="hello.cgi">Standalone CGI source</a></div>
<h2>Upload and check</h2><ol><li>Confirm your hosting provider supports Perl CGI and standard Perl 5.16 or later. Extract the ZIP locally.</li><li>Open the hosting File Manager. Upload <code>hello.cgi</code> to your site's CGI-enabled directory, often <code>public_html/cgi-bin</code>.</li><li>Set permissions to 755: owner read/write/execute, group and others read/execute. Do not use 777. Retain Unix LF line endings; change the first line only if your host specifies another Perl interpreter.</li><li>Open your own <code>http://YOUR-DOMAIN/cgi-bin/hello.cgi?setup=1</code> in a browser. Click Run connection check. It checks HTTP status, binary Content-Type, exact lengths, compression and X16 BASIC links. No CPAN or database is required.</li><li>Enable native Meatloaf in X16 For All Time. At READY, type the LOAD and RUN commands displayed on your setup page, adjusting unit 10 if needed.</li></ol>
<pre>LOAD"HTTP://YOUR-DOMAIN/CGI-BIN/HELLO.CGI",10
RUN</pre><p>Expected: HELLO FROM YOUR OWN WEB HOST! and POWERED BY PERL PETSGI. The serialcard loader also accepts the plain HTTP CGI URL via its URL editor.</p>
<h2>HTTP versus HTTPS</h2><p class="notice">The petsgi.org reference service offers HTTPS for browsers and compatible clients, and continues to offer HTTP without redirects for vintage clients. HTTP has no encryption or authenticated server identity; use it only for public, non-sensitive demos. HTTPS protects connections when certificates are validated. The serialcard loader requires HTTP, PETdisk MAX examples use HTTP, and Meatloaf TLS support depends on the device and firmware. The X16 emulator successfully loaded the standalone starter from an independent HTTPS shared host (x16files.com). Do not force HTTPS redirects until the actual client has been tested. Never enter sensitive or personal information into the HTTP demo.</p>
<h2>Troubleshooting</h2><ul><li>Raw Perl source: remove the script and ask your host to enable CGI.</li><li>403/500: check CGI support, 755 permissions, Perl path/version and the host's error log.</li><li>Browser works, LOAD fails: verify binary output, Content-Length, redirects, DNS, protocol and IEC unit. A browser pass is not an emulator or hardware pass.</li></ul>
<h2>For application authors</h2><p>Edit the two text lines in <code>sub greeting</code> near the end of the script; leave the embedded modules intact. For larger applications install PETSGI in a local Perl library. The curated build tool generates only the published examples. A general-purpose single-file application generator is planned but has not yet been released. See the <a href="https://github.com/oodler577/p5-PETSGI/blob/main/docs/SHARED-HOSTING.md">complete shared-hosting guide</a> and <a href="https://github.com/oodler577/p5-PETSGI/wiki">wiki</a>.</p>};
$starter.='<section id="examples"><h2>Single-file CGI examples</h2><p>Choose a prebuilt CGI for your target. Each download contains the application and its reviewed pure-Perl dependencies. No additional Perl modules are required at runtime on a standard supported Perl. The two file services require a directory of approved files. These are server CGIs, not emulator/client ZIPs.</p><div class="table-wrap"><table><thead><tr><th>Machine / interface</th><th>Application</th><th>Download</th></tr></thead><tbody>';
for my $e (@$standalone) {
    $starter.='<tr><td>'.esc($e->{platform}).'</td><td><strong>'.esc($e->{title}).'</strong>'.
        ($e->{notes}?'<br><small>'.esc($e->{notes}).'</small>':'').'</td><td>'.
        html_link("$reference/downloads/standalone/$e->{id}.cgi","$e->{id}.cgi",'button').
        ' '.html_link("$reference/cgi-bin/standalone/$e->{id}.cgi",'Try / instructions').'</td></tr>';
}
$starter.='</tbody></table></div><h3>Run your uploaded application</h3><p>Upload the downloaded .cgi with permission 755; open its URL in a browser for machine-specific instructions. Meatloaf: LOAD the exact CGI URL, then RUN. Serialcard: use the matching client PRG and its URL editor. PETdisk MAX: map the CGI in PETDISK.CFG and LOAD the named program on its configured device. Use HTTP for clients that do not support TLS.</p><h3>PHP-protocol file services</h3><p>Download meatloaf-files.cgi or petdisk-files.cgi. In File Manager create an administrator-controlled directory outside the public web root, place only approved files in it, then edit the CGI configuration at the end: replace <code>/home/ACCOUNT/petsgi-files</code> with your absolute directory path. Keep <code>$allow_write = 0</code> for public use. On the PET map unit 8 and use LOAD "$",8; on Meatloaf use a directory URL ending in / or the full URL of a named PRG. Never point the service at your whole account or enable writes on public endpoints. <a href="https://github.com/oodler577/p5-PETSGI/wiki/Shared-Hosting">Full configuration and upstream protocol details</a>.</p></section>';
$starter.='<section id="advanced"><h2>Advanced: build these examples</h2><p>From the extracted PETSGI source archive (0.003 or later), install the reviewed build-only dependencies listed in <a href="https://github.com/oodler577/p5-PETSGI/blob/main/docs/STANDALONE-EXAMPLES.md">the build guide</a>. Run:</p><pre>perl tools/pack-examples.pl --output ./standalone</pre><p>The command builds only the curated examples. A general-purpose tool to generate single-file PETSGI applications is planned, but has not yet been released. SQLite/XS, remote readers, and arbitrary application data are not embedded by this example builder.</p></section>';
$starter.='<p>'.html_link('../devices/index.html','Choose a network device and access method').'</p>';
page('shared-hosting/index.html','Host your own CGI',$starter);

for my $p (@{$data->{platforms}}) {
    my @apps=grep {$_->{platform} eq $p->{id}} @{$data->{apps}};
    my $root='../../';
    my $body='<p class="kicker">'.esc($p->{interface}).'</p><h1>'.esc($p->{machine}).'</h1><p class="lede">'.esc($p->{description}).'</p><p class="status">'.esc($p->{status}).'</p><p>'.device_link($p,$root).'</p>';
    $body.=serial_setup_link($root) if $p->{device} eq 'meatloaf';
    if ($p->{guide} eq 'ultimate') {
        $body='<div class="uci-machine">'.$body.ultimate_setup($p);
        $body.='<h2>Applications</h2><p>Press the number in the main menu, or download the individual PRG. Each browser guide explains its CGI.</p>'.
            app_table(\@apps,$root).ultimate_tests($root).
            '<div class="actions">'.html_link('../index.html','All Ultimate downloads').' '.
            html_link($wiki.$device{ultimate}{wiki},'Technical wiki and test notes').' '.
            html_link('https://github.com/oodler577/p5-PETSGI/tree/ultimate-008/client/ultimate','Build the client').'</div></div>';
        page("$p->{id}/index.html",$p->{tag},$body);
        next;
    }
    if ($p->{id} eq 'c64/meatloaf' || $p->{id} eq 'c64u/meatloaf') {
        my ($machine)=split '/', $p->{id};
        $body.='<p>Using the Ultimate network directly? '.html_link($root."uci/$machine/index.html",'Open the native TCP setup').'.</p>';
    }
    if ($p->{guide} eq 'x16') {
        $body.=q{<h2>Hardware and emulator</h2><p>Use the physical Serial &amp; ESP32 Network Card, or the R49 serial-network overlay in <a href="https://github.com/retrodores/x16-for-all-time/releases">X16 For All Time</a>. Select the serial card, 8 MHz 65C02 and 2 MB banked RAM. Emulator testing covers the demo applications; physical card testing is separate.</p>
<div class="actions"><a class="button" href="../../downloads/PETSGI-X16-ALL.zip">All X16 demo clients</a><a href="../../downloads/x16net.bin">x16net.bin driver</a><a href="https://github.com/oodler577/x16-emulator/releases/tag/serial-network-v0.2.1">R49 serial-network overlay</a><a href="https://github.com/retrodores/x16net">x16net project</a></div>
<h2>Run an application</h2><ol><li>Extract the app ZIP to a writable directory with its matching x16net.bin. Use that directory as the emulator filesystem, or copy both files to your hardware SD card.</li><li>Start the application PRG. Press Return at the welcome screen. To change endpoints, press U, type the HTTP CGI URL, then Return. Return again to connect.</li><li>For the physical card, configure networking using its firmware instructions. Use the corresponding PRG on your SD card.</li></ol><pre>x16emu -rom rom.bin -serialcard -fsroot . -prg PETSGI-X16.PRG -run</pre><p class="notice">The client loads executable BASIC and needs plain HTTP with valid binary Content-Length. Connect only to trusted endpoints.</p>};
        $body.='<p>Reference Hello World URL: <code>'.esc($origin.'/'.cgi_path('x16/serialcard/hello-world.cgi')).'</code></p>';
    } elsif ($p->{guide} eq 'pet') {
        my $cfg=join("\n", map {my ($unit,$app)=split /:/; "$unit,$host/".cgi_path("pet40/petdisk-max/$app.cgi")} qw(8:petdisk 9:santa 10:conference 11:pilot))."\nssid,Your2.4GHzNetwork\npassword,YourWifiPassword\n";
        (my $write=$cfg)=~s{/santa(\.cgi)?(?=\n)}{'/santa-write'.($1//'')}e;
        write_text("$p->{id}/PETDISK.CFG.example",$cfg);write_text("$p->{id}/PETDISK-WRITE.CFG.example",$write);
        (my $guestbook=$write)=~s{/petdisk(\.cgi)?(?=\n)}{'/guestbook'.($1//'')}e;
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
    } elsif ($p->{guide} eq 'meatloaf') {
        $body.=q{<h2>Native IEC emulator setup</h2><p>Use the R49 serial/network overlay with native Meatloaf support. Enable <code>-meatloaf</code> (device 10 by default). The 1541 can use device 9 and SD or HostFS usually uses 8. The two serial network cards are independent. Physical Meatloaf firmware compatibility remains experimental.</p>
<p>Download a BASIC bootstrap below and use Run once in X16 For All Time with Meatloaf enabled, or run the matching emulator command. Select device 10 for these bootstraps. No serialcard driver, SD scratch file or drive ROM is required.</p>
<pre>x16emu -rom rom.bin -meatloaf -bas PETSGI-MEATLOAF-SANTA.bas</pre><h2>Load directly from BASIC</h2>};
        if ($demo_shortcodes) {
        $body.='<h3>Registered Meatloaf shortcodes</h3><pre>'.esc(join("\n\n", map {'LOAD"ML:'.$_->{shortcode}.'",10'."\nRUN"} grep {$_->{shortcode}} @apps)).'</pre>';
        $body.='<p><code>X16HELLO</code> loads <code>conference.cgi/HELLO.PRG</code>. <code>X16PETSGI</code> loads the executable conference demo. The read-only directory remains available at <code>conference.cgi/DISK/</code>.</p>';
        }
        $body.='<h3>Direct CGI URLs</h3>';
        my @commands;
        for my $a (@apps) {
            my $url=$origin.'/'.cgi_path($a->{cgi});
            $url.='/'.$a->{resource} if $a->{resource};
            my $text='LOAD"'.uc($url).'",10'. "\nRUN\n";
            write_text("$p->{id}/$a->{bootstrap}",$text);
            push @commands,$text;
        }
        $body.='<pre>'.esc(join("\n",@commands)).'</pre>'.q{<p>To use another unit for Santa or Guestbook, add <code>?UNIT=8</code> (or the selected unit) to the URL and use the same LOAD device. The server carries the unit through subsequent screens. Forms are submitted with explicit HTTP POST; they share the existing serialcard databases. Only use trusted application URLs.</p><p><a href="https://github.com/oodler577/p5-PETSGI/wiki/Meatloaf-CGI-Development">Developer documentation</a> · <a href="https://github.com/oodler577/x16-emulator/blob/serial-network-iec-meatloaf/IEC.md">IEC overlay options and limitations</a></p>};
    } elsif ($p->{guide} eq 'iec') {
        if ($p->{id} eq $perl128->{platform}) {
            my $command='LOAD"'.uc($origin.$perl128->{public_path}).'",8'."\nRUN";
            $body.='<h2>'.esc($perl128->{title}).' for the Commodore 128</h2>'.
                '<p>Perl128 runs locally on your C128. PETSGI delivers the files. At BASIC, replace 8 with your Meatloaf device number. In the menu, press <kbd>1</kbd> for Perl128 or <kbd>H</kbd> for disk setup.</p>'.
                '<pre>'.esc($command).'</pre><div class="actions">'.
                html_link($suite,'Downloads and setup','button').' '.
                html_link("$suite/PERL128.PRG",'Interpreter PRG').' '.
                html_link("$suite/PERLDOC128.PRG",'Perldoc PRG').' '.
                html_link("$suite/PROVE128.PRG",'Prove PRG').' '.
                html_link('https://github.com/oodler577/perl128/wiki','Perl128 documentation').'</div>'.
                '<p>For offline use, mount a kit disk with p8vi, the interpreter, perldoc, prove, manuals and tests. With a fresh disk on device 8, type <code>LOAD&quot;PERL128.PRG&quot;,8,1</code> and then <code>RUN</code>. Keep all three matching 0.03 PRGs on the boot disk for ABI 3 tool chaining.</p>'.
                '<div class="actions">'.html_link("$suite/kit.d71",'1571 kit (D71)').' '.
                html_link("$suite/kit.d81",'1581 kit (D81)').' '.
                html_link("$suite/perl128.d81",'Original Perl128 D81').'</div>';
        }
        my @aliases=map {'LOAD"ML:'.$_->{shortcode}.'",8'."\nRUN"} grep {$_->{shortcode}} @apps;
        $body.=q{<h2>Experimental IEC test bench</h2><p>Configure a network-connected Meatloaf IEC device for your computer. Use its actual IEC unit number (8 in the examples). A normal emulated 1541 is not a Meatloaf device. Check the upstream <a href="https://meatloaf.cc/">Meatloaf project</a> for compatible firmware and instructions. The server generates a native BASIC program for this target; it does not emulate the client.</p><p class="notice">These profiles are initial test endpoints, not a hardware-support claim. VIC-20 tests target unexpanded memory. The C128 lab demos use 40-column-safe text in native mode; Santa and Guestbook adapt to 40 or 80 columns. Use correct memory configuration before loading.};
        $body.=' Only the verified aliases shown below are registered. Use direct URLs for unregistered or proposed codes.' if $demo_shortcodes && !@aliases;
        $body.='</p><h2>Load directly from BASIC</h2><p>Type LOAD, then RUN. Change 8 to the actual Meatloaf unit. ';
        $body .= @aliases
            ? 'Choose a shortcode or its direct HTTP URL. If a shortcode fails, try the direct URL. Only load programs from a trusted server.</p>'
            : 'Use the displayed HTTP URL; only load executable programs from a trusted server.</p>';
        my @commands;
        $body.='<h3>Registered Meatloaf shortcodes</h3><pre>'.esc(join("\n\n",@aliases)).'</pre><h3>Direct CGI URLs</h3>' if @aliases;
        for my $a (@apps) {
            next if $a->{menu}; # Dedicated menu instructions appear before the lab.
            my $url=$origin.'/'.cgi_path($a->{cgi});
            push @commands,'LOAD"'.uc($url).'",8'."\nRUN";
        }
        $body.='<pre>'.esc(join("\n\n",@commands)).'</pre>';
    }
    if ($p->{guide} eq 'iec' || $p->{guide} eq 'meatloaf') {
        my ($a)=grep {$_->{id} eq 'diagnostics'} @apps;
        my $url=$origin.'/'.cgi_path($a->{cgi}).'/PROBE.SEQ';
        my $unit=$p->{guide} eq 'iec'?8:10;
        my $prefix=uc($origin.'/');
        my $suffix=uc(cgi_path($a->{cgi}).'/PROBE.SEQ');
        my $basic=join("\n",'NEW', '10 U$="'.$prefix.'"', '20 U$=U$+"'.$suffix.'"',
            "30 OPEN 2,$unit,0,U\$", '40 INPUT#2,A$:CLOSE 2:PRINT A$',
            "50 OPEN 2,$unit,1,U\$", '60 PRINT#2,"PETSGI-OK":CLOSE 2',
            "70 OPEN 15,$unit,15", '80 INPUT#15,E,M$,T,S:CLOSE 15',
            '90 PRINT E;M$', 'RUN');
        $body.='<h2>Read/write probe (no persistence)</h2><p>LOAD and RUN the diagnostics CGI first. At READY, enter this small BASIC program to read the fixed marker and send it back using an ordinary IEC output channel (secondary address 1). It destroys only the current BASIC program with NEW. Device/firmware support for raw sequential writes varies; 0 and an OK status indicate device acceptance. Confirm HTTP status in the client trace. Nothing is persisted.</p><pre>'.esc($basic).'</pre>';
        if ($p->{id} ne 'vic20/meatloaf') {
            $body.='<h3>Transfer boundary tests</h3><p>Each PRG checks its padding bytes in memory, then reports PASS. Replace the IEC unit with your actual Meatloaf unit. Use the full URL; these files require no shortcode and do not write data.</p><div class="actions">'.join(' ',map {html_link($root.cgi_path($a->{cgi})."/S$_.PRG","$_ bytes")} (255,256,257,512,1024,4096,8192,16384)).'</div><pre>'.esc('LOAD"'.uc($origin.'/'.cgi_path($a->{cgi}).'/S257.PRG').'",'.$unit."\nRUN").'</pre>';
        }
        $body.='<p>From a modern terminal, the following checks the server separately from the IEC transport. GET must return PETSGI-OK followed by CR. POST and PUT accept only that marker (optional CR), with HTTP 200 and no stored data. A rejected marker returns 400.</p><pre>'.esc("curl -i '$url'\ncurl -i -X POST --data-binary 'PETSGI-OK' '$url'\ncurl -i -X PUT --data-binary 'PETSGI-OK' '$url'").'</pre>';
    }
    if ($p->{id} eq 'c128/meatloaf') {
        my $diag=$origin.'/'.cgi_path('c128/meatloaf/diagnostics.cgi');
        $body.=q{<h2>Native C128 BASIC 7</h2><p>Use native C128 mode, not GO64. Select 40 columns or use GRAPHIC 5 for the 80-column VDC display; GRAPHIC 0 returns to 40 columns. Santa and Guestbook adapt to the active display, cache up to two server pages in ordinary BASIC variables, and show a local preview. Cursor keys, F (find in cache) and N/P within the cache do not contact the server. R refreshes, Return opens, A adds/signs, E/C edit/check Santa. 80 columns give separate list and detail windows. No REU required.</p><h3>Memory and search benchmark</h3><p>BENCH.PRG reports FRE(0) and FRE(1), variable memory delta, and MID$ versus INSTR search ticks for the same workload. 80-column mode additionally tests 2 MHz and returns to SLOW. No network or DMA activity occurs in the timed loops.</p><h3>Optional 1764 read-only probe</h3><p>REU.PRG asks for Y before trying FETCH from four expansion RAM banks. It never STASHes or SWAPs data; it cannot prove capacity or write capability. Test first with a disposable emulator image, then optionally real hardware. Results are not uploaded. Disconnect or connect cartridges only with the computer powered off.</p>};
        $body.=<<'HTML';
<section id="reu-cache">
<h2>Optional 1764 cache for Santa and Guestbook</h2>
<p>When you load a new BASIC program, the old list normally disappears. The 0.007 cache client can bring back up to six list pages using the 1764 RAM expansion unit. Its 8502 code reads one 2,560-byte block per hit and draws the list and preview in 40 or 80 columns. No firmware change is needed.</p>
<p class="notice"><strong>Press Y at the CACHE.PRG prompt only if you can lose everything in REU bank 0 at $C000-$FFFF (16 KiB).</strong> Any other key declines. Power off before attaching or removing the REU. The ordinary apps above work without it.</p>
<p>Start in native C128 BASIC. Choose <code>GRAPHIC 0</code> for 40 columns or <code>GRAPHIC 5</code> for 80. Use the actual Meatloaf device number in place of 8. Load one program at a time.</p>
HTML
        for my $kind (qw(santa guestbook)) {
            my $cache=$origin.'/'.cgi_path("c128/meatloaf/$kind.cgi").'/CACHE.PRG';
            my $name=$kind eq 'santa' ? 'Santa' : 'Guestbook';
            $body.='<p>'.html_link($cache,"Download $name CACHE.PRG").'</p><pre>'.esc('LOAD"'.uc($cache).'",8'."\nRUN").'</pre>';
        }
        $body.=<<'HTML';
<h3>Time a return to page two</h3>
<ol>
<li>Choose a list with at least three pages. In the ordinary app press <kbd>N</kbd> twice. The first N stays in main memory. The second loads page three.</li>
<li>Press <kbd>P</kbd> and time how long it takes until page two accepts another key. This is your normal reload time.</li>
<li>Repeat in the matching CACHE.PRG with the 1764 enabled. On page two, check that <strong>H</strong> increased and press <kbd>V</kbd>. <strong>LAST HIT TICKS</strong> includes redraw. The next hit replaces this reading.</li>
<li>Leave the statistics screen. Press P again for page one. Return opens a fresh record from the server and B can restore the list. Repeat in the other display mode. Record startup time separately.</li>
</ol>
<p>F searches the loaded records. Local hits can show older data. Press R for a fresh list and a new session. Adding, editing, checking, signing or opening the workshop leaves the cache session. Reopen CACHE.PRG to opt in again.</p>
<h3>How fast is a cached page?</h3>
<p>Stock VICE x128 3.7.1, a local test disk and a 256 KiB REU. These BASIC TI ticks include validation and redraw. The median of six alternating N/P hits was about 0.27–0.32 seconds. Time your S3 separately.</p>
<table><thead><tr><th scope="col">App</th><th scope="col">Columns</th><th scope="col">First P</th><th scope="col">N/P median</th><th scope="col">B from detail</th></tr></thead>
<tbody><tr><td>Santa</td><td>40</td><td>19</td><td>18</td><td>23</td></tr><tr><td>Santa</td><td>80</td><td>19</td><td>19</td><td>23</td></tr><tr><td>Guestbook</td><td>40</td><td>15</td><td>16</td><td>19</td></tr><tr><td>Guestbook</td><td>80</td><td>16</td><td>17</td><td>22</td></tr></tbody></table>
<p>Load a fresh copy each time. A BASIC text edit or SAVE can lose the machine code and list data that follow the BASIC program.</p>
<h3>Read-only 1764 diagnostics</h3>
<p>REUBENCH compares repeated BASIC 7 FETCH operations (13 × 192 bytes plus 64 bytes) with one 2,560-byte FETCH per pass. Both totals include BASIC overhead. REUCACHE checks the handoff and six slot headers. A valid header alone cannot establish that a page is complete or current.</p>
<p>In stock VICE 3.7.1 at 1 MHz, 32 passes took 423 BASIC TI ticks in 40 columns and 424 in 80 columns with small reads. A single read per pass took 28 ticks in both modes. These timings exclude validation, redraw and network access.</p>
HTML
        for my $name (qw(REUBENCH REUCACHE)) {
            my $url="$diag/$name.PRG";
            $body.='<p>'.html_link($url,"Download $name.PRG").'</p><pre>'.esc('LOAD"'.uc($url).'",8'."\nRUN").'</pre>';
        }
        $body.=q{<p>Both diagnostics ask before reading expansion RAM. Neither writes to it. Compare a real S3 reload separately from these local timings and stock VICE tests. <a href="https://github.com/oodler577/p5-PETSGI/wiki/C128-REU-Cache">Cache implementation, measurements and hardware checklist</a>.</p></section><h3>Other native diagnostics</h3>};
        $body.='<div class="actions">'.html_link($diag.'/BENCH.PRG','Download BENCH.PRG').' '.html_link($diag.'/REU.PRG','Download REU.PRG').'</div><pre>'.esc('LOAD"'.uc($diag).'/BENCH.PRG",8'."\nRUN\n".'LOAD"'.uc($diag).'/REU.PRG",8'."\nRUN").'</pre><p><a href="https://github.com/oodler577/p5-PETSGI/wiki/C128-BASIC-7-and-1764">C128 BASIC 7 and 1764 technical guide and test checklist</a>.</p>';
    }
    if ($p->{id} eq 'c64/meatloaf' || $p->{id} eq 'c128/meatloaf') {
        my ($target)=split '/', $p->{id};
        if ($target eq 'c128') {
            $body.=q{<h2>Christmas Guestbook</h2><p>The mailbox shows a postcard beside the list in 80 columns and below it in 40. Find a nickname with <kbd>F</kbd>, open it with <kbd>RETURN</kbd> or press <kbd>A</kbd> to sign.</p><figure><a href="../../applications/guestbook/index.html"><img class="shot" src="../../assets/c128-guestbook-80.png" width="856" height="288" alt="C128 mailbox and selected greeting in 80 columns"></a><figcaption><a href="../../applications/guestbook/index.html">See both displays and the signing screen</a></figcaption></figure>};
        }
        $body.=q{<h2>Test a save with Meatloaf</h2><p>Load the current application. In Guestbook press <kbd>A</kbd> and use a public nickname. In Santa press <kbd>A</kbd> and use a fictional name. Confirm once with <kbd>Y</kbd> and wait for <strong>SAVED SUCCESSFULLY.</strong> If the result is uncertain, press <kbd>RETURN</kbd> to look up the receipt without submitting the form again. Check the list before retrying.</p>};
        $body.='<h2>Native Santa preview</h2><figure><img class="shot" src="../../assets/'.$target.'-santa.png" alt="Santa Good List in stock VICE"><figcaption>Generated PRG running in stock VICE, not a physical Meatloaf test.</figcaption></figure><p><a href="https://github.com/oodler577/p5-PETSGI/wiki/Native-IEC-Forms">Native form instructions and hardware test checklist</a>.</p>';
    }
    $body.='<h2>Applications</h2>' .app_table(\@apps,$root);
    if ($p->{guide} eq 'iec' || $p->{guide} eq 'meatloaf') {
        $body.='<p>'.html_link("$reference/downloads/standalone/meatloaf-files.cgi",'Download the Meatloaf single-file CGI file service').' · '.html_link($root.'shared-hosting/index.html#examples','Deployment instructions').' (dedicated directory required).</p>';
    }
    $body.='<h2>Build your own application</h2><p>Install <code>cpanm PETSGI</code> and read <a href="https://metacpan.org/pod/PETSGI::Manual::QuickStart">the quick start</a>. Use the matching platform CGI source in the release archive and the <a href="https://github.com/oodler577/p5-PETSGI/wiki">wiki</a> to deploy it.</p>';
    page("$p->{id}/index.html",$p->{tag},$body);
}

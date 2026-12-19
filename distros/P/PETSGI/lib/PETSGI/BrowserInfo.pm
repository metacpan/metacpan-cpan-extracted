package PETSGI::BrowserInfo;
use strict;
use warnings;
use CGI::Tiny ();
use Exporter 'import';
our @EXPORT_OK=qw(browser_request browser_info);

# Only opt in for ordinary HTML navigation. No UA sniffing and no changes
# to protocol operations, query URLs, writes or requests from X16 loaders.
sub browser_request {
    my ($env)=@_;
    $env ||= \%ENV;
    return 0 unless ($env->{REQUEST_METHOD}//'') =~ /\A(?:GET|HEAD)\z/;
    return 0 if length($env->{QUERY_STRING}//'') || length($env->{HTTP_X_PETSGI_LOADER}//'');
    return 0 if length($env->{PATH_INFO}//'');
    for my $item (split /,/,lc($env->{HTTP_ACCEPT}//'')) {
        my ($type,@params)=split /;/,$item;
        $type =~ s/\A\s+|\s+\z//g;
        next unless $type eq 'text/html';
        next if grep { /\A\s*q\s*=\s*0(?:\.0*)?\s*\z/ } @params;
        return 1;
    }
    return 0;
}

sub _escape {
    my ($s)=@_; $s //= '';
    $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g; $s =~ s/'/&#39;/g;
    return $s;
}

sub browser_info {
    my (%info)=@_;
    return 0 unless browser_request();
    my $title=_escape($info{title});
    my $description=_escape($info{description});
    my $host=$ENV{HTTP_HOST}//$ENV{SERVER_NAME}//'';
    $host='' unless $host =~ /\A[A-Za-z0-9.-]+(?::[0-9]{1,5})?\z/;
    my $path=$ENV{SCRIPT_NAME}//'';
    $path='' unless $path =~ m{\A/[A-Za-z0-9_./-]+\z};
    my $url=_escape("http://$host$path");
    my $base=$path;
    $base =~ s{/cgi-bin/.*\z}{};
    $base='' unless $base =~ m{\A(?:/[A-Za-z0-9_-]+)*\z};
    $base=_escape($base);
    my $guide=$info{platform} eq 'x16' ? 'x16/serialcard'
        : $info{platform} eq 'pet40' ? 'pet40/petdisk-max' : 'x16/meatloaf';
    my $view='';
    if (($info{view}//'') eq 'santa') {
        $view=qq{<p><a class="button" href="$base/cgi-bin/web/santa.cgi">View Santa's List</a></p>};
    } elsif (($info{view}//'') eq 'guestbook') {
        my ($alternate,$label)=$info{platform} eq 'pet40'
            ? ('x16/serialcard','Commander X16') : ('pet40/petdisk-max','Commodore PET');
        $view=qq{<p><a class="button" href="$base/cgi-bin/web/guestbook.cgi">View Guest Book</a> &middot; <a href="$base/cgi-bin/$alternate/guestbook.cgi">Sign on $label instead</a></p>};
    }
    my ($instructions,$platform);
    if ($info{platform} eq 'pet40') {
        my $unit=$info{device};
        my $start=_escape($info{program});
        $platform='Commodore PET 4032 / PETdisk MAX';
        if ($info{file_service}) {
            $instructions=qq{
<p>This public disk is read-only. <a href="https://github.com/bitfixer/petdisk-max/blob/main/www/petdisk.php">Original Bitfixer PHP service</a>.</p>
<p>Set this mapping in PETDISK.CFG:</p><pre>$unit,@{[_escape($host.$path)]}</pre>
<pre>LOAD"\$",$unit
LIST
LOAD"$start",$unit
RUN</pre>
<p><a href="$url?file=$start.PRG">Download the generated example PRG</a>. For a private disk, configure PETSGI_PETDISK_ROOT and explicitly enable writes on your own server. See the platform guide.</p>};
        } elsif ($info{guestbook}) {
            $instructions=qq{
<p><a class="button" href="https://github.com/oodler577/vice-petdisk-max/releases/download/petdisk-max-0.1.0-beta.2/VICE-PETdisk-MAX-win64.zip">Download VICE PETdisk MAX beta 2 for Windows</a></p>
<p><a class="button" href="$base/downloads/PETSGI-PET-GUESTBOOK.zip">Complete PET Guestbook ZIP (Windows)</a> &middot; <a href="$base/pet40/petdisk-max/PETSGI-GUESTBOOK.bat" download>Guestbook Windows launcher</a> &middot; <a href="$base/pet40/petdisk-max/PETDISK-GUESTBOOK.CFG" download>Complete Guestbook CFG</a> &middot; <a href="$url?file=$start.PRG" download>Generated PET PRG</a></p>
<ol><li>Extract the complete Guestbook ZIP into a writable folder. It includes the VICE PET executable, DLLs, ROMs, firmware, launcher and CFG; no separate VICE installation is needed.</li><li>Run <code>PETSGI-GUESTBOOK.bat</code> to enable sequential writes on unit 8 for the Guestbook and unit 9 for writable Santa. The CFG replaces the file service on unit 8 but keeps the other demo mappings.</li><li>At BASIC READY type:</li></ol>
<pre>LOAD"$start",$unit
RUN</pre>
<p>Use up/down and Return to read a greeting, A to sign, N/P to page, R to reload and Q to quit. Enter your nickname and one or two 24-character lines; Return completes each field, DEL erases, left-arrow cancels. Press Y to confirm. The PET shows a saved greeting receipt.</p>
<p>For physical PETdisk MAX, use this mapping with the correct Wi-Fi entries:</p><pre>$unit,@{[_escape($host.$path)]}</pre><p>Physical sequential writes have not been verified. <a href="https://github.com/oodler577/vice-petdisk-max/wiki">Emulator instructions</a>.</p>};
        } elsif ($info{writable}) {
            $instructions=qq{
<p><a class="button" href="https://github.com/oodler577/vice-petdisk-max/releases/download/petdisk-max-0.1.0-beta.2/VICE-PETdisk-MAX-win64.zip">Download VICE PETdisk MAX write beta for Windows</a></p>
<ol><li>Extract the ZIP in a writable folder.</li><li>Start <code>PETSGI-SANTA-WRITE.bat</code>. It uses <code>PETDISK-WRITE.CFG</code> and maps device 9 to this CGI (write-enabled), device 10 to Conference Disk, and device 11 to Christmas Pilot.</li><li>At the PET READY prompt type:</li></ol>
<pre>LOAD"$start",$unit
RUN</pre>
<p><a href="https://github.com/oodler577/vice-petdisk-max/wiki">Emulator instructions and firmware details</a>. Physical PETdisk MAX writes have not been verified.</p>};
        } else {
        $instructions=qq{
<p><a class="button" href="https://github.com/oodler577/vice-petdisk-max/releases/download/petdisk-max-0.1.0-beta.1/VICE-PETdisk-MAX-win64.zip">Download VICE PETdisk MAX for Windows</a></p>
<ol><li>Extract the ZIP in a writable folder.</li>
<li>Set the following line in <code>PETDISK.CFG</code> (replace any existing entry for device $unit):<pre>$unit,@{[_escape($host.$path)]}</pre></li>
<li>Start <code>PETSGI-FIRMWARE.bat</code>. At the PET READY prompt type:</li></ol>
<pre>LOAD"$start",$unit
RUN</pre>
<p><a href="https://github.com/oodler577/vice-petdisk-max/wiki">Emulator instructions and firmware details</a>. Physical PETdisk MAX compatibility for these examples has not been verified.</p>};
        }
    } elsif ($info{platform} eq 'x16') {
        my $client=_escape($info{client});
        my $download=_escape($info{download});
        $platform='Commander X16 / serialcard';
        my $prg=$download;
        $prg =~ s{[^/]+\z}{$client};
        $instructions=qq{
<p><a class="button" href="$download">Download the $client client bundle</a> &middot; <a href="$prg" download>PRG</a> &middot; <a href="$base/downloads/x16net.bin" download>x16net.bin</a></p>
<ol><li>Use <a href="https://github.com/retrodores/x16-for-all-time/releases">X16 For All Time</a> with the R49 serial/network overlay (<code>-serialcard</code>), 8 MHz 65C02, and 2 MB banked RAM.</li>
<li>Extract the client ZIP to a fresh writable folder. Keep <code>$client</code> and <code>x16net.bin</code> together.</li>
<li>Run the PRG. Press Return to connect to its displayed URL. If necessary press U to set this HTTP URL:</li></ol>
<pre>$url</pre>};
    } elsif ($info{platform} eq 'meatloaf') {
        $platform='Commander X16 / Meatloaf (experimental)';
        $instructions=qq{
<p>This endpoint exposes the PETSGI file-service binding for Meatloaf, not the X16 serialcard loader. It is intended for an IEC client with a compatible network disk device.</p>
<pre>$url</pre>
<p>See the <a href="https://github.com/oodler577/p5-PETSGI/wiki/Platforms-and-Access">access-method documentation</a>. The Meatloaf binding is experimental; physical hardware interoperability is not confirmed.</p>};
    } else { die "unknown browser info platform\n" }
    my $html=qq{<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title | PETSGI</title><style>
:root{color-scheme:dark;--green:#b7f4ba;--muted:#b4c5b6}*{box-sizing:border-box}
body{margin:0;background:#111a15;color:#f0f5ef;font:16px/1.6 system-ui,sans-serif}
main{max-width:760px;margin:auto;padding:48px 24px 64px}header{border-bottom:1px solid #45614b;padding-bottom:16px}
h1{font:700 2rem/1.15 system-ui,sans-serif;margin:.4em 0}h2{font-size:1.3rem;margin-top:1.8em}
a{color:var(--green)}a:hover{text-decoration:none}a:focus-visible{outline:2px solid #fff;outline-offset:3px}
pre,code{font-family:ui-monospace,Consolas,monospace}pre{padding:14px;background:#07120c;border:1px solid #385542;color:var(--green);white-space:pre-wrap;overflow-wrap:anywhere}
.button{display:inline-block;padding:10px 15px;background:#b7f4ba;color:#102617;font-weight:700;border-radius:5px;text-decoration:none}
.platform{color:var(--green);font-family:monospace}footer{margin-top:32px;border-top:1px solid #45614b;padding-top:16px;color:var(--muted)}
</style></head><body><main><header><div class="platform">PETSGI &middot; $platform</div><h1>$title</h1><p>$description</p></header>
<p>This Perl CGI generates native Commodore programs rather than a browser application. Open it from the appropriate Commodore emulator or network disk instead.</p>
$view
<h2>How to run it</h2>$instructions
<p>Direct CGI URL</p><pre>$url</pre>
<p><a href="$base/$guide/index.html">Platform connection guide</a> &middot; <a href="$base/index.html">All applications</a></p>
<footer><strong>Learn about PETSGI</strong><p><a href="https://metacpan.org/dist/PETSGI">PETSGI on CPAN</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI">Source on GitHub</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI/wiki">Documentation and examples</a></p></footer>
</main></body></html>};
    CGI::Tiny::cgi {
        my $cgi=$_;
        $cgi->set_response_type('text/html;charset=UTF-8');
        $cgi->add_response_header('Cache-Control'=>'no-store');
        $cgi->add_response_header('Vary'=>'Accept, X-PETSGI-Loader');
        $cgi->add_response_header('X-Content-Type-Options'=>'nosniff');
        $cgi->add_response_header('Content-Length'=>length($html)) if $cgi->method eq 'HEAD';
        $cgi->render(html=>$html);
    };
    return 1;
}
1;

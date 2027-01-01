package PETSGI::BrowserInfo;
use strict;
use warnings;
use CGI::Tiny ();
use Exporter 'import';
our @EXPORT_OK=qw(browser_request browser_info cgi_download);
our $standalone;

# Only opt in for ordinary HTML navigation. No UA sniffing and no changes
# to protocol operations, query URLs, writes or requests from X16 loaders.
sub browser_request {
    my ($env)=@_;
    $env ||= \%ENV;
    return 0 unless ($env->{REQUEST_METHOD}//'') =~ /\A(?:GET|HEAD)\z/;
    return 0 if length($env->{HTTP_RANGE}//'');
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

# Always direct the user to the curated public release copy. Never read
# or return the installed script (which may contain private settings).
sub cgi_download {
    my ($id)=@_;
    return 0 unless defined $id && $id =~ /\A[a-z0-9-]+\z/ &&
        ($ENV{REQUEST_METHOD}//'') =~ /\A(?:GET|HEAD)\z/ &&
        ($ENV{QUERY_STRING}//'') eq 'download=cgi' && !length($ENV{PATH_INFO}//'');
    CGI::Tiny::cgi {
        $_->set_response_status(302);
        $_->add_response_header('Location'=>"http://petsgi.org/downloads/standalone/$id.cgi");
        $_->render(text=>'Download the published PETSGI example.');
    };
    return 1;
}

sub browser_info {
    my (%info)=@_;
    return 1 if cgi_download($info{standalone_id});
    return 0 unless browser_request();
    my $title=_escape($info{title});
    my $description=_escape($info{description});
    my $host=$ENV{HTTP_HOST}//$ENV{SERVER_NAME}//'';
    $host='' unless $host =~ /\A[A-Za-z0-9.-]+(?::[0-9]{1,5})?\z/;
    my $path=$ENV{SCRIPT_NAME}//'';
    $path='' unless $path =~ m{\A/[A-Za-z0-9_./-]+\z};
    my $short = !$standalone && $ENV{PETSGI_SHORT_URL};
    # This environment is set by the administrator, never by a client header.
    $path=$short if $short && $short =~ m{\A/(?:ml/[a-z0-9]+|x16|pet)/[a-z0-9-]+\z};
    my $scheme=!$short && $info{platform} eq 'meatloaf' && ($ENV{HTTPS}//'') =~ /\A(?:on|1)\z/i ? 'https' : 'http';
    my $url=_escape("$scheme://$host$path");
    my $base=$short ? '' : $path;
    $base =~ s{/cgi-bin/.*\z}{};
    $base='' unless $base =~ m{\A(?:/[A-Za-z0-9_-]+)*\z};
    $base=$standalone ? 'http://petsgi.org' : _escape($base);
    my $guide=$info{platform} eq 'x16' ? 'x16/serialcard'
        : $info{platform} eq 'pet40' ? 'pet40/petdisk-max' : 'x16/meatloaf';
    if (($info{target_id}//'') =~ /\A(?:vic20|c64|c64u|c128|x16)\z/ && $info{platform} eq 'meatloaf') {
        $guide = $info{target_id}.'/meatloaf';
    }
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
        $download="http://petsgi.org$download" if $standalone && $download =~ m{\A/downloads/};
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
        my $machine = _escape($info{machine} // 'Commander X16');
        my $unit = $info{device} // 10;
        my $direct = uc $url;
        $direct .= '/' if $info{disk_service};
        my $shortcode = !$standalone && $ENV{PETSGI_DEMO_SHORTCODES} ? _escape($info{shortcode}) : '';
        my $command = $shortcode ? qq{<p>Meatloaf shortcode:</p><pre>LOAD"ML:$shortcode",$unit
RUN</pre>} : '';
        $platform="$machine / Meatloaf";
        $instructions=qq{
<p>Use an IEC client with a compatible Meatloaf network device, not the X16 serialcard loader. Substitute your actual device number.</p>
$command<p>Direct URL:</p><pre>LOAD"$direct",$unit
RUN</pre>
<p><a href="$url?download=1" download>Download generated PRG</a> &middot; <a href="$base/$guide/index.html">Machine-specific setup and test instructions</a>.</p>
<p>Physical hardware interoperability is not confirmed. Only load executable programs from trusted endpoints.</p>};
        if ($info{disk_service}) {
            $instructions=qq{<p>Configure a dedicated approved file directory. Mount this URL as a directory with a trailing slash using your Meatloaf device. To check a known file, load its full URL. See the deployment guide.</p><pre>$url/</pre><p>Example direct file URL: <code>$url/HELLO.PRG</code>. Read-only by default.</p>};
        }
        if ($info{native_forms}) {
            $instructions .= q{<p>Use up/down and Return to open a record, N/P to turn pages, R to reload and Q to quit. A adds a letter or signs the guestbook. Santa also offers W for workshop statistics, E to edit and C to check. In forms, Return accepts, DEL erases, HOME clears and cursor-left cancels; Y confirms. On C128 use native mode with 40 or 80 columns. GO64 uses the C64 endpoint. Physical read/write acceptance is pending. Use fictional public data only.</p>};
        }
        if (($info{target_id}//'') eq 'c128' && $info{native_forms}) {
            $instructions .= q{<p><strong>Native BASIC 7:</strong> cursor movement, preview, N/P within the two cached pages, and F (find name or nickname) do not require another HTTP request. R refreshes from the server; opening records, editing and submitting use the existing server routes. The 80-column display has separate list and detail windows. No REU is required.</p>};
            $instructions .= qq{<h2>Optional 1764 cache (experimental)</h2>
<p><a href="$url/CACHE.PRG">Download CACHE.PRG</a> or load it directly. Its 8502 code can restore a list after a BASIC LOAD in either display mode.</p>
<p><strong>Y overwrites REU bank 0 at \$C000-\$FFFF (16 KiB).</strong> Press any other key to continue without caching in the REU. Only connect or remove hardware with power off.</p>
<p>With three or more pages, press N, N, P, P. Press V to see hits and elapsed ticks including redraw. R reloads the current page from the server. Edits, checks and signing leave the cache session. <a href="$base/$guide/index.html#reu-cache">Timing instructions</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI/wiki/C128-REU-Cache">Technical guide</a>.</p><pre>LOAD"@{[uc($url)]}/CACHE.PRG",$unit
RUN</pre>};
        }
        if ($info{diagnostics}) {
            $instructions .= qq{<p>Read the fixed marker at <code>$url/PROBE.SEQ</code>. POST or PUT the exact marker <code>PETSGI-OK</code> (optional trailing CR); 200 means accepted, invalid bodies are rejected. Nothing is persisted. See the platform guide for test commands and exact-size PRGs.</p>};
            if (($info{target_id}//'') eq 'c128') {
                $instructions .= qq{<h2>Native BASIC 7 diagnostics</h2><p><a href="$url/BENCH.PRG">BENCH.PRG</a> measures BASIC program/variable free space and local search ticks. Use native 40/80 mode; FAST is used only in the 80-column benchmark, and SLOW is restored.</p><p><a href="$url/REU.PRG">REU.PRG</a> is an optional, read-only FETCH probe of the four expected 1764 banks. It asks before DMA, does not modify REU contents, and cannot certify capacity or writes. No firmware changes. <a href="$url/REUCACHE.PRG">REUCACHE.PRG</a> checks the seven cache headers without writing to the REU.</p>
<p><a href="$url/REUBENCH.PRG">REUBENCH.PRG</a> compares multiple 192-byte reads with one 2,560-byte read. It asks before reading the REU and never writes to it. For an application timing including redraw, use <a href="$base/$guide/index.html#reu-cache">V in the optional cache client</a>. Compare with the real S3 separately.</p><pre>LOAD"@{[uc($url)]}/BENCH.PRG",$unit
RUN
LOAD"@{[uc($url)]}/REU.PRG",$unit
RUN
LOAD"@{[uc($url)]}/REUCACHE.PRG",$unit
RUN
LOAD"@{[uc($url)]}/REUBENCH.PRG",$unit
RUN</pre>};
            }
        }
    } else { die "unknown browser info platform\n" }
    my $selfhost='';
    if (($info{standalone_id}//'') =~ /\A[a-z0-9-]+\z/) {
        my $id=_escape($info{standalone_id});
        my $note=_escape($info{standalone_note}//'Upload a single CGI file to your own Perl CGI host.');
        $selfhost=qq{<h2>Host your own copy</h2><p>$note</p><p><a class="button" href="http://petsgi.org/downloads/standalone/$id.cgi" download="$id.cgi">Download single-file CGI</a> &middot; <a href="http://petsgi.org/shared-hosting/index.html#examples">Deployment instructions</a></p>};
    }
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
$selfhost
<p>Direct CGI URL</p><pre>$url</pre>
<p><a href="$base/$guide/index.html">Platform connection guide</a> &middot; <a href="$base/index.html">All applications</a></p>
<footer><strong>Powered by Perl PETSGI</strong><p><a href="https://metacpan.org/dist/PETSGI">PETSGI on CPAN</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI">Source on GitHub</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI/wiki">Documentation and examples</a></p></footer>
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

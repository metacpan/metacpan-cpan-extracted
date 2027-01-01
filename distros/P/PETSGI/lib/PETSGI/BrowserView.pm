package PETSGI::BrowserView;
use strict;
use warnings;
use CGI::Tiny ();
use PETSGI::App::Guestbook ();
use Encode qw(encode_utf8);
use Exporter 'import';
our @EXPORT_OK = qw(run_view escape_html);

sub escape_html {
    my $s=shift // '';
    $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g;
    $s =~ s/"/&quot;/g; $s =~ s/'/&#39;/g;
    return $s;
}

sub _read_db {
    my ($path)=@_;
    require DBI;
    require DBD::SQLite::Constants;
    my $db=DBI->connect('dbi:SQLite:dbname='.$path,'','',{
        RaiseError=>1, PrintError=>0, AutoCommit=>1,
        sqlite_open_flags=>DBD::SQLite::Constants::SQLITE_OPEN_READONLY(),
        sqlite_unicode=>1,
        sqlite_use_immediate_transaction=>0,
    });
    $db->sqlite_busy_timeout(2500);
    $db->do('PRAGMA query_only=ON');
    return $db;
}

sub _pagination {
    my ($page,$pages)=@_;
    return '<nav class="controls" aria-label="Pagination">'.
      ($page>1?'<a href="?page='.($page-1).'">Previous</a>':'').
      "Page $page of $pages".
      ($page<$pages?'<a href="?page='.($page+1).'">Next</a>':'').'</nav>';
}

sub _santa {
    my ($db,$page)=@_;
    my ($count,$twice,$toys)=$db->selectrow_array(
        "SELECT count(*), coalesce(sum(checks=2),0), coalesce(sum((toy1!='')+(toy2!='')),0) FROM child");
    my $pages=int(($count+23)/24)||1;
    $page=$pages if $page>$pages;
    my $list=$db->selectall_arrayref(
        'SELECT name,toy1,toy2,checks FROM child ORDER BY name,id LIMIT 24 OFFSET ?',
        {Slice=>{}},24*($page-1));
    my $pct=$count?int(100*$twice/$count):0;
    my $html=qq{<p class="lede">The shared ledger from the X16, PET, C64 and C128, containing fictional children and toy requests.</p><p><strong>$count children &middot; $toys toys &middot; $twice checked twice</strong></p>
<label for="readiness">Christmas readiness: $pct%</label><p><meter id="readiness" min="0" max="100" value="$pct">$pct%</meter></p>
<div class="actions"><a class="button" href="../x16/serialcard/santa.cgi">Add or edit on X16</a><a class="button secondary" href="../pet40/petdisk-max/santa-write.cgi">Add or edit on PET</a><a href="../pet40/petdisk-max/santa.cgi">Read-only PET</a><a href="../c64/meatloaf/santa.cgi">Connect on C64</a><a href="../c128/meatloaf/santa.cgi">Connect on C128</a></div>
<div class="table-wrap"><table><thead><tr><th scope="col">Child</th><th scope="col">First toy</th><th scope="col">Second toy</th><th scope="col">Checks</th></tr></thead><tbody>};
    for my $r (@$list) {
        my @values=map {escape_html($_)} ($r->{name},length($r->{toy1})?$r->{toy1}:'(open)',length($r->{toy2})?$r->{toy2}:'(open)',($r->{checks}//0).' of 2');
        $html.='<tr>'.join('',map {'<td>'.$_.'</td>'} @values).'</tr>';
    }
    return $html.'</tbody></table></div>'._pagination($page,$pages);
}

sub _guestbook {
    my ($db,$page)=@_;
    my ($count)=$db->selectrow_array('SELECT count(*) FROM entry');
    my $pages=int(($count+23)/24)||1;
    $page=$pages if $page>$pages;
    my $list=$db->selectall_arrayref(
        'SELECT * FROM entry ORDER BY id DESC LIMIT 24 OFFSET ?',
        {Slice=>{}},24*($page-1));
    my $html=qq{<p class="lede">Greetings from the 8-bit world. Read entries here and sign from the X16, PET, C64 or C128.</p><div class="actions"><a class="button" href="../x16/serialcard/guestbook.cgi">Sign Guest Book on X16</a><a class="button secondary" href="../pet40/petdisk-max/guestbook.cgi">Sign Guest Book on PET</a><a href="../c64/meatloaf/guestbook.cgi">Sign on C64</a><a href="../c128/meatloaf/guestbook.cgi">Sign on C128</a><a href="../../downloads/PETSGI-GUESTBOOK.zip">X16 ZIP</a><a href="../../downloads/PETSGI-GUESTBOOK.PRG" download>X16 PRG</a><a href="../../downloads/PETSGI-PET-GUESTBOOK.zip">PET Guestbook ZIP (Windows)</a></div><p class="muted">$count greetings &middot; newest first</p>};
    $html.='<p>No greetings yet. Connect from a supported computer to write the first one.</p>' unless @$list;
    for my $r (@$list) {
        $html.='<article class="entry"><h3>'.escape_html($r->{alias}).'</h3><p>'.escape_html(join("\n",grep {defined && length} @$r{qw(message1 message2)})).'</p><small>'.escape_html($r->{created}).' UTC &middot; '.escape_html(PETSGI::App::Guestbook::origin_label($r)).'</small></article>';
    }
    return $html._pagination($page,$pages);
}

sub run_view {
    my (%args)=@_;
    my $kind=$args{kind};
    die "Unknown browser view" unless $kind eq 'santa' || $kind eq 'guestbook';
    my $title=$kind eq 'santa'?"Santa's Good List":"Christmas Guestbook";
    CGI::Tiny::cgi {
        my $c=$_;
        my ($status,$body)=(200,'');
        my @p=@{$c->query_param_array('page')};
        if ($c->method !~ /\A(?:GET|HEAD)\z/) {
            $status=405; $body='<p>View only. Connect from a native client to submit a form.</p>';
            $c->add_response_header(Allow=>'GET, HEAD');
        } elsif (@p>1 || (@p && $p[0]!~/\A[1-9][0-9]{0,5}\z/)) {
            $status=400; $body='<p>Invalid page number.</p>';
        } else {
            my $db;
            my $ok=eval {
                $db=_read_db($args{db});
                $db->begin_work;
                $body=$kind eq 'santa'?_santa($db,$p[0]||1):_guestbook($db,$p[0]||1);
                $db->commit;
                $db->disconnect;
                1;
            };
            unless ($ok) {
                warn "PETSGI browser view unavailable: $@";
                $status=503; $body='<p>The application is temporarily unavailable. Please try again later.</p>';
            }
        }
        my $html='<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'.escape_html($title).' | PETSGI</title><link rel="stylesheet" href="../../assets/petsgi.css"></head><body><header class="site"><a class="wordmark" href="../../index.html">PETSGI</a><nav><a href="../../index.html#applications">Applications</a> <a href="../../index.html#live">Live views</a></nav></header><main><p class="kicker">Live read-only browser view</p><h1>'.escape_html($title).'</h1>'.$body.'</main><footer><a href="../../index.html">Application directory</a> &middot; <a href="https://github.com/oodler577/p5-PETSGI/wiki">Wiki</a><p>Powered by Perl PETSGI</p></footer></body></html>';
        $c->set_response_status($status);
        $c->set_response_type('text/html;charset=UTF-8');
        $c->add_response_header('Cache-Control'=>'no-store');
        $c->add_response_header('X-Content-Type-Options'=>'nosniff');
        $c->add_response_header('Content-Security-Policy'=>"default-src 'none'; style-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
        $c->add_response_header('Content-Length'=>length(encode_utf8($html))) if $c->method eq 'HEAD';
        $c->render(html=>$html);
    };
}
1;

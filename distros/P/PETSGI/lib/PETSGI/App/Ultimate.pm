package PETSGI::App::Ultimate;
use strict;
use warnings;
use POSIX qw(strftime);
use PETSGI;
use PETSGI::Binding::Ultimate;
use PETSGI::Response;

my %machine = (c64u => 'Commodore 64 Ultimate', c64 => 'Commodore 64 with Ultimate II+');
my %menu = (hello => 1, status => 2, conference => 3, santa => 4, guestbook => 5, diagnostics => 6);
my %title = (hello => 'Hello World', status => 'Server status', conference => 'Conference',
    diagnostics => 'Diagnostics', santa => "Santa's Good List", guestbook => 'Christmas Guestbook');

sub run_cgi {
    my ($class, $target, $app) = @_;
    my $binding = PETSGI::Binding::Ultimate->new(target => $target, app => $app);
    return PETSGI->run(app => $class, binding => $binding,
        body_limit => PETSGI::Binding::Ultimate::MAX_POST());
}

sub _rows { PETSGI::Response->new(kind => 'rows', entries => [@_]) }
sub _error { PETSGI::Response->error(shift) }
sub _text {
    my ($title, $page, $pages, @lines) = @_;
    die "oversized Ultimate screen\n" if @lines > 15 || grep {length($_)>36} ($title, @lines);
    return _rows(['TEXT', $title, $page, $pages], map { [$_] } @lines);
}

sub call {
    my ($class, $request) = @_;
    my ($op, $target, $app) = ($request->operation, $request->target, $request->resource);
    return _browser($target, $app) if $op eq 'BROWSER';
    return _error(405) if $op eq 'METHOD_NOT_ALLOWED';
    return _error(413) if $op eq 'TOO_LARGE';
    return _error(415) if $op eq 'BAD_TYPE';
    return _error(400) unless $op eq 'READ' || $op eq 'UPDATE';
    if ($app eq 'guestbook' || $app eq 'santa') {
        # No database, user data or internal exception is exposed in an error page.
        my $response = eval { _shared($request, $target, $app) };
        return $response if $response;
        warn $@ if $@;
        return _error(503);
    }
    my $p = $request->query->{p};
    return _error(400) unless $p =~ /\A[1-9][0-9]{0,3}\z/;
    if ($app eq 'diagnostics' && $p > 1) {
        return _error(400) if $p > PETSGI::Binding::Ultimate::MAX_PROBE();
        return PETSGI::Response->bytes(pack('C*', map { $_ % 256 } 0..$p-1));
    }
    if ($app eq 'conference') {
        my @slides = (
            ['WHAT IS PETSGI?', 'PERL CGI PROGRAMS CAN SERVE DATA',
             'TO A COMMODORE COMPUTER.', 'THIS PAGE CAME FROM PETSGI.ORG.'],
            ['HOW DOES IT WORK?', 'THE C64 OPENS A TCP SOCKET VIA UCI.',
             'A SHORT HTTP GET FETCHES EACH PAGE.', 'THE LOCAL CLIENT DRAWS THE SCREEN.'],
            ['WHY PERL?', 'ONE PERL APPLICATION CAN SHARE',
             'A GUESTBOOK ACROSS MANY MACHINES.', 'EACH CLIENT USES ITS OWN CONTROLS.'],
        );
        return _error(404) if $p > @slides;
        my ($heading, @lines) = @{$slides[$p-1]};
        return _text($heading, $p, scalar(@slides), @lines, 'POWERED BY PERL PETSGI');
    }
    return _error(404) unless $p == 1;
    my @lines = $app eq 'hello' ? ('HELLO FROM PERL!')
        : $app eq 'status' ? (strftime('%Y-%m-%d %H:%M:%S UTC',gmtime), 'RELOAD TO CHECK THE CLOCK.')
        : ('TEST THE 257 AND 4096 BYTE READS.', 'EACH BYTE IS ITS OFFSET MODULO 256.');
    return _text(uc($title{$app}), 1, 1, @lines, uc($machine{$target}),
        'ULTIMATE COMMAND INTERFACE / TCP', 'POWERED BY PERL PETSGI');
}

# IEC filename receipts use a shortened nonce. TCP allows an exact match,
# including when two transactions happen to share the same prefix.
sub _receipt {
    my ($model, $app, $nonce) = @_;
    my $sql = $app eq 'santa' ? 'SELECT child_id FROM receipt WHERE nonce=?'
                             : 'SELECT id FROM entry WHERE nonce=?';
    my ($id) = $model->{db}->selectrow_array($sql, undef, $nonce);
    return defined($id) ? _rows(['SAVED', $id]) : _error(404);
}

sub _shared {
    my ($request, $target, $app) = @_;
    my $santa = $app eq 'santa';
    my $db = $ENV{$santa ? 'PETSGI_SANTA_DB' : 'PETSGI_GUESTBOOK_DB'};
    return _error(503) unless defined $db && $db =~ m{\A/} && -f $db;
    require PETSGI::App::Santa;
    require PETSGI::App::Guestbook;
    my $model = $santa ? PETSGI::App::Santa->new(db => $db)
        : PETSGI::App::Guestbook->new(db => $db, platform => $target, interface => 'ultimate');

    if ($request->operation eq 'UPDATE') {
        my $body = $request->body;
        # Reuse the existing field order, normalization and transactional
        # validation. Only the native machine's transport has changed.
        my @field = split /,/, $body, -1;
        my $nonce = $field[$santa ? 4 : 2];
        return _error(400) unless defined($nonce) && $nonce =~ /\A[a-f0-9]{24}\z/i;
        require PETSGI::App::IECForms;
        my $status = PETSGI::App::IECForms->write_form($model, $app, $body);
        return _error($status) unless $status == 200;
        return _receipt($model, $app, lc $nonce);
    }

    my $p = $request->query->{p};
    return _rows(['NONCE', $model->nonce]) if $p eq 'nonce';
    return _receipt($model, $app, $1) if $p =~ /\Ar([0-9a-f]{24})\z/;
    if ($santa && $p eq 'workshop') {
        my $report = $model->workshop;
        my $s = $report->{stats};
        return _text($report->{title}, 1, 1, "LETTERS: $s->{total}", "TOYS: $s->{toys}",
            "UNCHECKED: $s->{unchecked}", "CHECKED ONCE: $s->{once_count}",
            "CHECKED TWICE: $s->{ready}", "READY: $report->{progress}{percent}%");
    }
    if ($p =~ /\Ad([1-9][0-9]{0,8})\z/) {
        my $r = $santa ? $model->child($1) : $model->entry($1);
        return _error(404) unless $r;
        return _rows(['SANTA', @$r{qw(id rev checks name toy1 toy2)}]) if $santa;
        return _rows(['GUEST', @$r{qw(id alias message1 message2)}, substr($r->{created},0,10),
            uc(PETSGI::App::Guestbook::origin_label($r))]);
    }
    return _error(400) unless $p =~ /\A[1-9][0-9]{0,2}\z/;
    # Fetch the list and totals from the same SQLite read snapshot.
    my $dbh = $model->{db};
    $dbh->begin_work;
    my $list = $model->listing($p);
    my $total = $santa ? $model->totals->{total} : $list->{total};
    $dbh->commit;
    return _error(404) unless $list->{page} == $p;
    my @rows = (['LIST', $p, $list->{pages}, $total]);
    for my $r (@{$list->{records}}) {
        push @rows, $santa ? [@$r{qw(id name checks)}] :
            [@$r{qw(id alias)}, substr($r->{created},0,10)];
    }
    return _rows(@rows);
}

# Only fixed driver identifiers and static labels enter the HTML.
sub _browser {
    my ($target, $app) = @_;
    my $url = "/uci/$target/$app";
    my $machine_key = $target eq 'c64u' ? 'U' : 'C';
    my $program = ($app eq 'diagnostics' ? 'UCIDIAG' : uc $app) . '.PRG';
    my $description = $app eq 'santa' ? 'Press A to add a fictional letter. Open a letter with RETURN, check it twice with C and edit the toys with E. W opens the workshop.'
        : $app eq 'guestbook' ? 'Open a greeting with RETURN or press A to sign with a nickname.'
        : $app eq 'conference' ? 'Use N and P to turn through three short pages on how PETSGI works.'
        : $app eq 'diagnostics' ? 'Press T to test TCP and compare two binary transfers against a repeating 0 to 255 byte pattern.'
        : $app eq 'status' ? 'Check the live server clock in UTC. Press R to refresh.'
        : 'Fetch a greeting to check your first connection.';
    my $api = qq{<p><a href="$url?p=1">Read the first page</a> with <code>GET $url?p=1</code>. The client reads ASCII records with pipe-separated fields and one line feed per record.</p>};
    if ($app eq 'guestbook' || $app eq 'santa') {
        my $actions = $app eq 'santa' ? 'SAVE or CHECK' : 'SIGN';
        $api .= qq{<p>Use <code>?p=d123</code> for record 123 and <code>?p=nonce</code> for a fresh token. The client sends $actions in a <code>text/plain</code> POST of at most 160 bytes to <code>$url</code>. If the result is uncertain, check <code>?p=r</code> followed by the full 24-digit hexadecimal token before trying again.</p>
<p>Entries are public and the client uses plain HTTP. Use fictional details only. <a href="/cgi-bin/web/$app.cgi">View the shared entries</a>.</p>};
        $api .= '<p>Use <code>?p=workshop</code> for workshop totals.</p>' if $app eq 'santa';
    } elsif ($app eq 'diagnostics') {
        $api .= '<p>For binary tests, use <code>?p=257</code> or <code>?p=4096</code> for the requested number of bytes.</p>';
    }
    my $html = <<"HTML";
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title{$app} | $machine{$target} | PETSGI</title><link rel="stylesheet" href="/assets/petsgi.css"></head><body>
<header class="site"><a class="wordmark" href="/">PETSGI</a><nav aria-label="Main">
<a href="/uci/">Ultimate networking</a><a href="/uci/$target/">$machine{$target} guide</a></nav></header>
<main><p class="kicker">$machine{$target} / Ultimate Command Interface</p>
<h1>$title{$app}</h1><p class="lede">$description</p>
<div class="actions"><a class="button" download href="/downloads/ultimate/PETSGI.PRG">Download PETSGI.PRG</a>
<a href="/downloads/ultimate/$program" download>Start directly with $program</a></div>
<p>Enable the Ultimate Command Interface (UCI), connect to the network and run PETSGI.PRG from the Ultimate file browser.
Press <kbd>$machine_key</kbd> for $machine{$target}, then <kbd>$menu{$app}</kbd> for $title{$app}. Press <kbd>B</kbd> to return to the menu.</p>
<p>The client uses TCP to request data from this CGI over plain HTTP. The network connection runs on the Ultimate.</p>
<h2>HTTP requests</h2>$api
<p>Powered by Perl PETSGI</p></main></body></html>
HTML
    return PETSGI::Response->bytes($html, content_type => 'text/html');
}
1;

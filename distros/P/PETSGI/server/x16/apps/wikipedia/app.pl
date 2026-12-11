use strict;
use warnings;
use DBI;
use FindBin ();
use Digest::SHA qw(sha256_hex);
use HTML::TreeBuilder;
use HTTP::Tiny;
use JSON::PP qw(decode_json);
use URI::Escape qw(uri_escape_utf8 uri_unescape);
use Encode qw(decode);
use PETSGI;
use PETSGI::Reader qw(reader section reader_screen reader_menu preformatted);

my $cache = $ENV{PETSGI_WIKIPEDIA_CACHE} //
    "$FindBin::RealBin/../../../wikipedia/cache.sqlite";
my $db = DBI->connect("dbi:SQLite:dbname=$cache", '', '', {RaiseError => 1, PrintError => 0});
$db->sqlite_busy_timeout(2500);
$db->do('CREATE TABLE IF NOT EXISTS navigation (id TEXT PRIMARY KEY, state BLOB NOT NULL, ts INTEGER NOT NULL)');
$db->do('CREATE INDEX IF NOT EXISTS nav_age ON navigation(ts)');
$db->do('CREATE TABLE IF NOT EXISTS articles (id TEXT PRIMARY KEY, title TEXT NOT NULL, data BLOB NOT NULL, ts INTEGER NOT NULL)');
$db->do('CREATE INDEX IF NOT EXISTS article_title ON articles(title, ts)');
my $now = time;
my $json = JSON::PP->new->utf8->canonical;
my @titles = ('Commodore PET', 'MOS Technology 6502', 'Perl');

sub persist {
    my ($state) = @_;
    my $bytes = $json->encode($state);
    my $id = 'w' . substr(sha256_hex($bytes), 0, 25);
    $db->do('INSERT INTO navigation VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET ts=excluded.ts WHERE excluded.ts - ts >= 3600',
        undef, $id, $bytes, $now);
    return $id;
}

sub article {
    my ($state) = @_;
    if ($state->{rev}) {
        my ($data) = $db->selectrow_array('SELECT data FROM articles WHERE id=?', undef, $state->{rev});
        return $data ? (decode_json($data), $state->{rev}) : ();
    }
    my $title = $state->{title};
    my ($id, $data, $stamp) = $db->selectrow_array(
        'SELECT id,data,ts FROM articles WHERE title=? ORDER BY ts DESC LIMIT 1', undef, $title);
    return (decode_json($data), $id) if $data && $now - $stamp < 86400;
    my $url = 'https://en.wikipedia.org/w/api.php?action=parse&format=json&formatversion=2&redirects=1&prop=text%7Crevid&page='
        . uri_escape_utf8($title);
    my $response = HTTP::Tiny->new(verify_SSL => 1, timeout => 5, max_redirect => 0, max_size => 2_500_000,
        agent => 'PETSGI-Wikipedia/1.0 (https://github.com/oodler577/p5-PETSGI)')->get($url);
    my $doc = $response->{success} ? eval { wiki_document(decode_json($response->{content})->{parse}) } : undef;
    return $data ? (decode_json($data), $id) : () unless $doc;
    $data = $json->encode($doc);
    $id = sha256_hex($json->encode([$title, $doc->{revision}]));
    $db->do('INSERT OR REPLACE INTO articles VALUES (?,?,?,?)', undef, $id, $title, $data, $now);
    $db->do('DELETE FROM articles WHERE id IN (SELECT id FROM articles ORDER BY ts DESC,id DESC LIMIT -1 OFFSET 192)');
    return ($doc, $id);
}

sub wiki_document {
    my ($parsed) = @_;
    return unless $parsed && $parsed->{title} && $parsed->{revid} && $parsed->{text};
    my $tree = HTML::TreeBuilder->new(no_space_compacting => 1);
    $tree->parse_content($parsed->{text});
    for my $node ($tree->look_down(sub {
        my ($node) = @_;
        return $node->tag =~ /\A(?:table|style|script|figure|nav)\z/
            || ($node->attr('class') // '') =~ /(?:^|\s)(?:reference|mw-editsection|hatnote|reflist|navbox|shortdescription)(?:\s|$)/;
    })) {
        $node->detach;
        $node->delete;
    }
    my @sections = (section('Introduction'));
    my %seen;
    for my $node ($tree->look_down(sub { $_[0]->tag =~ /\A(?:h[2-6]|p|li|pre)\z/ })) {
        my $tag = $node->tag;
        if ($tag =~ /\Ah/) {
            last if @sections >= 128;
            push @sections, section($node->as_text);
            %seen = ();
            next;
        }
        next if grep { $_->tag eq 'li' } $node->lineage;
        my $text = $node->as_text;
        next unless $text =~ /\S/;
        push @{$sections[-1]{blocks}}, $tag eq 'li' ? "- $text"
            : $tag eq 'pre' ? preformatted($text) : $text;
        for my $anchor ($node->look_down('_tag', 'a')) {
            my ($encoded) = ($anchor->attr('href') // '') =~ m{\A(?:/wiki/|\./)([^#?]+)};
            next unless defined $encoded;
            my $title = decode('UTF-8', uri_unescape($encoded));
            $title =~ tr/_/ /;
            next if $title =~ /[:\x00-\x1f\x7f]/ || length($title) > 200 || $seen{$title}++;
            push @{$sections[-1]{links}}, [$anchor->as_text || $title, $title];
        }
    }
    $tree->delete;
    @sections = grep { @{$_->{blocks}} || @{$_->{links}} } @sections;
    return unless @sections;
    push @sections, section('Source and license', "Wikipedia contributors. Revision $parsed->{revid}.",
        'Adapted for the X16. Content is shared under CC BY-SA 4.0.',
        'https://creativecommons.org/licenses/by-sa/4.0/',
        "https://en.wikipedia.org/wiki/Special:PermanentLink/$parsed->{revid}",
        "https://en.wikipedia.org/w/index.php?title=" . uri_escape_utf8($parsed->{title}) . '&action=history');
    my $doc = reader($parsed->{title}, @sections);
    $doc->{revision} = $parsed->{revid};
    return $doc;
}

sub home {
    my ($selected) = @_;
    $db->do('DELETE FROM navigation WHERE ts < ?', undef, $now - 7 * 86400);
    $db->do('DELETE FROM navigation WHERE id IN (SELECT id FROM navigation ORDER BY ts DESC,id DESC LIMIT -1 OFFSET 50000)');
    my @choices = map {
        my $i = $_;
        [$titles[$i], persist({title => $titles[$i], back => "home-$i"})]
    } 0 .. $#titles;
    return reader_menu('English Wikipedia', \@choices, {row => $selected}, sub { 'menu' }, undef);
}

PETSGI->run_x16_pages(
    hello => sub { home(1) }, menu => sub { home(1) },
    'home-0' => sub { home(1) }, 'home-1' => sub { home(2) }, 'home-2' => sub { home(3) },
    resolve => sub {
        my ($id) = @_;
        return unless $id =~ /\Aw[a-f0-9]{25}\z/;
        my ($data) = $db->selectrow_array('SELECT state FROM navigation WHERE id=?', undef, $id);
        return home(1) unless defined $data;
        my $state = decode_json($data);
        my ($doc, $revision) = article($state);
        return reader_menu('Article unavailable', [['Retry', $id]], {}, sub { $id }, $state->{back}) unless $doc;
        my $route = sub { persist({rev => $revision, back => $state->{back}, view => $_[0]}); };
        my $follow = sub { persist({title => $_[0], back => $_[1]}); };
        return reader_screen($doc, $state->{view} // {}, $route, $state->{back}, $follow);
    },
);

1;


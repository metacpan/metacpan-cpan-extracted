#!/usr/bin/perl
use strict;
use warnings;
use Chandra::App;

# Unicode test strings — these must survive the full render pipeline
my $CASES = [
    [ 'Em dash (U+2014)',        "Getting started is easy \x{2014} choose a topic." ],
    [ 'En dash (U+2013)',        "Pages 10\x{2013}20 of the manual."                ],
    [ 'Curly quotes (U+201C/D)', "\x{201C}Hello world\x{201D}"                      ],
    [ 'Ellipsis (U+2026)',       "Loading\x{2026}"                                  ],
    [ 'Snowman (U+2603)',        "Hello \x{2603}"                                   ],
    [ 'Emoji (U+1F600)',         "Great job \x{1F600}"                              ],
    [ 'Arabic (U+0645)',         "\x{645}\x{631}\x{62D}\x{628}\x{627}"              ],
    [ 'CJK (U+4E16)',            "\x{4E16}\x{754C}"                                 ],
];

sub _make_table {
    my ($heading) = @_;
    my $rows = join '', map {
        "<tr><td>$_->[0]</td><td>$_->[1]</td></tr>"
    } @$CASES;
    return qq{<h2>$heading</h2>
<table border="1" cellpadding="6" style="border-collapse:collapse;font-size:15px">
<tr><th>Name</th><th>Expected</th></tr>
$rows
</table>};
}

my $app = Chandra::App->new(
    title  => 'UTF-8 pipeline test',
    width  => 740,
    height => 600,
);

# Route A: UTF-8 flagged string (what Perl string literals produce)
$app->route('/flag' => sub {
    _make_table('UTF-8 flagged string (via innerHTML)');
});

# Route B: bytes without UTF-8 flag (what Markdown::Simple produces)
$app->route('/no-flag' => sub {
    my $html = _make_table('Bytes — no UTF-8 flag (via innerHTML)');
    utf8::encode($html);   # strips the flag; bytes are valid UTF-8 but Perl treats them as Latin-1
    return $html;
});

my $nav = q{<div style="padding:10px;background:#f0f0f0;border-bottom:1px solid #ccc;font-family:sans-serif">
  <b>UTF-8 test</b> &nbsp;&nbsp;
  <a href="/flag"    style="margin-right:12px">innerHTML + flag</a>
  <a href="/no-flag" style="margin-right:12px">innerHTML + no-flag</a>
</div>};

$app->layout(sub {
    my ($body) = @_;
    return "$nav<div style='padding:16px;font-family:sans-serif'>$body</div>";
});

# Initial route — document.write path, UTF-8 flagged string
$app->route('/' => sub {
    _make_table('document.write — UTF-8 flagged string');
});

# Route C: document.write path but with no-flag bytes (closest to Markdown::Simple)
$app->route('/dw-no-flag' => sub {
    my $html = _make_table('document.write — no-flag bytes');
    utf8::encode($html);
    return $html;
});

# Route D: document.write, no-flag bytes but with utf8::decode applied
$app->route('/dw-decoded' => sub {
    my $html = _make_table('document.write — decoded (utf8::decode applied)');
    utf8::encode($html);    # strip flag, same bytes Markdown::Simple produces
    utf8::decode($html);    # re-apply flag: bytes are now interpreted as UTF-8 chars
    return $html;
});

$app->navigate('/dw-no-flag');   # start on the problematic case
$app->run;

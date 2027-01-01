use strict;
use warnings;
use Test::More;
use Digest::SHA qw(sha256_hex);
use PETSGI::Target::C128Cache;
use PETSGI::Target::C128Engine;

# Synthetic descriptors exercise the shipped PRG without a database, an
# assembler or a running emulator. The stock VICE tests exercise the CPU.
my %addr = %PETSGI::Target::C128Engine::addr;
my $engine = PETSGI::Target::C128Engine::bytes();
my $base = 0x1c01;
my %options = (target => 'c128', app => 'guestbook', selector => 'menu',
    url => 'https://example.test/form.cgi', generation => '0123456789abcdef',
    tag => 'abcdef123456');
my $long_url = $options{url} . ('a' x (99 - length $options{url}));
my $empty = { kind => 'list', page => 1, pages => 1, records => [] };

sub render {
    my ($view, @overrides) = @_;
    return PETSGI::Target::C128Cache->render($view, %options, @overrides);
}

is length($engine), $addr{engine_end} - $addr{start}, 'engine length matches symbols';
cmp_ok $addr{engine_end}, '<=', $addr{scratch}, 'engine ends before DMA scratch';
cmp_ok $addr{scratch} + 192, '<=', $addr{stage}, 'scratch outside page';
is $addr{stage} + 2560, 0x4000, 'full DMA page fits under BASIC ROM';
cmp_ok $addr{query} + 31, '<=', $addr{idout}, '30-byte search plus terminator fits';

sub at {
    my ($prg, $symbol, $size) = @_;
    return substr($prg, $addr{$symbol} - $base + 2, $size);
}

# Follow BASIC link pointers rather than scanning arbitrary engine bytes
# for tokens. A record must end before the machine-code parameter block.
sub basic {
    my ($prg, $name) = @_;
    is unpack('v', $prg), $base, "$name native C128 load address";
    cmp_ok length($prg), '<=', 16384, "$name transport bound";
    cmp_ok $base + length($prg) - 2, '<=', 0x5000, "$name below unpack destination";
    my $off = 2;
    my $limit = $addr{start} - $base + 2;
    my ($last, %lines) = (0);
    while (my $next = unpack('v', substr($prg, $off, 2))) {
        my $number = unpack('v', substr($prg, $off + 2, 2));
        my $end = $next - $base + 2;
        die "$name bad link at $number" unless $end >= $off + 5 && $end + 2 <= $limit
            && $number > $last && substr($prg, $end - 1, 1) eq "\0";
        $lines{$number} = substr($prg, $off + 4, $end - $off - 5);
        die "$name embedded NUL at $number" if $lines{$number} =~ /\0/;
        ($off, $last) = ($end, $number);
    }
    is substr($prg, $off, $limit - $off), "\0" x ($limit - $off), "$name zero terminator and padding";
    my $body = join "\n", values %lines;
    unlike $body, qr/\{\w+\}/, "$name no unresolved engine symbols";
    my %sys = map { $_ => 1 } ($body =~ /\x9e (\d+)/g);
    my @entries = qw(unpack draw findname localpage inspect step handoff prep);
    push @entries, exists($lines{15}) ? 'claim' : 'resume';
    push @entries, 'storepage' if exists $lines{32};
    is_deeply [sort keys %sys], [sort map { $addr{$_} } @entries], "$name SYS entry points";
    ok !(grep { $_ < $addr{unpack} || $_ >= $addr{engine_end} } keys %sys),
        "$name all SYS targets in code";
    my $size = $addr{engine_end} - $addr{unpack};
    ok at($prg, 'unpack', $size) eq substr($engine, -$size), "$name code unchanged by data";
    return \%lines;
}

# Independent decoder for the high-bit space runs. Each 192-byte row
# ends with nine decimal ID digits and one space, never a partial run.
sub decode_rows {
    my ($prg) = @_;
    my $count = ord at($prg, 'count', 1);
    my $tail = substr($prg, $addr{stage} - $base + 2);
    my @rows;
    for (1 .. $count) {
        my $row = '';
        while (length($row) < 192) {
            die "short compact row $_" unless length $tail;
            my $byte = ord substr($tail, 0, 1, '');
            die "illegal compact byte $byte" unless ($byte >= 32 && $byte < 96) || $byte >= 130;
            $row .= $byte >= 128 ? (' ' x ($byte - 128)) : chr($byte);
        }
        die "malformed row $_" unless length($row) == 192 && $row =~ /[0-9]{9} \z/;
        push @rows, [unpack('A30A38A38A38A38A9', $row)];
    }
    is $tail, '', 'row count consumes exactly the compact payload';
    return \@rows;
}

my $root = render($empty);
my $lines = basic($root, 'empty list');
is length($root), 2 + $addr{engine_end} - $base, 'no phantom row for empty list';
is at($root, 'count', 1), "\0", 'empty count';
is at($root, 'used', 1), "\0", 'unused on first RUN';
is at($root, 'enabled', 1), "\0", 'cache starts disabled';
like $lines->{1}, qr/\xc2\($addr{used}\) \xa7 9910/, 'no rerun after staging memory reused';
like $lines->{8}, qr/\x97 $addr{used},1:.*\x9e $addr{unpack}/, 'mark PRG used before unpack';
like $lines->{9}, qr/\xc2\(54534\).*192.*\xa7 30/, 'skip opt-in on incompatible DMA bank';
like $lines->{15}, qr/"Y" \xa7 \x9e $addr{claim}\z/, 'only Y authorizes claim';
like $lines->{32}, qr/\x9e $addr{storepage}.*\x97 $addr{enabled},0/, 'disable cache on store failure';
like $lines->{100}, qr/NO ENTRIES/, 'empty list instructions';
like $lines->{905}, qr/"P_"/, 'ordinary fallback route';

my @kids = map { +{ id => $_, name => 'n' x 22, toy1 => 'a' x 22,
                    toy2 => 'b' x 22, checks => $_ % 3 } } 1 .. 24;
my @guests = map { +{ id => $_, alias => 'x' x 24, message1 => 'm' x 24,
    message2 => 'z' x 24, platform => 'c128', interface => 'meatloaf',
    created => '2026-12-25 12:00:00' } } 1 .. 16;

for my $app (qw(santa guestbook)) {
    my $santa = $app eq 'santa';
    my $records = $santa ? \@kids : \@guests;
    my $pp = $santa ? 12 : 8;
    my $view = { kind => $santa ? 'ledger' : 'list', page => 998, pages => 999,
                 records => $records, selected => 2 * $pp };
    my $prg = render($view, app => $app, selector => 'list_998', url => $long_url,
                     incoming => '012345abcdef');
    my $code = basic($prg, $app);
    is $code->{10}, "\x9e $addr{resume}", "$app checks incoming handoff";
    unlike join('', values %$code), qr/OPTIONAL 1764 CACHE/, "$app no second claim";
    is at($prg, 'origin', 16), uc substr(sha256_hex("$long_url\0$app"), 0, 16), "$app origin binding";
    is at($prg, 'incoming', 12), '012345ABCDEF', "$app incoming tag";
    is at($prg, 'target', 32), "LIST_998" . ("\0" x 24), "$app padded destination";
    is at($prg, 'session', 12), uc($options{tag}), "$app initial session";
    is at($prg, 'gen', 16), uc($options{generation}), "$app generation";
    is ord(at($prg, 'capacity', 1)), $pp, "$app page size";
    is unpack('v', at($prg, 'total', 2)), 999, "$app high page byte";
    my $last = (2 * $pp) - 1;
    like $code->{3}, qr/M\xb2$last\z/, "$app selects last record of second page";
    my $rows = decode_rows($prg);
    my @expected = map {
        my @fields = $santa
            ? ('N' x 22, 'TOY 1: ' . ('A' x 22), 'TOY 2: ' . ('B' x 22),
               'CHECKS: ' . ($_ % 3) . ' OF 2', '')
            : ('X' x 24, 'M' x 24, 'Z' x 24, 'C128 / MEATLOAF', '2026-12-25 12:00:00 UTC');
        [@fields, sprintf('%09d', $_)]
    } 1 .. 2 * $pp;
    is_deeply $rows, \@expected, "$app two complete pages in order";
    cmp_ok length($prg) - ($addr{stage} - $base + 2), '<', 2 * $pp * 192, "$app space runs saved bytes";
    eval { render({%$view, records => [@$records, $records->[0]]}, app => $app) };
    like $@, qr/oversize snapshot/, "$app rejects excess rows";
    eval { render({%$view, page => 999}, app => $app) };
    like $@, qr/oversize snapshot/, "$app rejects second page after final page";
}

# The new decorative list must still fit even with a maximum-length root
# URL, two full pages, and the larger initial opt-in prompt.
my $fancy_root=render({kind=>'ledger',page=>998,pages=>999,records=>\@kids,selected=>24},
    app=>'santa',url=>$long_url,selector=>'list_998');
ok length($fancy_root)<16384,'decorated cache root fits bounded PRG';
ok basic($fancy_root,'decorated root')->{105},'full redraw decoration';
my $mailbox=render({kind=>'list',page=>998,pages=>999,records=>\@guests,selected=>16},
    app=>'guestbook',url=>$long_url,selector=>'list_998');
ok length($mailbox)<16384,'decorated Guestbook cache root fits bounded PRG';
ok basic($mailbox,'mailbox root')->{1004},'full redraw envelope';
my $odd = { id => 999999999, alias => "a\"\n\t\0\x{2603}b", message1 => 'w' x 64 };
my $partial = render({%$empty, page => 999, pages => 999, selected => 5, records => [$odd]});
my $partial_code = basic($partial, 'partial last page');
like $partial_code->{3}, qr/M\xb20\z/, 'selection outside data resets to first record';
is_deeply decode_rows($partial), [['A?????B', 'W' x 38, '', 'UNKNOWN', ' UTC', '999999999']],
    'quotes, controls and Unicode sanitized, limits and maximum ID preserved';

my $detail = {kind => 'letter', title => 'A LETTER TO SANTA', record => $kids[0],
              choices => [['C','CHECK IT TWICE (2 OF 2)','check_999999999_999'],
                          ['E','EDIT LETTER','edit_999999999_999'],
                          ['B','BACK','list_focus_999999999']]};
my $letter = render($detail, app => 'santa', incoming => '123456abcdef',
                    selector => 'child_999999999_999', url => $long_url);
my $detail_code = basic($letter, 'detail');
is at($letter, 'total', 2), "\0\0", 'Back must recover page total from validated header';
like $detail_code->{1180}, qr/\x9e $addr{step},66/, 'Back uses engine lookup';
like $detail_code->{1182}, qr/"LIST_FOCUS_999999999".*905/, 'detail miss falls back to server';
is length($letter), length($root), 'no list rows attached to detail';

for my $bad (
    ['unsupported view', {kind => 'form'}, {}, qr/bad cache view/],
    ['bad page', {%$empty, page => 0}, {}, qr/bad pagination/],
    ['too many pages', {%$empty, pages => 1000}, {}, qr/bad pagination/],
    ['wrong page order', {%$empty, page => 2}, {}, qr/oversize snapshot/],
    ['oversized URL', $empty, {url => $long_url . 'a'}, qr/bad origin/],
    ['unsafe URL', $empty, {url => 'https://example.test/"'}, qr/bad origin/],
    ['bad tag', $empty, {tag => 'short'}, qr/bad cache key/],
    ['bad generation', $empty, {generation => 'f' x 17}, qr/bad cache key/],
    ['bad incoming tag', $empty, {incoming => 'a' x 13}, qr/bad cache key/],
    ['oversized destination', $empty, {selector => 'a' x 32}, qr/bad cache key/],
    ['bad back', {kind => 'detail', back => 'edit_1'}, {}, qr/bad back/],
    ['bad action', {%$detail, choices => [['E','EDIT','bad"'],['B','BACK','list_1']]},
        {app => 'santa'}, qr/bad detail selector/],
) {
    my ($name, $view, $overrides, $error) = @$bad;
    eval { render($view, %$overrides) };
    like $@, $error, "reject $name";
}
for my $id (0, '000001', 1000000000, '1:END') {
    eval { render({%$empty, records => [{id => $id}]}) };
    like $@, qr/invalid id/, "reject invalid record ID $id";
}

done_testing;

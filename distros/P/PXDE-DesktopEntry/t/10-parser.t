use v5.36;
use utf8;
use Test::More;
use Encode qw(encode);
use PXDE::DesktopEntry;
sub entry ($extra = '', %opt) { PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=Default\nExec=app\n$extra", %opt) }
my $entry = entry(<<'DESKTOP', locale => 'sr_YU.UTF-8@Latn');
Name[sr_YU@Latn]=Српски
Name[sr_YU]=Country
Name[sr@Latn]=Modifier
Name[sr]=Language
Comment=Line\nTab\tBackslash\\Space\s
Keywords=one;two\;three;back\\;last;;
Keywords[sr]=реч;друга;
Categories=Utility;TextEditor;
Icon=example
NoDisplay=false
Terminal=true
X-Future=preserve\q;exactly
Actions=New;Bad;Missing;
[Desktop Action New]
Name=New window
Name[sr]=Нови
Exec=app --new
X-Action=untouched
[Desktop Action Bad]
Exec=app --bad
[Desktop Action Unlisted]
Name=Not exposed
Exec=app --hidden
DESKTOP
ok($entry->valid, 'valid entry despite incomplete action');
is($entry->name, 'Српски', 'full locale match ignores encoding');
is($entry->get('Name', locale => 'sr_YU@Other'), 'Country', 'country before modifier');
is($entry->get('Name', locale => 'sr_ZZ@Latn'), 'Modifier', 'modifier fallback');
is($entry->get('Name', locale => 'sr_ZZ'), 'Language', 'language fallback');
is($entry->get('Name', locale => 'en_US'), 'Default', 'base fallback');
is($entry->get('Name', locale => 'C'), 'Default', 'C uses base');
is($entry->comment, "Line\nTab\tBackslash\\Space ", 'string escapes');
is_deeply([$entry->list('Keywords', locale => 'C')], ['one','two;three','back\\','last',''], 'escaped separator and trailing empty');
is_deeply([$entry->keywords], ['реч','друга'], 'localized list');
is_deeply([$entry->categories], ['Utility','TextEditor'], 'categories');
is($entry->raw('X-Future'), 'preserve\q;exactly', 'unknown extension preserved verbatim');
ok($entry->terminal && !$entry->no_display && !$entry->hidden, 'boolean accessors and defaults');
is_deeply([$entry->actions], ['New'], 'missing, unlisted and invalid actions ignored');
is($entry->action_name('New'), 'Нови', 'localized action name');
is_deeply([$entry->argv(action => 'New')], ['app','--new'], 'action argv');
ok(scalar($entry->diagnostics), 'invalid action diagnostic available');
my $copy = $entry->get('Categories'); push @$copy, 'Mutation';
is_deeply([$entry->categories], ['Utility','TextEditor'], 'list accessor does not expose storage');
for my $case (
    ['Name=Again', qr/duplicate key/],
    ['Hidden=yes', qr/Boolean/],
    ['Comment=bad\q', qr/Unknown escape/],
    ['Comment=bad\\', qr/Trailing backslash/],
    ['Icon[fr]=local', qr/requires an unlocalized/],
    ['Terminal[fr]=true', qr/Localized variant/],
    ['OnlyShowIn=XFCE;\nNotShowIn=XFCE;', qr/both/],
    ['Broken line', qr/malformed/],
    ['[Desktop Entry]', qr/duplicate group/],
) {
    my ($extra, $pattern) = @$case; $extra =~ s/\\n/\n/g;
    my $bad = entry($extra);
    ok(!$bad->valid, "invalid: $extra");
    like(join(' ', $bad->errors), $pattern, 'useful diagnostic');
}
for my $case (
    ["", qr/Missing Desktop Entry/],
    ["[Other]\nX=1\n[Desktop Entry]\nType=Directory\nName=Dir", qr/first group/],
    ["[Desktop Entry]\nName=Missing type", qr/Missing Type/],
    ["[Desktop Entry]\nType=Link\nName=Link", qr/Missing URL/],
    ["[Desktop Entry]\nType=Application\nName=App", qr/Missing Exec/],
    ["[Desktop Entry]\nType=Alien\nName=Alien", qr/Unknown Type/],
) {
    my $bad = PXDE::DesktopEntry->new(text => $case->[0]);
    ok(!$bad->valid, 'missing required data'); like(join(' ', $bad->errors), $case->[1], 'required field diagnostic');
}
ok(PXDE::DesktopEntry->new(text => "[Desktop Entry]\nHidden=true\n")->valid, 'minimal tombstone accepted');
ok(PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=Bus\nDBusActivatable=true\n")->valid, 'bus-only application valid');
ok(PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Directory\nName=Dir\n")->valid, 'directory valid without Exec');
ok(PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Link\nName=Link\nURL=https://example.org\n")->valid, 'link valid');
my $unicode = PXDE::DesktopEntry->new(text => encode('UTF-8', "[Desktop Entry]\nType=Directory\nName=日本語\n"));
is($unicode->name, '日本語', 'UTF-8 byte input decoded');
ok(!PXDE::DesktopEntry->new(text => "[Desktop Entry]\nName=\xff")->valid, 'bad UTF-8 rejected');
{
    local %ENV = (LC_ALL => 'sr_YU.UTF-8@Latn', LC_MESSAGES => 'fr', LANG => 'de');
    is(entry("Name[sr_YU\@Latn]=Selected\n")->name, 'Selected', 'environment locale priority');
}
is(entry("  Invalid=key\n")->valid, '', 'leading key whitespace rejected');
my $spaces = PXDE::DesktopEntry->new(text => "# comment\r\n[Desktop Entry]\r\nType = Directory\r\nName = spaced\r\n");
ok($spaces->valid, 'CRLF and equals whitespace'); is($spaces->name, 'spaced', 'equals whitespace stripped');
ok(PXDE::DesktopEntry->new(text => "# arbitrary byte \xff\n[Desktop Entry]\nType=Directory\nName=Comments\n")->valid, 'non-UTF-8 comment bytes are uninterpreted');
my @groups = $entry->groups;
ok(!defined $entry->raw('Unknown', 'Missing Group'), 'missing raw field is undef');
is_deeply([$entry->groups], \@groups, 'read access does not create unknown groups');
done_testing;

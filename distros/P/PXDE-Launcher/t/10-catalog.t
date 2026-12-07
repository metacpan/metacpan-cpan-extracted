use v5.36;
use utf8;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use PXDE::Launcher;
my $dir = tempdir(CLEANUP => 1);
make_path("$dir/applications");
sub desktop ($id, $body) {
    open my $fh, '>:encoding(UTF-8)', "$dir/applications/$id.desktop" or die $!;
    print {$fh} "[Desktop Entry]\nType=Application\nExec=/bin/true\n$body\n";
    close $fh or die $!;
}
desktop('z', "Name=Editor\nCategories=Utility;Development;\nKeywords=code;write;\nIcon=fixture");
desktop('a', "Name=Browser\nCategories=Network;");
desktop('b', "Name=editor\nCategories=Utility;");
desktop('other', "Name=Äpp\nCategories=Unknown;");
desktop('hidden', "Name=Hidden\nHidden=true");
desktop('nodisplay', "Name=NoDisplay\nNoDisplay=true");
desktop('foreign', "Name=Foreign\nOnlyShowIn=KDE;");
desktop('try', "Name=Missing\nTryExec=/not/a/real/program");
desktop('media', "Name=Player\nCategories=Audio;");
my $catalog = PXDE::DesktopEntry::Catalog->new(data_dirs => [$dir], desktop => 'XFCE');
my $launcher = PXDE::Launcher->new(catalog => $catalog);
is_deeply([map { $_->id } $launcher->applications], [qw(a.desktop b.desktop z.desktop media.desktop other.desktop)], 'visible apps sorted by case-folded name');
is_deeply([map { $_->id } $launcher->applications(query => 'CODE')], ['z.desktop'], 'search uses keywords');
is_deeply([map { $_->id } $launcher->applications(category => 'Utility', query => 'editor')], [qw(b.desktop z.desktop)], 'combined filters');
is_deeply([map { $_->{id} } $launcher->categories], [qw(AudioVideo Development Network Utility Other)], 'main categories only, in order');
is_deeply([map { $_->id } $launcher->applications(category => 'Other')], ['other.desktop'], 'unknown main category goes to Other');
ok(!defined $launcher->icon_path($catalog->entry('a.desktop')), 'missing icon is safe');
my @missing = $launcher->icon_path($catalog->entry('a.desktop'));
is_deeply(\@missing, [undef], 'missing icon returns one undef in list context');
{
    package Local::BatchIcons;
    sub lookup_many ($self, $names, %options) {
        $self->{names} = $names;
        return { fixture => '/tmp/fixture.svg' };
    }
}
my $batch_icons = bless {}, 'Local::BatchIcons';
my $batch_launcher = PXDE::Launcher->new(catalog => $catalog, icons => $batch_icons);
my @entries = map { $catalog->entry($_) } qw(a.desktop z.desktop b.desktop z.desktop);
is_deeply($batch_launcher->icon_paths(\@entries), [undef, '/tmp/fixture.svg', undef, '/tmp/fixture.svg'], 'batch results preserve row order and missing icons');
is_deeply($batch_icons->{names}, [qw(fixture fixture)], 'batch only looks up nonempty names');
ok(!eval { $launcher->launch('hidden.desktop'); 1 }, 'hidden app cannot start');
like($@, qr/not visible/, 'visibility error');
ok(!eval { $launcher->launch('a.desktop'); 1 }, 'loop required for launch');
desktop('new', 'Name=New app');
$launcher->refresh;
is(scalar($launcher->applications), 6, 'refresh finds new app');
done_testing;

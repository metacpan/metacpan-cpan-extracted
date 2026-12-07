use v5.36;
use Test::More;
use PXDE::Launcher::View;
is(PXDE::Launcher::View::escape(q{<a & "'>{x}}), '&lt;a &amp; &quot;&#39;&gt;&#123;x&#125;', 'untrusted labels escaped');
like(PXDE::Launcher::View->icon_markup('/tmp/a&b.svg'), qr{<svg class="icon" src="//tmp/a&amp;b.svg"/>}, 'SVG uses native SVG tag');
like(PXDE::Launcher::View->icon_markup('/tmp/a.png'), qr{<img class="icon" src="//tmp/a.png"/>}, 'PNG uses image tag and absolute path marker');
like(PXDE::Launcher::View->icon_markup(undef), qr/fallback/, 'missing icon placeholder');
like(PXDE::Launcher::View->icon_markup(), qr/fallback/, 'empty argument list is safe');
{
    package Local::Entry;
    sub name { 'No icon' }
    sub comment { undef }
    package Local::Launcher;
    sub icon_path { return }
}
my $markup = PXDE::Launcher::View->app_markup(bless({}, 'Local::Launcher'), [bless({}, 'Local::Entry')]);
like($markup, qr/class="icon fallback"/, 'app without an icon renders safely');
ok(-f PXDE::Launcher::View->document_path, 'installed document is present');
done_testing;

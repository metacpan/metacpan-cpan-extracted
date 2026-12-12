use 5.010;
use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;
require "$FindBin::Bin/../pvim";

my $home = tempdir('pvim home XXXXXX', TMPDIR => 1, CLEANUP => 1);
local $ENV{HOME} = $home;
local $ENV{USERPROFILE} = $home;
sub fixture {
    my ($name, $text) = @_;
    my $path = File::Spec->catfile($home, $name);
    open my $file, '>:raw', $path or die $!;
    print {$file} $text;
    close $file or die $!;
    return $path;
}

my $vim = fixture('.vimrc', "\xEF\xBB\xBFset nocompatible nu bg=light\r\nsyntax on\r\n");
my $local = fixture('.pvimrc', <<'RC');
" Regular Vim config can contain settings PVim ignores.
set background=dark " local override
set path=directory\ nonu
if 0
    set nonumber
    fu! Example()
        syntax off
    endfu
else
    set bg=light
endif
set nonumber | quit
set nonumber
    \ still a continuation
source other.vim
:r !echo unexpected
RC
my $editor = PVim::Editor->new(PVim::Store->load(undef));
PVim::Config::load($editor, undef);
ok($editor->{number}, 'Vim line numbers survive unsupported commands and blocks');
ok($editor->{syntax_on}, 'syntax comes from Vim config');
is($editor->{background}, 'dark', 'PVim file overrides Vim file');
is($editor->{b}->line(0), '', 'shell or file commands were not evaluated');

my $custom = PVim::Editor->new(PVim::Store->load(undef));
PVim::Config::load($custom, $vim);
is($custom->{background}, 'light', 'an explicit config replaces home config');
$custom->ex('set background=dark');
is($custom->{background}, 'dark', 'ex uses the same background setting');

my $clean = PVim::Editor->new(PVim::Store->load(undef));
PVim::Config::load($clean, 'NONE');
is($clean->{background}, 'dark', 'clean startup has dark background');
ok(!$clean->{number} && !$clean->{syntax_on}, 'NONE skips both files');
{
    no warnings qw(redefine once);
    my $seen;
    local *PVim::Editor::ex = sub { $seen = $_[0]{background} };
    is(main::run('--batch', '-u', $vim, '-c', 'set number'), 0, 'CLI accepts -u');
    is($seen, 'light', 'configuration applies before command-line ex commands');
}

if ($^O eq 'MSWin32') {
    unlink $vim or die $!;
    fixture('_vimrc', "set nu\r\n");
    my $fallback = PVim::Editor->new(PVim::Store->load(undef));
    PVim::Config::load($fallback, undef);
    ok($fallback->{number}, 'Windows recognizes _vimrc');
}
done_testing;
